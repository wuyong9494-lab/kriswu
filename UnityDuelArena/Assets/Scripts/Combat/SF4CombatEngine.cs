using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Fixed 60Hz Shadow Fight 4-parity combat engine running inside Unity URP:
    /// - 3-hit combo chains (Jab -> Cross -> Finisher) + Hit-Confirm Cancel Tree (zero cancel on whiff!).
    /// - Seamless Hold-Weapon Heavy Guard-Crush upgrade + Blade Clash + Throw Tech + Wall-Splat + Perfect Parry + Counter-Hit.
    /// - Authentic 4-hero kits: Xu Xiao Warhorse entrance / Shadow Chain pull / Dark Incarnation revival;
    ///   Wu Yong Shogun Retainer raid / Odachi; Sun Deng Somersault Cloud / Monkey Pillar dive;
    ///   Liu Quanwei Shadow Rift / Live 3D Shadow Beast Transformation + 18% hit/block lifesteal.
    /// - Emits all 37 Foley audio cues, haptics, and rich HUD telemetry back to SwiftUI via SF4NativeBridge.
    /// </summary>
    public sealed class SF4CombatEngine : MonoBehaviour
    {
        private SF4FighterController[] fighters;
        private SF4HitFeelDirector hitFeel;
        private SF4VFXPool vfxPool;
        private SF4StageAtmosphere stageAtmosphere;
        private SF4HeroPropsDirector propsDirector;
        private MatchLaunchConfig config;

        private FighterInputState latestHostInput;
        private readonly int[] latestMoveX = new int[2];
        private int hitStopTicks;
        private float fixedAccum;
        private int tickCount;
        private int[] wins = new int[2];
        private int[] comboCount = new int[2];
        private int[] comboDamage = new int[2];
        private int maxComboP1;
        private int counterHitsP1;
        private int parryCountP1;
        private int roundNumber = 1;
        private bool paused;
        private bool matchOver;
        private int winnerIndex = -1;
        private bool roundGongPlayed;
        private string eventBanner = "";
        private float eventBannerTimer;

        // Tactical AI state (human reaction delay + 3x spam habit-counter)
        private MoveId lastPlayerMove = MoveId.None;
        private int playerRepeatCount;
        private int aiDecisionCooldown;
        private int aiPlannedMoveX;

        private const float FixedDt = 1f / 60f;
        private const float ArenaHalfWidth = 4.35f;
        private const float MinBodySeparation = 0.96f;
        private const float ThrowMaxDist = 1.38f;
        private const int RangedCooldownMax = 210; // 3.5s

        private bool bridgeSubscribed;

        public void BeginMatch(
            MatchLaunchConfig cfg,
            SF4FighterController p1,
            SF4FighterController p2,
            SF4HitFeelDirector director,
            SF4VFXPool pool,
            SF4StageAtmosphere atmosphere = null,
            SF4HeroPropsDirector props = null)
        {
            config = cfg;
            fighters = new[] { p1, p2 };
            hitFeel = director;
            vfxPool = pool;
            stageAtmosphere = atmosphere;
            propsDirector = props;

            wins[0] = 0; wins[1] = 0;
            comboCount[0] = 0; comboCount[1] = 0;
            comboDamage[0] = 0; comboDamage[1] = 0;
            maxComboP1 = 0;
            counterHitsP1 = 0;
            parryCountP1 = 0;
            roundNumber = 1;
            latestMoveX[0] = 0; latestMoveX[1] = 0;
            matchOver = false;
            paused = false;
            winnerIndex = -1;
            hitStopTicks = 0;
            fixedAccum = 0f;
            tickCount = 0;
            roundGongPlayed = false;
            eventBanner = "";
            eventBannerTimer = 0f;

            ResetRoundPositions(resetForms: true);
            propsDirector?.ResetIntroSequence();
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
            wins[0] = 0; wins[1] = 0;
            comboCount[0] = 0; comboCount[1] = 0;
            comboDamage[0] = 0; comboDamage[1] = 0;
            maxComboP1 = 0;
            counterHitsP1 = 0;
            parryCountP1 = 0;
            roundNumber = 1;
            matchOver = false; paused = false; winnerIndex = -1;
            roundGongPlayed = false;
            eventBanner = "";
            eventBannerTimer = 0f;
            ResetRoundPositions(resetForms: true);
            propsDirector?.ResetIntroSequence();
            hitFeel.StartRound1Intro();
        }

        private void ResetRoundPositions(bool resetForms)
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
                fighters[i].RangedCooldownTicks = 0;
                fighters[i].HasUsedDarkIncarnation = false;
                fighters[i].Velocity = Vector3.zero;
                fighters[i].Facing = i == 0 ? 1f : -1f;
                fighters[i].ResetBladeSample();
                if (resetForms)
                {
                    fighters[i].Energy = 0;
                    fighters[i].ResetToBaseForm();
                }
                fighters[i].SyncLocomotionAnimation(0, false, false);
            }
            comboCount[0] = 0; comboCount[1] = 0;
            comboDamage[0] = 0; comboDamage[1] = 0;
        }

        private void ShowCallout(string text, float duration = 0.85f)
        {
            eventBanner = text;
            eventBannerTimer = duration;
        }

        private void Update()
        {
            if (fighters == null || paused) return;

            float unscaledDt = Mathf.Min(0.05f, Time.unscaledDeltaTime);

            if (eventBannerTimer > 0f)
            {
                eventBannerTimer -= unscaledDt;
                if (eventBannerTimer <= 0f) eventBanner = "";
            }

            if (hitFeel.IsIntroActive && (latestHostInput.weaponPressed || latestHostInput.kickPressed ||
                latestHostInput.rangedPressed || latestHostInput.shadowPressed || latestHostInput.moveX != 0))
            {
                hitFeel.SkipIntro();
                propsDirector?.HideAllIntroProps();
                fighters[0].transform.position = new Vector3(-1.55f, 0f, 0f);
                fighters[1].transform.position = new Vector3(1.55f, 0f, 0f);
                if (!roundGongPlayed)
                {
                    roundGongPlayed = true;
                    SF4NativeBridge.Instance?.EmitSound("roundGong", 0.88f, 0f);
                }
            }

            bool p1Shadow = fighters[0].CurrentMove == MoveId.Phase2Ultimate || fighters[0].CurrentMove == MoveId.ShadowArt || fighters[0].IsBeastForm;
            bool p2Shadow = fighters[1].CurrentMove == MoveId.Phase2Ultimate || fighters[1].CurrentMove == MoveId.ShadowArt || fighters[1].IsBeastForm;
            bool shadowWorld = fighters[0].CurrentMove == MoveId.Phase2Ultimate ||
                               fighters[1].CurrentMove == MoveId.Phase2Ultimate ||
                               fighters[0].CurrentMove == MoveId.ShadowArt ||
                               fighters[1].CurrentMove == MoveId.ShadowArt;

            hitFeel.Step(unscaledDt,
                fighters[0].transform.position, fighters[0].Facing,
                fighters[1].transform.position, fighters[1].Facing,
                shadowWorld);

            if (hitFeel.IsIntroActive)
            {
                propsDirector?.StepIntroEntrances(hitFeel.IntroElapsed, fighters, vfxPool);
                if (hitFeel.IntroElapsed >= 2.85f && !roundGongPlayed)
                {
                    roundGongPlayed = true;
                    SF4NativeBridge.Instance?.EmitSound("roundGong", 0.90f, 0f);
                }
            }
            else
            {
                propsDirector?.HideAllIntroProps();
                propsDirector?.StepCombatProps(unscaledDt);
            }

            vfxPool.StepUnscaled(unscaledDt, hitFeel.MainCamera);

            Vector3 midFocus = (fighters[0].transform.position + fighters[1].transform.position) * 0.5f;
            HeroId shadowHero = p1Shadow ? fighters[0].Hero : fighters[1].Hero;
            stageAtmosphere?.UpdateShadowLight(midFocus, SF4HeroCatalog.SignatureHdrColor(shadowHero), shadowWorld ? 1f : (p1Shadow || p2Shadow ? 0.35f : 0f));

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
                fighters[i].SyncLocomotionAnimation(hitFeel.IsIntroActive ? 0 : latestMoveX[i], isWinner, isLoser);
                fighters[i].UpdateVisuals(unscaledDt, shadowWorld ? 1f : 0f, frozen, animScale);
            }

            if (tickCount % 3 == 0 && SF4NativeBridge.Instance != null)
            {
                string activeBanner = !string.IsNullOrEmpty(hitFeel.ActiveBanner) ? hitFeel.ActiveBanner : eventBanner;
                int rangedCdPct = Mathf.Clamp(Mathf.RoundToInt(fighters[0].RangedCooldownTicks * 100f / RangedCooldownMax), 0, 100);
                SF4NativeBridge.Instance.EmitHudSnapshot(new SF4NativeBridge.HudSnapshotPacket
                {
                    p1Hp = fighters[0].Health,
                    p1MaxHp = fighters[0].MaxHealth,
                    p1Energy = fighters[0].Energy,
                    p1Guard = fighters[0].GuardMeter,
                    p1UltReady = fighters[0].IsPhase2UltimateReady,
                    p1RangedCd = rangedCdPct,
                    p1ShadowActive = p1Shadow,
                    p2Hp = fighters[1].Health,
                    p2MaxHp = fighters[1].MaxHealth,
                    p2Energy = fighters[1].Energy,
                    p2Guard = fighters[1].GuardMeter,
                    p2ShadowActive = p2Shadow,
                    p1Wins = wins[0],
                    p2Wins = wins[1],
                    roundNumber = roundNumber,
                    comboHits = comboCount[0],
                    comboDamage = comboDamage[0],
                    maxCombo = maxComboP1,
                    counterHits = counterHitsP1,
                    parryCount = parryCountP1,
                    banner = activeBanner,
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

            FighterInputState p2Input = EvaluateTacticalAIInput();
            latestMoveX[0] = p1Input.moveX;
            latestMoveX[1] = p2Input.moveX;

            StepFighter(0, p1Input);
            StepFighter(1, p2Input);
            ResolveBodyPushback();

            // Check simultaneous Blade Clash (拼刀) before unilateral hit resolution
            if (!TryResolveBladeClash())
            {
                ResolveStrikes(0, 1);
                ResolveStrikes(1, 0);
            }
        }

        private void StepFighter(int idx, FighterInputState input)
        {
            var f = fighters[idx];
            var opp = fighters[1 - idx];
            float pan = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);

            if (f.ParryWindowTicks > 0) f.ParryWindowTicks--;
            if (f.ParryCooldownTicks > 0) f.ParryCooldownTicks--;
            if (f.GuardLockoutTicks > 0) f.GuardLockoutTicks--;
            if (f.RangedCooldownTicks > 0) f.RangedCooldownTicks--;

            if (f.CurrentMove == MoveId.None)
            {
                f.Facing = opp.transform.position.x >= f.transform.position.x ? 1f : -1f;
            }

            if (f.KnockdownTicks > 0)
            {
                f.KnockdownTicks--;
                f.IsGuarding = false;
                f.IsCrouching = false;
            }
            else if (f.StunTicks > 0)
            {
                f.StunTicks--;
                if (f.StunTicks == 0)
                {
                    f.IsGuarding = false;
                    comboCount[1 - idx] = 0;
                    comboDamage[1 - idx] = 0;
                }
            }
            else if (f.CurrentMove != MoveId.None)
            {
                var data = SF4HeroCatalog.FrameData(f.Hero, f.CurrentMove);
                f.MoveAge++;

                // Seamless Hold-Weapon upgrade: holding weapon during early Jab startup morphs into Guard-Crush Heavy!
                if (input.weaponHeldHeavy && f.CurrentMove == MoveId.Jab && f.MoveAge <= 14 && !f.MoveConnected)
                {
                    StartMove(idx, f, MoveId.Heavy);
                    SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.82f, pan);
                    vfxPool.SpawnSparkImpact(f.SampleStrikeLimbPosition(false), new Color(2.4f, 1.3f, 0.35f, 1f), 0.9f, 0.20f, false);
                    return;
                }

                // Queue 3-hit weapon combo (Jab -> Cross -> Finisher)
                if (input.weaponPressed && (f.CurrentMove == MoveId.Jab || f.CurrentMove == MoveId.Cross)
                    && f.MoveAge >= Mathf.Max(4, data.startup - 2))
                {
                    f.QueuedNextCombo = true;
                }

                // Hit-Confirm Cancel Tree: ONLY when move connected (never on whiff!)
                if (f.MoveConnected && f.MoveAge >= data.startup + data.active && f.MoveAge <= data.startup + data.active + data.recovery / 2)
                {
                    if (input.shadowPressed && f.IsPhase2UltimateReady)
                    {
                        TriggerPhase2Ultimate(idx, f);
                        return;
                    }
                    if (input.shadowPressed && f.Energy >= 60)
                    {
                        TriggerShadowArt(idx, f);
                        return;
                    }
                    if (f.CurrentMove == MoveId.Jab || f.CurrentMove == MoveId.Cross)
                    {
                        if (input.kickPressed)
                        {
                            StartMove(idx, f, input.vertical < 0 ? MoveId.KickDown : (input.moveX == (int)f.Facing ? MoveId.KickForward : MoveId.Kick));
                            return;
                        }
                        if (input.rangedPressed && f.RangedCooldownTicks == 0)
                        {
                            TriggerRangedSkill(idx, f, opp);
                            return;
                        }
                    }
                }

                // Active-frame onset: VFX + root-motion lunge + weapon swing sound!
                if (f.MoveAge == data.startup)
                {
                    SpawnMoveOnsetVFXAndSound(idx, f, pan);
                    ApplyRootMotionStepIn(f);
                }

                // Smoothly chain into next 3-hit combo step
                if (f.QueuedNextCombo && f.MoveAge >= data.startup + data.active + 2)
                {
                    MoveId next = f.CurrentMove == MoveId.Jab ? MoveId.Cross : MoveId.Finisher;
                    StartMove(idx, f, next);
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
                bool grounded = f.transform.position.y <= 0.02f;
                f.IsCrouching = grounded && input.vertical < 0;

                bool canGuard = f.GuardLockoutTicks == 0 && (input.guardHeld || input.moveX == 0 || input.moveX == -(int)f.Facing);
                f.IsGuarding = canGuard;
                if (input.guardHeld && f.ParryCooldownTicks == 0)
                {
                    f.ParryWindowTicks = 7;
                    f.ParryCooldownTicks = 18;
                }
                if (!f.IsGuarding) f.GuardMeter = Mathf.Min(1000, f.GuardMeter + 4);

                float dist = Mathf.Abs(opp.transform.position.x - f.transform.position.x);

                if (input.shadowPressed && f.IsPhase2UltimateReady && (input.vertical > 0 || (input.moveX == 0 && input.vertical == 0)))
                {
                    TriggerPhase2Ultimate(idx, f);
                }
                else if (input.shadowPressed && f.Energy >= 60)
                {
                    TriggerShadowArt(idx, f);
                }
                else if (input.rangedPressed && f.RangedCooldownTicks == 0)
                {
                    TriggerRangedSkill(idx, f, opp);
                }
                else if (input.weaponHeldHeavy)
                {
                    StartMove(idx, f, MoveId.Heavy);
                    SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.80f, pan);
                }
                else if (input.weaponPressed)
                {
                    if (dist <= ThrowMaxDist && input.moveX == (int)f.Facing) StartMove(idx, f, MoveId.ThrowForward);
                    else if (dist <= ThrowMaxDist && input.moveX == -(int)f.Facing) StartMove(idx, f, MoveId.ThrowBack);
                    else if (input.vertical > 0) StartMove(idx, f, MoveId.WeaponUp);
                    else if (input.vertical < 0) StartMove(idx, f, MoveId.WeaponDown);
                    else if (input.moveX == (int)f.Facing) StartMove(idx, f, MoveId.WeaponForward);
                    else if (input.moveX == -(int)f.Facing) StartMove(idx, f, MoveId.WeaponBack);
                    else StartMove(idx, f, MoveId.Jab);
                }
                else if (input.kickPressed)
                {
                    if (input.vertical > 0) StartMove(idx, f, MoveId.KickUp);
                    else if (input.vertical < 0) StartMove(idx, f, MoveId.KickDown);
                    else if (input.moveX == (int)f.Facing) StartMove(idx, f, MoveId.KickForward);
                    else StartMove(idx, f, MoveId.Kick);
                }
                else if (input.vertical > 0 && grounded)
                {
                    f.IsGuarding = false;
                    f.IsCrouching = false;
                    f.Velocity = new Vector3(input.moveX * 2.5f, 6.2f, 0f);
                    SF4NativeBridge.Instance?.EmitSound("rollClothArmor", 0.65f, pan);
                }
                else if (input.moveX != 0 && !f.IsCrouching)
                {
                    float speed = input.moveX == (int)f.Facing ? 2.80f : 2.15f;
                    f.transform.position += new Vector3(input.moveX * speed * FixedDt, 0f, 0f);
                    if (grounded && (tickCount % 18) == 0)
                    {
                        SF4NativeBridge.Instance?.EmitSound("footstepStone", 0.42f, pan);
                    }
                }
            }

            // Integrate knockback, gravity, and Wall-Splat at arena edges!
            Vector3 p = f.transform.position + f.Velocity * FixedDt;
            Vector3 v = f.Velocity;
            if (p.y > 0f || v.y > 0f)
            {
                v.y -= 16.5f * FixedDt;
                if (p.y <= 0f)
                {
                    if (v.y < -4.5f)
                    {
                        SF4NativeBridge.Instance?.EmitSound("footstepStone", 0.72f, pan);
                    }
                    p.y = 0f;
                    v.y = 0f;
                }
            }

            // Wall-Splat bounce when heavily knocked into arena boundary!
            if (f.StunTicks > 10 && Mathf.Abs(p.x) >= ArenaHalfWidth && Mathf.Abs(v.x) > 3.2f)
            {
                float bounceDir = p.x > 0f ? -1f : 1f;
                v.x = bounceDir * 2.4f;
                v.y = Mathf.Max(v.y, 2.8f);
                f.StunTicks += 16;
                hitFeel.TriggerImpact(new Vector2(bounceDir, 0.2f), true, false);
                vfxPool.SpawnSparkImpact(new Vector3(p.x, 1.1f, 0f), new Color(1.4f, 1.2f, 0.9f, 1f), 1.35f, 0.28f, true);
                SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.82f, pan);
                ShowCallout("撞墙反弹！", 0.65f);
            }

            v.x *= 0.85f;
            p.x = Mathf.Clamp(p.x, -ArenaHalfWidth, ArenaHalfWidth);
            f.transform.position = p;
            f.Velocity = v;
        }

        private void TriggerPhase2Ultimate(int idx, SF4FighterController f)
        {
            float pan = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);
            f.Energy = 0;
            if (f.Hero == HeroId.LiuQuanwei && !f.IsBeastForm)
            {
                f.TransformToBeastForm();
                SF4NativeBridge.Instance?.EmitSound("emperorVoidRoar", 0.96f, pan);
            }
            StartMove(idx, f, MoveId.Phase2Ultimate);
            hitFeel.TriggerPhase2Ultimate(idx, f.Facing, f.Hero);
            vfxPool.SpawnUltimateSuperFlash(f.transform.position, f.Hero);
            SF4NativeBridge.Instance?.EmitSound("phase2SlowMoBoom", 0.98f, pan);
            SF4NativeBridge.Instance?.EmitSound("shadowSubBass", 0.90f, pan);
            SF4NativeBridge.Instance?.EmitHaptic(2, 1.0f);
        }

        private void TriggerShadowArt(int idx, SF4FighterController f)
        {
            float pan = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);
            f.Energy -= 60;
            if (f.Hero == HeroId.LiuQuanwei && !f.IsBeastForm)
            {
                f.TransformToBeastForm();
                ShowCallout("暗影兽化！", 0.90f);
                SF4NativeBridge.Instance?.EmitSound("beastRoar", 0.95f, pan);
            }
            StartMove(idx, f, MoveId.ShadowArt);
            vfxPool.SpawnInkCloud(f.transform.position + Vector3.up * 1.0f, SF4HeroCatalog.SignatureHdrColor(f.Hero) * 0.85f, 1.95f, 0.58f);
            SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.90f, pan);
            SF4NativeBridge.Instance?.EmitHaptic(1, 0.82f);
        }

        private void TriggerRangedSkill(int idx, SF4FighterController f, SF4FighterController opp)
        {
            f.RangedCooldownTicks = RangedCooldownMax;
            StartMove(idx, f, MoveId.Ranged);
            if (f.Hero == HeroId.SunDeng)
            {
                // Sun Deng vaults high atop his Jingu Pillar and dives forward!
                f.Velocity = new Vector3(f.Facing * 2.8f, 6.4f, 0f);
            }
            propsDirector?.TriggerRangedProp(idx, f, opp, vfxPool);
        }

        private static void ApplyRootMotionStepIn(SF4FighterController f)
        {
            if (f.CurrentMove == MoveId.WeaponBack || f.CurrentMove == MoveId.Ranged) return;
            float lunge = f.CurrentMove switch
            {
                MoveId.Phase2Ultimate => 3.8f,
                MoveId.ShadowArt => 3.2f,
                MoveId.Heavy => 2.7f,
                MoveId.WeaponForward => 2.6f,
                MoveId.Finisher => 2.3f,
                MoveId.KickForward => 2.2f,
                MoveId.Cross => 1.5f,
                MoveId.Jab => 1.15f,
                _ => 1.1f
            };
            f.Velocity = new Vector3(f.Facing * lunge, f.Velocity.y, 0f);
        }

        private void SpawnMoveOnsetVFXAndSound(int idx, SF4FighterController f, float pan)
        {
            Color sig = SF4HeroCatalog.SignatureHdrColor(f.Hero);

            if (f.CurrentMove == MoveId.Ranged)
            {
                Vector3 castPos = f.transform.position + new Vector3(f.Facing * 1.15f, 1.12f, 0f);
                if (f.Hero == HeroId.SunDeng)
                    vfxPool.SpawnGoldenCloud(f.transform.position + Vector3.up * 0.35f, 1.65f, 0.55f, new Vector3(f.Facing * 1.8f, 0.4f, 0f));
                else if (f.Hero == HeroId.XuXiao)
                    vfxPool.SpawnLightning(castPos, sig, 2.2f, 0.30f);
                else
                    vfxPool.SpawnInkCloud(castPos, sig * 0.85f, 1.45f, 0.45f, new Vector3(f.Facing * 4.2f, 0f, 0f));
                vfxPool.SpawnSlash3D(castPos, Quaternion.Euler(4f, f.Facing >= 0 ? 0f : 180f, 0f), sig, 1.18f, 0.24f, wide: true);
                return;
            }

            if (IsKickMove(f.CurrentMove))
            {
                SF4NativeBridge.Instance?.EmitSound("kickWhoosh", 0.72f, pan);
                return;
            }
            if (f.CurrentMove == MoveId.ThrowForward || f.CurrentMove == MoveId.ThrowBack)
            {
                SF4NativeBridge.Instance?.EmitSound("vocalEffortLight", 0.72f, pan);
                return;
            }

            bool wide = f.CurrentMove == MoveId.Heavy || f.CurrentMove == MoveId.Finisher
                || f.CurrentMove == MoveId.Phase2Ultimate || f.CurrentMove == MoveId.ShadowArt;

            string swingCue = f.Hero switch
            {
                HeroId.WuYong => wide ? "odachiSlice" : "bladeWhooshLight",
                HeroId.XuXiao => wide ? "greatswordChime" : "bladeWhooshHeavy",
                HeroId.SunDeng => wide ? "monkeyStaffCrack" : "bladeWhooshLight",
                _ => f.IsBeastForm ? "emperorBeastClaw" : (wide ? "bladeWhooshHeavy" : "bladeWhooshLight")
            };
            SF4NativeBridge.Instance?.EmitSound(swingCue, wide ? 0.88f : 0.72f, pan);

            float pitch = f.CurrentMove == MoveId.WeaponUp ? -32f : (f.CurrentMove == MoveId.WeaponDown ? 24f : (wide ? 10f : -14f));
            float roll = f.CurrentMove == MoveId.Cross ? -22f : (wide ? -8f : 16f);
            Quaternion slashRot = Quaternion.Euler(pitch, f.Facing >= 0 ? 0f : 180f, roll);
            vfxPool.SpawnSlash3D(
                f.transform.position + new Vector3(f.Facing * 0.52f, 1.12f, 0f),
                slashRot,
                sig,
                wide ? 1.36f : 0.96f,
                wide ? 0.28f : 0.19f,
                wide
            );
            _ = idx;
        }

        private bool TryResolveBladeClash()
        {
            var a = fighters[0];
            var b = fighters[1];
            if (a.CurrentMove == MoveId.None || b.CurrentMove == MoveId.None) return false;
            if (IsKickMove(a.CurrentMove) || IsKickMove(b.CurrentMove)) return false;
            if (a.CurrentMove == MoveId.ThrowForward || a.CurrentMove == MoveId.ThrowBack)
            {
                // Throw Tech (拆投) if opponent also throws within 6 frames!
                if ((b.CurrentMove == MoveId.ThrowForward || b.CurrentMove == MoveId.ThrowBack) && Mathf.Abs(a.MoveAge - b.MoveAge) <= 6)
                {
                    a.CurrentMove = MoveId.None; b.CurrentMove = MoveId.None;
                    a.Velocity = new Vector3(-a.Facing * 3.8f, 0f, 0f);
                    b.Velocity = new Vector3(-b.Facing * 3.8f, 0f, 0f);
                    hitStopTicks = 7;
                    Vector3 mid = (a.transform.position + b.transform.position) * 0.5f + Vector3.up * 1.1f;
                    vfxPool.SpawnSparkImpact(mid, new Color(1.6f, 2.0f, 2.5f, 1f), 1.6f, 0.30f, true);
                    SF4NativeBridge.Instance?.EmitSound("bladeClashGrind", 0.90f, 0f);
                    SF4NativeBridge.Instance?.EmitHaptic(1, 0.85f);
                    ShowCallout("拆投！", 0.72f);
                    return true;
                }
                return false;
            }

            var da = SF4HeroCatalog.FrameData(a.Hero, a.CurrentMove);
            var db = SF4HeroCatalog.FrameData(b.Hero, b.CurrentMove);
            bool aActive = a.MoveAge >= da.startup && a.MoveAge < da.startup + da.active && !a.MoveConnected;
            bool bActive = b.MoveAge >= db.startup && b.MoveAge < db.startup + db.active && !b.MoveConnected;
            if (!aActive || !bActive) return false;
            if (Mathf.Abs(a.transform.position.x - b.transform.position.x) > 2.35f) return false;

            // Dramatic Blade Clash (拼刀)!
            a.MoveConnected = true; b.MoveConnected = true;
            a.CurrentMove = MoveId.None; b.CurrentMove = MoveId.None;
            a.Velocity = new Vector3(-a.Facing * 3.2f, 0f, 0f);
            b.Velocity = new Vector3(-b.Facing * 3.2f, 0f, 0f);
            a.TriggerGuardImpactFlash(); b.TriggerGuardImpactFlash();
            hitStopTicks = 9;
            Vector3 clashPt = (a.transform.position + b.transform.position) * 0.5f + Vector3.up * 1.15f;
            hitFeel.TriggerImpact(Vector2.right, true, true);
            vfxPool.SpawnSparkImpact(clashPt, new Color(2.6f, 2.3f, 1.5f, 1f), 2.15f, 0.42f, true);
            SF4NativeBridge.Instance?.EmitSound("bladeClashGrind", 0.96f, 0f);
            SF4NativeBridge.Instance?.EmitHaptic(2, 0.95f);
            ShowCallout("拼刀！", 0.78f);
            return true;
        }

        private static bool IsKickMove(MoveId move)
        {
            return move == MoveId.Kick || move == MoveId.KickForward || move == MoveId.KickUp || move == MoveId.KickDown;
        }

        private void StartMove(int idx, SF4FighterController f, MoveId move)
        {
            if (idx == 0)
            {
                if (move == lastPlayerMove) playerRepeatCount++;
                else { lastPlayerMove = move; playerRepeatCount = 1; }
            }
            f.CurrentMove = move;
            f.MoveAge = 0;
            f.MoveConnected = false;
            f.MoveHitsLanded = 0;
            f.QueuedNextCombo = false;
            f.IsGuarding = false;
            f.IsCrouching = false;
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

            // High attacks whiff cleanly over a crouching defender!
            if (data.isHigh && def.IsCrouching) return;

            int allowedHits = Mathf.Max(1, data.hitCount);
            if (atk.MoveHitsLanded >= allowedHits) return;
            int hitSpacing = Mathf.Max(1, data.active / allowedHits);
            if (atk.MoveHitsLanded > 0 && (atk.MoveAge - data.startup) < atk.MoveHitsLanded * hitSpacing) return;

            Vector3 defCenter = def.transform.position + Vector3.up * 1.05f;
            float dxSigned = (def.transform.position.x - atk.transform.position.x) * atk.Facing;
            float absDx = Mathf.Abs(def.transform.position.x - atk.transform.position.x);
            Vector3 contactPt = defCenter - new Vector3(atk.Facing * 0.25f, 0f, 0f);
            float pan = Mathf.Clamp(contactPt.x / 4.0f, -0.7f, 0.7f);
            bool hitValid;

            if (atk.CurrentMove == MoveId.ThrowForward || atk.CurrentMove == MoveId.ThrowBack)
            {
                hitValid = absDx <= ThrowMaxDist + 0.14f;
            }
            else if (atk.CurrentMove == MoveId.Ranged)
            {
                hitValid = dxSigned >= -0.2f && dxSigned <= 4.10f;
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
                float tolerance = (data.isPhase2Ultimate || atk.CurrentMove == MoveId.ShadowArt) ? 0.90f : 0.65f;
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
                def.GuardMeter = Mathf.Min(1000, def.GuardMeter + 260);
                def.TriggerGuardImpactFlash();
                atk.CurrentMove = MoveId.None;
                atk.StunTicks = 28;
                hitStopTicks = 7;
                if (defIdx == 0) parryCountP1++;
                hitFeel.TriggerImpact(new Vector2(-atk.Facing, 0.2f), true, true);
                vfxPool.SpawnSparkImpact(contactPt, new Color(1.4f, 2.3f, 2.9f, 1f), 1.90f, 0.38f, heavy: true);
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.94f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(2, 0.95f);
                ShowCallout("精准弹反！", 0.78f);
                return;
            }

            // Standard Block / Guard Break check
            if (!data.breaksBlock && def.IsGuarding)
            {
                int drain = (atk.CurrentMove == MoveId.Heavy || atk.CurrentMove == MoveId.Finisher) ? 380 : 140;
                def.GuardMeter = Mathf.Max(0, def.GuardMeter - drain);
                def.TriggerGuardImpactFlash();
                // Liu Quanwei Beast lifesteal works on block too!
                if (atk.Hero == HeroId.LiuQuanwei && atk.IsBeastForm)
                {
                    atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + Mathf.RoundToInt(data.damage * 0.12f));
                }

                if (def.GuardMeter == 0)
                {
                    def.IsGuarding = false;
                    def.StunTicks = 48;
                    def.GuardMeter = 420;
                    def.TriggerHitRecoil(atk.Facing, true, data.isHigh, data.isLow);
                    hitStopTicks = 8;
                    hitFeel.TriggerImpact(new Vector2(atk.Facing, 0.1f), true, true);
                    vfxPool.SpawnSparkImpact(contactPt, new Color(2.5f, 0.45f, 0.25f, 1f), 2.0f, 0.40f, heavy: true);
                    SF4NativeBridge.Instance?.EmitSound("guardBreak", 0.95f, pan);
                    ShowCallout("破 防！", 0.85f);
                }
                else
                {
                    def.StunTicks = data.blockStunTicks;
                    def.Velocity = new Vector3(atk.Facing * 1.6f, 0f, 0f);
                    hitStopTicks = 4;
                    hitFeel.TriggerImpact(new Vector2(atk.Facing, 0f), false, false);
                    vfxPool.SpawnSparkImpact(contactPt, new Color(1.5f, 1.9f, 2.5f, 1f), 1.05f, 0.24f, heavy: false);
                    SF4NativeBridge.Instance?.EmitSound("blockClang", 0.84f, pan);
                }
                atk.Energy = Mathf.Min(100, atk.Energy + 8);
                def.Energy = Mathf.Min(100, def.Energy + 6);
                SF4NativeBridge.Instance?.EmitHaptic(0, 0.65f);
                return;
            }

            // Clean Hit / Counter-Hit!
            bool counterHit = def.CurrentMove != MoveId.None && def.MoveAge < SF4HeroCatalog.FrameData(def.Hero, def.CurrentMove).startup;
            int rawDmg = atk.IsBeastForm ? (data.damage * 116) / 100 : data.damage;
            int finalDmg = counterHit ? (rawDmg * 128) / 100 : rawDmg;
            def.Health = Mathf.Max(0, def.Health - finalDmg);
            def.CurrentMove = MoveId.None;
            def.QueuedNextCombo = false;
            def.StunTicks = data.stunTicks + (counterHit ? 12 : 0);
            if (data.knocksDown) def.KnockdownTicks = 54;

            // Xu Xiao Shadow Chain yanks opponent cleanly toward Xu Xiao!
            float kbSign = atk.Facing;
            float launchY = (data.launches || counterHit || (atk.Hero == HeroId.XuXiao && atk.CurrentMove == MoveId.Ranged)) ? 5.1f : 0f;
            def.Velocity = new Vector3(kbSign * (data.knockback * 2.5f), launchY, 0f);
            def.TriggerHitRecoil(atk.Facing, heavy || counterHit, data.isHigh, data.isLow);

            // Liu Quanwei Beast Form 18% lifesteal on hit!
            if (atk.Hero == HeroId.LiuQuanwei && atk.IsBeastForm)
            {
                atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + Mathf.RoundToInt(finalDmg * 0.18f));
            }

            atk.Energy = Mathf.Min(100, atk.Energy + (counterHit ? 20 : 12));
            def.Energy = Mathf.Min(100, def.Energy + 10);
            comboCount[atkIdx]++;
            comboDamage[atkIdx] += finalDmg;
            if (atkIdx == 0)
            {
                if (comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];
                if (counterHit) counterHitsP1++;
            }

            hitStopTicks = Mathf.Clamp(data.hitStop + (counterHit ? 3 : 0), 3, 11);
            hitFeel.TriggerImpact(new Vector2(atk.Facing, data.launches ? 0.4f : 0.1f), heavy, counterHit || data.isPhase2Ultimate);
            vfxPool.SpawnSparkImpact(contactPt, SF4HeroCatalog.SignatureHdrColor(atk.Hero), heavy ? 1.80f : 1.25f, heavy ? 0.38f : 0.28f, heavy || counterHit);

            if (data.knocksDown || data.isPhase2Ultimate)
            {
                vfxPool.SpawnGroundFissure(def.transform.position, atk.Facing, SF4HeroCatalog.SignatureHdrColor(atk.Hero));
            }

            // Layered authentic Foley impact sound!
            if (atk.CurrentMove == MoveId.ThrowForward || atk.CurrentMove == MoveId.ThrowBack)
                SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.94f, pan);
            else if (counterHit || data.isPhase2Ultimate)
                SF4NativeBridge.Instance?.EmitSound("criticalHit", 0.96f, pan);
            else if (data.isHigh)
                SF4NativeBridge.Instance?.EmitSound("headHit", 0.90f, pan);
            else
                SF4NativeBridge.Instance?.EmitSound(heavy ? "hitHeavy" : "hitLight", heavy ? 0.92f : 0.80f, pan);

            if (heavy || counterHit)
            {
                SF4NativeBridge.Instance?.EmitSound("vocalHurt", 0.72f, pan);
            }
            if (counterHit) ShowCallout("破 招！", 0.78f);

            SF4NativeBridge.Instance?.EmitHaptic(heavy || counterHit ? 1 : 0, heavy ? 0.95f : 0.72f);

            // Xu Xiao Passive: Dark Incarnation Revival (once per round on fatal blow!)
            if (def.Health == 0 && def.Hero == HeroId.XuXiao && !def.HasUsedDarkIncarnation)
            {
                def.HasUsedDarkIncarnation = true;
                def.Health = Mathf.RoundToInt(def.MaxHealth * 0.24f);
                def.KnockdownTicks = 0;
                def.StunTicks = 0;
                def.Energy = Mathf.Min(100, def.Energy + 45);
                atk.Velocity = new Vector3(-atk.Facing * 4.5f, 3.2f, 0f);
                hitFeel.TriggerImpact(Vector2.up, true, true);
                vfxPool.SpawnUltimateSuperFlash(def.transform.position, HeroId.XuXiao);
                SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.96f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(2, 1.0f);
                ShowCallout("暗影化身 · 复苏！", 1.25f);
                return;
            }

            if (def.Health == 0)
            {
                SF4NativeBridge.Instance?.EmitSound("koFinishBoom", 0.98f, pan);
                wins[atkIdx]++;
                if (wins[atkIdx] >= 2)
                {
                    matchOver = true;
                    winnerIndex = atkIdx;
                    atk.PlayVictoryAnimation();
                    ShowCallout(atkIdx == 0 ? "完 胜！" : "战 败", 2.0f);
                    SF4NativeBridge.Instance?.EmitMatchFinished(atkIdx);
                }
                else
                {
                    roundNumber++;
                    ResetRoundPositions(resetForms: false);
                    ShowCallout($"第 {roundNumber} 回合 · 交锋！", 1.25f);
                    SF4NativeBridge.Instance?.EmitSound("roundGong", 0.90f, 0f);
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

        private FighterInputState EvaluateTacticalAIInput()
        {
            var ai = fighters[1];
            var p1 = fighters[0];
            var outInp = new FighterInputState();
            if (ai.CurrentMove != MoveId.None || ai.StunTicks > 0 || ai.KnockdownTicks > 0) return outInp;

            float dx = p1.transform.position.x - ai.transform.position.x;
            float dist = Mathf.Abs(dx);
            int toward = dx >= 0 ? 1 : -1;

            // Human-like reaction delay cadence by difficulty (Learning 22f / Normal 13f / Master 7f)
            int reactionCadence = config.aiDifficulty == 0 ? 22 : (config.aiDifficulty == 1 ? 13 : 7);

            // Anti-spam habit counter: if player spams same attack 3+ times, AI blocks & whiff-punishes!
            if (playerRepeatCount >= 3 && p1.CurrentMove != MoveId.None && dist < 2.4f && config.aiDifficulty >= 1)
            {
                outInp.guardHeld = true;
                outInp.moveX = -toward;
                return outInp;
            }

            if (aiDecisionCooldown > 0)
            {
                aiDecisionCooldown--;
                outInp.moveX = aiPlannedMoveX;
                return outInp;
            }
            aiDecisionCooldown = reactionCadence;

            // Whiff punish when player is in recovery!
            if (p1.CurrentMove != MoveId.None && p1.GuardLockoutTicks > 0 && dist < 2.25f)
            {
                outInp.weaponPressed = true;
                outInp.moveX = toward;
                return outInp;
            }

            // Desperate comeback Phase-2 Ultimate or Shadow Art
            if (ai.IsPhase2UltimateReady && dist < 2.5f && (ai.Health < ai.MaxHealth * 0.55f || config.aiDifficulty == 2))
            {
                outInp.shadowPressed = true;
                return outInp;
            }
            if (ai.Energy >= 60 && dist < 2.2f && (tickCount % 5 == 0))
            {
                outInp.shadowPressed = true;
                return outInp;
            }

            if (dist > 2.45f)
            {
                aiPlannedMoveX = toward;
                outInp.moveX = toward;
                if (dist <= 3.8f && ai.RangedCooldownTicks == 0 && (tickCount % 3 == 0))
                {
                    outInp.rangedPressed = true;
                }
            }
            else if (p1.CurrentMove != MoveId.None && dist < 2.2f && config.aiDifficulty >= 1)
            {
                outInp.guardHeld = true;
                aiPlannedMoveX = -toward;
                outInp.moveX = -toward;
            }
            else
            {
                aiPlannedMoveX = (tickCount % 4 == 0) ? -toward : toward;
                int roll = (tickCount / Mathf.Max(1, reactionCadence)) % 7;
                if (dist <= ThrowMaxDist && roll == 0 && config.aiDifficulty >= 1)
                {
                    outInp.weaponPressed = true;
                    outInp.moveX = toward;
                }
                else if (dist < 1.38f && roll == 1)
                {
                    outInp.kickPressed = true;
                }
                else if (roll == 2)
                {
                    outInp.weaponHeldHeavy = true;
                }
                else if (roll == 3)
                {
                    outInp.weaponPressed = true;
                    outInp.vertical = -1;
                }
                else if (roll <= 5)
                {
                    outInp.weaponPressed = true;
                    if (roll == 4) outInp.moveX = toward;
                }
                else
                {
                    outInp.moveX = aiPlannedMoveX;
                }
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
