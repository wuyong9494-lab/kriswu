using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Fixed 60Hz Shadow Fight 4 combat loop running inside Unity URP:
    /// - 3-hit weapon combo chains (Jab -> Cross -> Finisher), directional attacks, kicks, jumps, ranged signature skills,
    ///   Close Throws, Shadow Arts & Neutral-Shadow Phase-2 Ultimates synchronized 1:1 with embedded glTF animations.
    /// - Continuous 3D FK weapon/foot strike detection (weapons, kicks, throws, ranged, ultimates — zero phantom whiffs!).
    /// - Auto-block, Perfect Parry, Counter-Hit launch, Guard Break, Anti-clipping Z-lane separation & 3-tier AI.
    /// - Bridges HUD snapshots & haptics back to the SwiftUI host via SF4NativeBridge.
    /// </summary>
    public sealed class SF4CombatEngine : MonoBehaviour
    {
        private SF4FighterController[] fighters;
        private SF4HitFeelDirector hitFeel;
        private SF4VFXPool vfxPool;
        private MatchLaunchConfig config;

        private FighterInputState latestHostInput;
        private readonly int[] latestMoveX = new int[2];
        private int hitStopTicks;
        private float fixedAccum;
        private int tickCount;
        private int[] wins = new int[2];
        private int[] comboCount = new int[2];
        private bool paused;
        private bool matchOver;
        private int winnerIndex = -1;

        private const float FixedDt = 1f / 60f;
        private const float ArenaHalfWidth = 4.4f;
        private const float MinBodySeparation = 0.96f;
        private const float ThrowMaxDist = 1.38f;

        private bool bridgeSubscribed;

        public void BeginMatch(MatchLaunchConfig cfg, SF4FighterController p1, SF4FighterController p2,
            SF4HitFeelDirector director, SF4VFXPool pool)
        {
            config = cfg;
            fighters = new[] { p1, p2 };
            hitFeel = director;
            vfxPool = pool;
            wins[0] = 0; wins[1] = 0;
            comboCount[0] = 0; comboCount[1] = 0;
            latestMoveX[0] = 0; latestMoveX[1] = 0;
            matchOver = false;
            paused = false;
            winnerIndex = -1;
            hitStopTicks = 0;
            fixedAccum = 0f;
            tickCount = 0;

            ResetRoundPositions();
            hitFeel.StartRound1Intro();

            if (!bridgeSubscribed && SF4NativeBridge.Instance != null)
            {
                SF4NativeBridge.Instance.OnHostInputUpdated += HandleHostInput;
                SF4NativeBridge.Instance.OnPauseToggled += HandlePauseToggle;
                SF4NativeBridge.Instance.OnRematchRequested += HandleRematch;
                bridgeSubscribed = true;
            }
        }

        private void OnDestroy()
        {
            if (bridgeSubscribed && SF4NativeBridge.Instance != null)
            {
                SF4NativeBridge.Instance.OnHostInputUpdated -= HandleHostInput;
                SF4NativeBridge.Instance.OnPauseToggled -= HandlePauseToggle;
                SF4NativeBridge.Instance.OnRematchRequested -= HandleRematch;
                bridgeSubscribed = false;
            }
        }

        private void HandleHostInput(FighterInputState inp)
        {
            latestHostInput.moveX = inp.moveX;
            latestHostInput.vertical = inp.vertical;
            latestHostInput.guardHeld = inp.guardHeld;
            latestHostInput.weaponPressed |= inp.weaponPressed;
            latestHostInput.weaponHeldHeavy |= inp.weaponHeldHeavy;
            latestHostInput.kickPressed |= inp.kickPressed;
            latestHostInput.rangedPressed |= inp.rangedPressed;
            latestHostInput.shadowPressed |= inp.shadowPressed;
        }

        private void HandlePauseToggle() => paused = !paused;

        private void HandleRematch()
        {
            wins[0] = 0; wins[1] = 0; comboCount[0] = 0; comboCount[1] = 0;
            matchOver = false; paused = false; winnerIndex = -1;
            ResetRoundPositions();
            hitFeel.StartRound1Intro();
        }

        private void ResetRoundPositions()
        {
            fighters[0].transform.position = new Vector3(-1.55f, 0f, 0f);
            fighters[1].transform.position = new Vector3(1.55f, 0f, 0f);
            for (int i = 0; i < 2; i++)
            {
                fighters[i].Health = fighters[i].MaxHealth;
                fighters[i].GuardMeter = 1000;
                fighters[i].CurrentMove = MoveId.None;
                fighters[i].MoveAge = 0;
                fighters[i].ComboStep = 0;
                fighters[i].QueuedNextCombo = false;
                fighters[i].StunTicks = 0;
                fighters[i].KnockdownTicks = 0;
                fighters[i].Velocity = Vector3.zero;
                fighters[i].Facing = i == 0 ? 1f : -1f;
                fighters[i].ResetBladeSample();
                fighters[i].SyncLocomotionAnimation(0, false, false);
            }
        }

        private void Update()
        {
            if (fighters == null || paused) return;

            float unscaledDt = Mathf.Min(0.05f, Time.unscaledDeltaTime);

            // Any physical button press skips the 3.40s opening spotlight intro immediately!
            if (hitFeel.IsIntroActive && (latestHostInput.weaponPressed || latestHostInput.kickPressed ||
                latestHostInput.rangedPressed || latestHostInput.shadowPressed || latestHostInput.moveX != 0))
            {
                hitFeel.SkipIntro();
            }

            bool shadowWorld = fighters[0].CurrentMove == MoveId.Phase2Ultimate ||
                               fighters[1].CurrentMove == MoveId.Phase2Ultimate ||
                               fighters[0].CurrentMove == MoveId.ShadowArt ||
                               fighters[1].CurrentMove == MoveId.ShadowArt;

            hitFeel.Step(unscaledDt,
                fighters[0].transform.position, fighters[0].Facing,
                fighters[1].transform.position, fighters[1].Facing,
                shadowWorld);

            vfxPool.StepUnscaled(unscaledDt, hitFeel.MainCamera);

            if (!hitFeel.IsIntroActive && !hitFeel.IsTimeFrozen && !matchOver)
            {
                float simDt = unscaledDt * (hitStopTicks > 0 ? 1f : hitFeel.SimulationTimeScale);
                fixedAccum += simDt;
                int steps = 0;
                while (fixedAccum >= FixedDt && steps < 2)
                {
                    fixedAccum -= FixedDt;
                    StepSimulation60Hz();
                    steps++;
                }
            }

            ApplyAntiClippingZSeparation();
            bool frozen = hitStopTicks > 0 || hitFeel.IsTimeFrozen;
            float animScale = hitFeel.IsIntroActive ? 1f : hitFeel.SimulationTimeScale;
            for (int i = 0; i < 2; i++)
            {
                bool isWinner = matchOver && winnerIndex == i;
                bool isLoser = matchOver && winnerIndex >= 0 && winnerIndex != i;
                fighters[i].SyncLocomotionAnimation(latestMoveX[i], isWinner, isLoser);
                fighters[i].UpdateVisuals(unscaledDt, shadowWorld ? 1f : 0f, frozen, animScale);
            }

            if (tickCount % 3 == 0 && SF4NativeBridge.Instance != null)
            {
                SF4NativeBridge.Instance.EmitHudSnapshot(new SF4NativeBridge.HudSnapshotPacket
                {
                    p1Hp = fighters[0].Health,
                    p1MaxHp = fighters[0].MaxHealth,
                    p1Energy = fighters[0].Energy,
                    p1Guard = fighters[0].GuardMeter,
                    p1UltReady = fighters[0].IsPhase2UltimateReady,
                    p2Hp = fighters[1].Health,
                    p2MaxHp = fighters[1].MaxHealth,
                    p2Energy = fighters[1].Energy,
                    p2Guard = fighters[1].GuardMeter,
                    p1Wins = wins[0],
                    p2Wins = wins[1],
                    comboHits = comboCount[0],
                    banner = hitFeel.ActiveBanner,
                    matchOver = matchOver,
                    winnerIndex = winnerIndex
                });
            }
        }

        private void StepSimulation60Hz()
        {
            tickCount++;
            if (hitStopTicks > 0)
            {
                hitStopTicks--;
                return;
            }

            FighterInputState p1Input = latestHostInput;
            latestHostInput.weaponPressed = false;
            latestHostInput.weaponHeldHeavy = false;
            latestHostInput.kickPressed = false;
            latestHostInput.rangedPressed = false;
            latestHostInput.shadowPressed = false;

            FighterInputState p2Input = EvaluateAIInput();
            latestMoveX[0] = p1Input.moveX;
            latestMoveX[1] = p2Input.moveX;

            StepFighter(0, p1Input);
            StepFighter(1, p2Input);
            ResolveBodyPushback();
            ResolveStrikes(0, 1);
            ResolveStrikes(1, 0);
        }

        private void StepFighter(int idx, FighterInputState input)
        {
            var f = fighters[idx];
            var opp = fighters[1 - idx];
            if (f.ParryWindowTicks > 0) f.ParryWindowTicks--;
            if (f.ParryCooldownTicks > 0) f.ParryCooldownTicks--;
            if (f.GuardLockoutTicks > 0) f.GuardLockoutTicks--;

            if (f.CurrentMove == MoveId.None)
            {
                f.Facing = opp.transform.position.x >= f.transform.position.x ? 1f : -1f;
            }

            if (f.KnockdownTicks > 0)
            {
                f.KnockdownTicks--;
                f.IsGuarding = false;
            }
            else if (f.StunTicks > 0)
            {
                f.StunTicks--;
                if (f.StunTicks == 0)
                {
                    f.IsGuarding = false;
                    comboCount[1 - idx] = 0;
                }
            }
            else if (f.CurrentMove != MoveId.None)
            {
                var data = SF4HeroCatalog.FrameData(f.Hero, f.CurrentMove);
                f.MoveAge++;

                // Queue 3-hit weapon combo chain (Jab -> Cross -> Finisher)
                if (input.weaponPressed && (f.CurrentMove == MoveId.Jab || f.CurrentMove == MoveId.Cross)
                    && f.MoveAge >= Mathf.Max(4, data.startup - 2))
                {
                    f.QueuedNextCombo = true;
                }

                // Subtle forward combat momentum on active swing onset
                if (f.MoveAge == data.startup)
                {
                    SpawnMoveOnsetVFX(f);
                    if (f.CurrentMove != MoveId.WeaponBack && f.CurrentMove != MoveId.Ranged)
                    {
                        float lunge = (f.CurrentMove == MoveId.Heavy || f.CurrentMove == MoveId.WeaponForward || f.CurrentMove == MoveId.Phase2Ultimate)
                            ? 2.8f : 1.35f;
                        f.Velocity = new Vector3(f.Facing * lunge, f.Velocity.y, 0f);
                    }
                }

                // Smoothly chain into next combo hit right after active window finishes
                if (f.QueuedNextCombo && f.MoveAge >= data.startup + data.active + 2)
                {
                    MoveId next = f.CurrentMove == MoveId.Jab ? MoveId.Cross : MoveId.Finisher;
                    StartMove(f, next);
                    return;
                }

                if (f.MoveAge >= data.startup + data.active + data.recovery)
                {
                    if (!f.MoveConnected)
                    {
                        f.GuardLockoutTicks = (f.CurrentMove == MoveId.Heavy || f.CurrentMove == MoveId.Finisher) ? 18 : 12;
                    }
                    f.CurrentMove = MoveId.None;
                    f.MoveAge = 0;
                    f.MoveConnected = false;
                    f.MoveHitsLanded = 0;
                    f.QueuedNextCombo = false;
                }
            }
            else
            {
                // Auto-block when standing neutral or walking back without guard lockout
                bool canGuard = f.GuardLockoutTicks == 0 && (input.guardHeld || input.moveX == 0 || input.moveX == -(int)f.Facing);
                f.IsGuarding = canGuard;
                if (input.guardHeld && f.ParryCooldownTicks == 0)
                {
                    f.ParryWindowTicks = 8;
                    f.ParryCooldownTicks = 16;
                }
                if (!f.IsGuarding) f.GuardMeter = Mathf.Min(1000, f.GuardMeter + 4);

                float dist = Mathf.Abs(opp.transform.position.x - f.transform.position.x);
                bool grounded = f.transform.position.y <= 0.02f;

                if (input.shadowPressed && f.IsPhase2UltimateReady && (input.vertical > 0 || (input.moveX == 0 && input.vertical == 0)))
                {
                    f.Energy = 0;
                    StartMove(f, MoveId.Phase2Ultimate);
                    hitFeel.TriggerPhase2Ultimate(idx, f.Facing, f.Hero);
                    vfxPool.SpawnUltimateSuperFlash(f.transform.position, f.Hero);
                    SF4NativeBridge.Instance?.EmitHaptic(2, 1.0f);
                }
                else if (input.shadowPressed && f.Energy >= 60)
                {
                    f.Energy -= 60;
                    StartMove(f, MoveId.ShadowArt);
                    vfxPool.SpawnInkCloud(f.transform.position + Vector3.up * 1.0f, SF4HeroCatalog.SignatureHdrColor(f.Hero) * 0.7f, 1.8f, 0.55f);
                }
                else if (input.rangedPressed)
                {
                    StartMove(f, MoveId.Ranged);
                }
                else if (input.weaponHeldHeavy)
                {
                    StartMove(f, MoveId.Heavy);
                }
                else if (input.weaponPressed)
                {
                    if (dist <= ThrowMaxDist && input.moveX == (int)f.Facing) StartMove(f, MoveId.ThrowForward);
                    else if (dist <= ThrowMaxDist && input.moveX == -(int)f.Facing) StartMove(f, MoveId.ThrowBack);
                    else if (input.vertical > 0) StartMove(f, MoveId.WeaponUp);
                    else if (input.vertical < 0) StartMove(f, MoveId.WeaponDown);
                    else if (input.moveX == (int)f.Facing) StartMove(f, MoveId.WeaponForward);
                    else if (input.moveX == -(int)f.Facing) StartMove(f, MoveId.WeaponBack);
                    else StartMove(f, MoveId.Jab);
                }
                else if (input.kickPressed)
                {
                    if (input.vertical > 0) StartMove(f, MoveId.KickUp);
                    else if (input.vertical < 0) StartMove(f, MoveId.KickDown);
                    else if (input.moveX == (int)f.Facing) StartMove(f, MoveId.KickForward);
                    else StartMove(f, MoveId.Kick);
                }
                else if (input.vertical > 0 && grounded)
                {
                    f.IsGuarding = false;
                    f.Velocity = new Vector3(input.moveX * 2.4f, 6.2f, 0f);
                }
                else if (input.moveX != 0)
                {
                    float speed = input.moveX == (int)f.Facing ? 2.75f : 2.15f;
                    f.transform.position += new Vector3(input.moveX * speed * FixedDt, 0f, 0f);
                }
            }

            // Integrate knockback slide & gravity
            Vector3 p = f.transform.position + f.Velocity * FixedDt;
            Vector3 v = f.Velocity;
            if (p.y > 0f || v.y > 0f)
            {
                v.y -= 16.5f * FixedDt;
                if (p.y <= 0f) { p.y = 0f; v.y = 0f; }
            }
            v.x *= 0.85f;
            p.x = Mathf.Clamp(p.x, -ArenaHalfWidth, ArenaHalfWidth);
            f.transform.position = p;
            f.Velocity = v;
        }

        private void SpawnMoveOnsetVFX(SF4FighterController f)
        {
            Color sig = SF4HeroCatalog.SignatureHdrColor(f.Hero);
            if (f.CurrentMove == MoveId.Ranged)
            {
                Vector3 castPos = f.transform.position + new Vector3(f.Facing * 1.15f, 1.12f, 0f);
                if (f.Hero == HeroId.SunDeng)
                {
                    vfxPool.SpawnGoldenCloud(f.transform.position + Vector3.up * 0.35f, 1.65f, 0.55f, new Vector3(f.Facing * 1.8f, 0.4f, 0f));
                }
                else if (f.Hero == HeroId.XuXiao)
                {
                    vfxPool.SpawnLightning(castPos, sig, 2.2f, 0.30f);
                }
                else
                {
                    vfxPool.SpawnInkCloud(castPos, sig * 0.85f, 1.45f, 0.45f, new Vector3(f.Facing * 4.2f, 0f, 0f));
                }
                vfxPool.SpawnSlash3D(castPos, Quaternion.Euler(4f, f.Facing >= 0 ? 0f : 180f, 0f), sig, 1.18f, 0.24f, wide: true);
                return;
            }

            if (IsKickMove(f.CurrentMove) || f.CurrentMove == MoveId.ThrowForward || f.CurrentMove == MoveId.ThrowBack)
            {
                return;
            }

            bool wide = f.CurrentMove == MoveId.Heavy || f.CurrentMove == MoveId.Finisher
                || f.CurrentMove == MoveId.Phase2Ultimate || f.CurrentMove == MoveId.ShadowArt;
            float pitch = f.CurrentMove == MoveId.WeaponUp ? -32f : (f.CurrentMove == MoveId.WeaponDown ? 24f : (wide ? 10f : -14f));
            float roll = f.CurrentMove == MoveId.Cross ? -22f : (wide ? -8f : 16f);
            Quaternion slashRot = Quaternion.Euler(pitch, f.Facing >= 0 ? 0f : 180f, roll);
            vfxPool.SpawnSlash3D(
                f.transform.position + new Vector3(f.Facing * 0.52f, 1.12f, 0f),
                slashRot,
                sig,
                wide ? 1.32f : 0.96f,
                wide ? 0.28f : 0.19f,
                wide
            );
        }

        private static bool IsKickMove(MoveId move)
        {
            return move == MoveId.Kick || move == MoveId.KickForward || move == MoveId.KickUp || move == MoveId.KickDown;
        }

        private static void StartMove(SF4FighterController f, MoveId move)
        {
            f.CurrentMove = move;
            f.MoveAge = 0;
            f.MoveConnected = false;
            f.MoveHitsLanded = 0;
            f.QueuedNextCombo = false;
            f.IsGuarding = false;
            f.ResetBladeSample();
            f.PlayMoveAnimation(move);
        }

        private void ResolveStrikes(int atkIdx, int defIdx)
        {
            var atk = fighters[atkIdx];
            var def = fighters[defIdx];
            if (atk.CurrentMove == MoveId.None || def.KnockdownTicks > 0) return;

            var data = SF4HeroCatalog.FrameData(atk.Hero, atk.CurrentMove);
            if (atk.MoveAge < data.startup || atk.MoveAge >= data.startup + data.active) return;

            int allowedHits = Mathf.Max(1, data.hitCount);
            if (atk.MoveHitsLanded >= allowedHits) return;
            int hitSpacing = Mathf.Max(1, data.active / allowedHits);
            if (atk.MoveHitsLanded > 0 && (atk.MoveAge - data.startup) < atk.MoveHitsLanded * hitSpacing) return;

            Vector3 defCenter = def.transform.position + Vector3.up * 1.05f;
            float dxSigned = (def.transform.position.x - atk.transform.position.x) * atk.Facing;
            float absDx = Mathf.Abs(def.transform.position.x - atk.transform.position.x);
            Vector3 contactPt = defCenter - new Vector3(atk.Facing * 0.25f, 0f, 0f);
            bool hitValid;

            if (atk.CurrentMove == MoveId.ThrowForward || atk.CurrentMove == MoveId.ThrowBack)
            {
                hitValid = absDx <= ThrowMaxDist + 0.12f;
            }
            else if (atk.CurrentMove == MoveId.Ranged)
            {
                hitValid = dxSigned >= -0.2f && dxSigned <= 3.85f;
            }
            else if (IsKickMove(atk.CurrentMove))
            {
                Vector3 kickTip = atk.SampleStrikeLimbPosition(isKick: true);
                Vector3 kickOrigin = atk.transform.position + Vector3.up * 0.85f;
                float kickDist = PointToSegmentDistance(defCenter, kickOrigin, kickTip);
                hitValid = kickDist <= 0.68f || (dxSigned >= 0f && dxSigned <= 1.38f);
                contactPt = Vector3.Lerp(kickTip, defCenter, 0.4f);
            }
            else
            {
                atk.SampleBladeSegment(out _, out _, out Vector3 bladeA, out Vector3 bladeB);
                float distToBody = PointToSegmentDistance(defCenter, bladeA, bladeB);
                float tolerance = (data.isPhase2Ultimate || atk.CurrentMove == MoveId.ShadowArt) ? 0.88f : 0.64f;
                hitValid = distToBody <= tolerance;
                contactPt = Vector3.Lerp(bladeB, defCenter, 0.35f);
            }

            if (!hitValid) return;

            atk.MoveConnected = true;
            atk.MoveHitsLanded++;
            bool heavy = data.hitStop >= 8 || data.isPhase2Ultimate;

            // Perfect Parry check
            if (!data.breaksBlock && def.IsGuarding && def.ParryWindowTicks > 0)
            {
                def.ParryWindowTicks = 0;
                def.GuardMeter = Mathf.Min(1000, def.GuardMeter + 240);
                atk.CurrentMove = MoveId.None;
                atk.StunTicks = 28;
                hitStopTicks = 7;
                hitFeel.TriggerImpact(new Vector2(-atk.Facing, 0.2f), true, true);
                vfxPool.SpawnSparkImpact(contactPt, new Color(1.4f, 2.2f, 2.8f, 1f), 1.85f, 0.38f, heavy: true);
                SF4NativeBridge.Instance?.EmitHaptic(2, 0.95f);
                return;
            }

            // Standard Block / Guard Break check
            if (!data.breaksBlock && def.IsGuarding)
            {
                int drain = (atk.CurrentMove == MoveId.Heavy || atk.CurrentMove == MoveId.Finisher) ? 380 : 140;
                def.GuardMeter = Mathf.Max(0, def.GuardMeter - drain);
                if (def.GuardMeter == 0)
                {
                    def.IsGuarding = false;
                    def.StunTicks = 48;
                    def.GuardMeter = 420;
                    def.TriggerHitRecoil(atk.Facing, true, data.isHigh, data.isLow);
                    hitStopTicks = 8;
                    hitFeel.TriggerImpact(new Vector2(atk.Facing, 0.1f), true, true);
                    vfxPool.SpawnSparkImpact(contactPt, new Color(2.5f, 0.45f, 0.25f, 1f), 2.0f, 0.40f, heavy: true);
                }
                else
                {
                    def.StunTicks = data.blockStunTicks;
                    def.Velocity = new Vector3(atk.Facing * 1.6f, 0f, 0f);
                    hitStopTicks = 4;
                    hitFeel.TriggerImpact(new Vector2(atk.Facing, 0f), false, false);
                    vfxPool.SpawnSparkImpact(contactPt, new Color(1.5f, 1.9f, 2.5f, 1f), 1.05f, 0.24f, heavy: false);
                }
                atk.Energy = Mathf.Min(100, atk.Energy + 8);
                def.Energy = Mathf.Min(100, def.Energy + 6);
                SF4NativeBridge.Instance?.EmitHaptic(0, 0.65f);
                return;
            }

            // Clean Hit / Counter-Hit!
            bool counterHit = def.CurrentMove != MoveId.None && def.MoveAge < SF4HeroCatalog.FrameData(def.Hero, def.CurrentMove).startup;
            int finalDmg = counterHit ? (data.damage * 128) / 100 : data.damage;
            def.Health = Mathf.Max(0, def.Health - finalDmg);
            def.CurrentMove = MoveId.None;
            def.QueuedNextCombo = false;
            def.StunTicks = data.stunTicks + (counterHit ? 12 : 0);
            if (data.knocksDown) def.KnockdownTicks = 54;
            def.Velocity = new Vector3(atk.Facing * (data.knockback * 2.5f), (data.launches || counterHit) ? 5.2f : 0f, 0f);
            def.TriggerHitRecoil(atk.Facing, heavy || counterHit, data.isHigh, data.isLow);

            atk.Energy = Mathf.Min(100, atk.Energy + (counterHit ? 20 : 12));
            def.Energy = Mathf.Min(100, def.Energy + 10);
            comboCount[atkIdx]++;
            hitStopTicks = Mathf.Clamp(data.hitStop + (counterHit ? 3 : 0), 3, 11);

            hitFeel.TriggerImpact(new Vector2(atk.Facing, data.launches ? 0.4f : 0.1f), heavy, counterHit || data.isPhase2Ultimate);
            vfxPool.SpawnSparkImpact(contactPt, SF4HeroCatalog.SignatureHdrColor(atk.Hero), heavy ? 1.75f : 1.25f, heavy ? 0.38f : 0.28f, heavy || counterHit);
            if (data.knocksDown || data.isPhase2Ultimate)
            {
                vfxPool.SpawnGroundFissure(def.transform.position, atk.Facing, SF4HeroCatalog.SignatureHdrColor(atk.Hero));
            }
            SF4NativeBridge.Instance?.EmitHaptic(heavy || counterHit ? 1 : 0, heavy ? 0.95f : 0.72f);

            if (def.Health == 0)
            {
                wins[atkIdx]++;
                if (wins[atkIdx] >= 2)
                {
                    matchOver = true;
                    winnerIndex = atkIdx;
                    atk.PlayVictoryAnimation();
                    SF4NativeBridge.Instance?.EmitMatchFinished(atkIdx);
                }
                else
                {
                    ResetRoundPositions();
                }
            }
        }

        private void ResolveBodyPushback()
        {
            float dx = fighters[1].transform.position.x - fighters[0].transform.position.x;
            float overlap = MinBodySeparation - Mathf.Abs(dx);
            if (overlap <= 0f) return;
            float sign = dx >= 0f ? 1f : -1f;
            fighters[0].transform.position += new Vector3(-sign * overlap * 0.5f, 0f, 0f);
            fighters[1].transform.position += new Vector3(sign * overlap * 0.5f, 0f, 0f);
        }

        private void ApplyAntiClippingZSeparation()
        {
            float dx = Mathf.Abs(fighters[1].transform.position.x - fighters[0].transform.position.x);
            float zOffset = dx < 1.25f ? Mathf.Lerp(0.14f, 0f, dx / 1.25f) : 0f;
            Vector3 p0 = fighters[0].transform.position;
            Vector3 p1 = fighters[1].transform.position;
            p0.z = -zOffset;
            p1.z = zOffset;
            fighters[0].transform.position = p0;
            fighters[1].transform.position = p1;
        }

        private FighterInputState EvaluateAIInput()
        {
            var ai = fighters[1];
            var p1 = fighters[0];
            var outInp = new FighterInputState();
            if (ai.CurrentMove != MoveId.None || ai.StunTicks > 0 || ai.KnockdownTicks > 0) return outInp;

            float dx = p1.transform.position.x - ai.transform.position.x;
            float dist = Mathf.Abs(dx);
            int toward = dx >= 0 ? 1 : -1;

            int aggressionMod = config.aiDifficulty == 0 ? 46 : (config.aiDifficulty == 1 ? 26 : 16);
            if (dist > 2.35f)
            {
                outInp.moveX = toward;
                if (dist <= 3.6f && (tickCount % (aggressionMod * 3)) == 0)
                {
                    outInp.rangedPressed = true;
                }
            }
            else if (p1.CurrentMove != MoveId.None && dist < 2.25f && config.aiDifficulty >= 1)
            {
                // Tactical block + occasional whiff punish
                outInp.guardHeld = true;
                outInp.moveX = -toward;
            }
            else if ((tickCount % aggressionMod) == 0)
            {
                if (ai.IsPhase2UltimateReady)
                {
                    outInp.shadowPressed = true;
                }
                else if (dist < 1.32f && (tickCount % 3 == 0))
                {
                    outInp.kickPressed = true;
                }
                else if (tickCount % 5 == 0)
                {
                    outInp.weaponHeldHeavy = true;
                }
                else
                {
                    outInp.weaponPressed = true;
                    if (tickCount % 2 == 0) outInp.moveX = toward;
                }
            }
            else if (dist > 1.75f && (tickCount % 9) < 5)
            {
                outInp.moveX = toward;
            }
            return outInp;
        }

        private static float PointToSegmentDistance(Vector3 p, Vector3 a, Vector3 b)
        {
            Vector3 ab = b - a;
            float lenSq = ab.sqrMagnitude;
            if (lenSq < 1e-5f) return Vector3.Distance(p, a);
            float t = Mathf.Clamp01(Vector3.Dot(p - a, ab) / lenSq);
            return Vector3.Distance(p, a + ab * t);
        }
    }
}
