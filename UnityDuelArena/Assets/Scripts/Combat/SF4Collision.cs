using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Continuous Swept 3D Weapon-Capsule vs Multi-Zone (Head / Torso / Legs) Hurt-Capsule Collision,
    /// ported directly from Swift's battle-tested DuelShadowArenaCollision & DuelWeaponCapsule:
    /// - Calibrated to all 4 private hero GLBs' true weapon + arm extension reach (XuXiao 1.86m, SunDeng 1.84m, WuYong 1.78m, Liu 1.04m/1.34m Beast).
    /// - Combines swept anatomical weapon arc capsules UNION live 3D skeletal blade segment sweep so strikes NEVER whiff at real fighting range!
    /// - Preserves authentic SF4 verticality: jumps vault cleanly OVER low sweeps (WeaponDown/KickDown), crouching ducks High kicks/projectiles/Chain!
    /// </summary>
    public static class SF4Collision
    {
        public struct Capsule
        {
            public Vector3 a;
            public Vector3 b;
            public float radius;

            public Capsule(Vector3 a, Vector3 b, float radius)
            {
                this.a = a;
                this.b = b;
                this.radius = radius;
            }
        }

        public static float WeaponLengthMeters(HeroId hero, bool isBeastForm) => hero switch
        {
            HeroId.XuXiao => 1.86f,
            HeroId.SunDeng => 1.84f,
            HeroId.WuYong => 1.78f,
            HeroId.LiuQuanwei => isBeastForm ? 1.34f : 1.04f,
            _ => 1.65f
        };

        public static void GetHurtCapsules(
            SF4FighterController def,
            out Capsule head,
            out Capsule torso,
            out Capsule legs)
        {
            Vector3 p = def.transform.position;
            float fx = p.x;
            float fy = p.y;
            float dir = def.Facing;

            bool manualCrouch = def.IsCrouching;
            bool lowAction = def.CurrentMove == MoveId.WeaponDown
                || def.CurrentMove == MoveId.KickDown
                || def.CurrentMove == MoveId.WakeupKick
                || def.CurrentMove == MoveId.RollForward
                || def.CurrentMove == MoveId.RollBack;
            bool downed = def.KnockdownTicks > 0 && fy <= 0.04f;
            if (downed)
            {
                // Prone hurtboxes flush to stone floor so OTG moves genuinely connect and non-OTG ground swings clear cleanly!
                head = new Capsule(
                    new Vector3(fx - dir * 0.48f, 0.16f, 0f),
                    new Vector3(fx - dir * 0.30f, 0.34f, 0f),
                    0.14f
                );
                torso = new Capsule(
                    new Vector3(fx - dir * 0.24f, 0.12f, 0f),
                    new Vector3(fx + dir * 0.22f, 0.30f, 0f),
                    0.22f
                );
                legs = new Capsule(
                    new Vector3(fx + dir * 0.18f, 0.08f, 0f),
                    new Vector3(fx + dir * 0.56f, 0.24f, 0f),
                    0.18f
                );
                return;
            }

            float duckOffset = manualCrouch ? -0.58f : (lowAction ? -0.40f : 0f);

            head = new Capsule(
                new Vector3(fx + dir * 0.04f, Mathf.Max(0.24f, fy + 1.40f + duckOffset), 0f),
                new Vector3(fx + dir * 0.04f, Mathf.Max(0.40f, fy + 1.64f + duckOffset), 0f),
                0.13f
            );
            torso = new Capsule(
                new Vector3(fx, Mathf.Max(0.20f, fy + 0.78f + duckOffset * 0.68f), 0f),
                new Vector3(fx, Mathf.Max(0.38f, fy + 1.34f + duckOffset * 0.86f), 0f),
                0.23f
            );
            legs = new Capsule(
                new Vector3(fx - dir * 0.06f, fy + 0.08f, 0f),
                new Vector3(fx + dir * 0.08f, Mathf.Max(0.28f, fy + 0.74f + duckOffset * 0.42f), 0f),
                0.20f
            );
        }

        public static Capsule BuildAttackCapsule(SF4FighterController atk, MoveId move, float t)
        {
            Vector3 pos = atk.transform.position;
            float fx = pos.x;
            float fy = pos.y;
            float dir = atk.Facing;
            float u = Mathf.Clamp01(t);
            float baseLen = WeaponLengthMeters(atk.Hero, atk.IsBeastForm);
            // Lock airborne capsule profile using MoveStartedAirborne so touching ground mid-active NEVER teleports the hitbox!
            bool airborne = atk.MoveStartedAirborne || fy > 0.12f;

            float originY = 1.06f;
            float originFwd = 0.20f;
            float length = baseLen * 1.12f;
            float startAng = 0.22f;
            float endAng = -0.18f;
            float radius = 0.17f;

            switch (move)
            {
                case MoveId.Jab:
                    originY = 1.10f; originFwd = 0.20f;
                    length = atk.Hero == HeroId.LiuQuanwei ? baseLen * 1.08f : baseLen * 1.14f;
                    startAng = 0.16f; endAng = -0.08f; radius = 0.17f;
                    break;

                case MoveId.Cross:
                    originY = 1.06f; originFwd = 0.20f;
                    length = atk.Hero == HeroId.LiuQuanwei ? baseLen * 1.14f : baseLen * 1.18f;
                    startAng = -0.12f; endAng = 0.18f; radius = 0.18f;
                    break;

                case MoveId.Finisher:
                    originY = 1.08f; originFwd = 0.22f;
                    length = atk.Hero == HeroId.LiuQuanwei ? baseLen * 1.22f : baseLen * 1.26f;
                    startAng = 0.34f; endAng = -0.26f; radius = 0.20f;
                    break;

                case MoveId.Heavy:
                    originY = 1.14f; originFwd = 0.22f;
                    length = baseLen * (atk.Hero == HeroId.SunDeng ? 1.32f : 1.28f);
                    startAng = 0.42f; endAng = -0.32f; radius = 0.21f;
                    break;

                case MoveId.WeaponForward:
                    originY = 1.06f; originFwd = 0.22f;
                    length = baseLen * 1.24f;
                    startAng = 0.12f; endAng = -0.06f; radius = 0.19f;
                    break;

                case MoveId.WeaponUp:
                    originY = 1.08f; originFwd = 0.20f;
                    length = atk.Hero == HeroId.WuYong ? 1.54f : baseLen * 1.08f;
                    startAng = -0.02f; endAng = 0.94f; radius = 0.19f;
                    break;

                case MoveId.WeaponDown:
                    if (airborne)
                    {
                        originY = 0.94f; originFwd = 0.20f;
                        length = baseLen * 1.10f;
                        startAng = 0.10f; endAng = -0.82f; radius = 0.18f;
                    }
                    else
                    {
                        originY = 0.30f; originFwd = 0.22f;
                        length = baseLen * 1.18f;
                        startAng = -0.12f; endAng = 0.05f; radius = 0.14f;
                    }
                    break;

                case MoveId.WeaponBack:
                    originY = 1.08f; originFwd = 0.16f;
                    length = baseLen * 1.15f;
                    startAng = 0.24f; endAng = -0.16f; radius = 0.18f;
                    break;

                case MoveId.Kick:
                    originY = 0.96f; originFwd = 0.16f;
                    length = atk.IsBeastForm ? 1.10f : 1.02f;
                    startAng = -0.06f; endAng = 0.10f; radius = 0.16f;
                    break;

                case MoveId.KickForward:
                    originY = 0.96f; originFwd = 0.18f;
                    length = atk.IsBeastForm ? 1.20f : 1.14f;
                    startAng = 0.04f; endAng = -0.08f; radius = 0.17f;
                    break;

                case MoveId.KickUp:
                    if (airborne)
                    {
                        originY = 0.68f; originFwd = 0.16f;
                        length = atk.IsBeastForm ? 1.12f : 1.04f;
                        startAng = -0.22f; endAng = -0.64f; radius = 0.17f;
                    }
                    else
                    {
                        originY = 1.32f; originFwd = 0.14f;
                        length = atk.IsBeastForm ? 1.08f : 1.00f;
                        startAng = 0.08f; endAng = 0.50f; radius = 0.14f;
                    }
                    break;

                case MoveId.KickDown:
                case MoveId.WakeupKick:
                    originY = 0.24f; originFwd = 0.16f;
                    length = atk.IsBeastForm ? 1.08f : 1.00f;
                    startAng = -0.10f; endAng = 0.04f; radius = 0.14f;
                    break;

                case MoveId.KickBack:
                    originY = 0.92f; originFwd = 0.16f;
                    length = 1.08f;
                    startAng = 0.02f; endAng = -0.06f; radius = 0.16f;
                    break;

                case MoveId.MonkeyAscensionPlunge:
                    originY = 0.92f; originFwd = 0.22f;
                    length = baseLen * (atk.MoveChargeTicks == 1 ? 1.36f : 1.28f);
                    startAng = 0.28f; endAng = -0.68f; radius = 0.24f;
                    break;

                case MoveId.ShogunFierce:
                case MoveId.LegionShadowForward:
                case MoveId.EmperorBeastLunge:
                case MoveId.ShadowArt:
                    originY = 1.08f; originFwd = 0.24f;
                    length = Mathf.Max(2.05f, baseLen * 1.32f);
                    startAng = 0.30f; endAng = -0.22f; radius = 0.25f;
                    break;

                case MoveId.ShogunDespotism:
                case MoveId.EmperorBeastJump:
                    originY = 1.05f; originFwd = 0.20f;
                    length = 2.32f;
                    startAng = 0.45f; endAng = -0.58f; radius = 0.30f;
                    break;

                case MoveId.LegionShadowDown:
                    // 2-phase Earthsplitter: vertical blade plunge + forward seismic ground shockwave (0.65..2.35m)
                    if (u < 0.42f)
                    {
                        originY = 1.24f; originFwd = 0.18f;
                        length = 1.98f;
                        startAng = 0.42f; endAng = -0.68f; radius = 0.30f;
                    }
                    else
                    {
                        originY = 0.36f; originFwd = 0.15f;
                        length = 2.42f;
                        startAng = -0.04f; endAng = 0.18f; radius = 0.34f;
                    }
                    break;

                case MoveId.MonkeyHeavenlyPillar:
                    // Matches original Swift Heavenly Pillar overhead slam reach (originY 1.48, length 2.48)
                    originY = 1.48f; originFwd = 0.20f;
                    length = 2.48f;
                    startAng = 0.32f; endAng = -0.64f; radius = 0.32f;
                    break;

                case MoveId.EmperorTransform:
                    // 2.65m radial void burst tall enough (Y=1.15, r=0.72 -> top 1.87m) to blast perched Sun Deng cleanly!
                    return new Capsule(
                        new Vector3(fx - 2.35f, fy + 1.15f, 0f),
                        new Vector3(fx + 2.35f, fy + 1.15f, 0f),
                        0.72f
                    );

                case MoveId.Phase2Ultimate:
                    // Wu Yong omni-directional shadow flurry covers slightly behind & far forward so close/mid NEVER whiffs!
                    originY = 1.06f;
                    originFwd = atk.Hero == HeroId.WuYong ? -0.35f : 0.08f;
                    length = atk.Hero == HeroId.WuYong ? 3.10f : 2.95f;
                    startAng = 0.34f; endAng = -0.40f; radius = 0.42f;
                    break;
            }

            // Plan C: Sun Deng 如意金箍棒 live stretch -> hitbox reach tracks the visible staff extension 1:1 (beyond the hand grip)
            if (atk.Hero == HeroId.SunDeng && atk.StaffStretch > 1.001f)
            {
                length += baseLen * (atk.StaffStretch - 1f) * 0.62f;
            }

            float ang = Mathf.Lerp(startAng, endAng, u);
            Vector3 a = new Vector3(fx + dir * originFwd, fy + originY, 0f);
            Vector3 b = a + new Vector3(dir * Mathf.Cos(ang) * length, Mathf.Sin(ang) * length, 0f);
            return new Capsule(a, b, radius);
        }

        /// <summary>
        /// Evaluates continuous swept attack-capsule intersection against Head / Torso / Legs hurt capsules,
        /// AND unions with the live 3D weapon blade sweep for physical contact precision.
        /// Uses true 3D capsule geometry for Sun Deng's elevated Pillar Perch (so jumping attacks, WeaponUp,
        /// KickUp, EmperorTransform & Phase2Ultimate naturally reach perched Sun Deng while grounded mids/lows miss below!).
        /// </summary>
        public static bool TestStrikeContact(
            SF4FighterController atk,
            SF4FighterController def,
            MoveId move,
            float prevT,
            float curT,
            bool hitsDowned,
            out HitZone hitZone,
            out Vector3 contactPoint)
        {
            hitZone = HitZone.Mid;
            contactPoint = def.transform.position + Vector3.up * 1.05f;

            if (def.KnockdownTicks > 0 && !hitsDowned) return false;
            if (def.InvulnTicks > 0) return false;

            GetHurtCapsules(def, out Capsule head, out Capsule torso, out Capsule legs);

            MoveFrameData moveData = SF4HeroCatalog.FrameData(atk.Hero, move, atk.IsBeastForm, atk.MoveChargeTicks);
            bool atkAirborne = atk.MoveStartedAirborne || atk.transform.position.y > 0.15f;
            bool preferHigh = moveData.isHigh || atkAirborne;
            float defRootY = def.transform.position.y;

            // 1. Continuous 4-substep swept anatomical weapon/kick arc capsule
            Capsule arcA = BuildAttackCapsule(atk, move, prevT);
            Capsule arcB = BuildAttackCapsule(atk, move, curT);
            if (TestSweptAgainstZones(arcA, arcB, head, torso, legs, preferHigh, defRootY, out hitZone, out contactPoint))
            {
                return true;
            }

            // 1b. Dedicated ground-sweep OTG extension for hitsDowned Shadow Arts / Ultimates against prone opponents
            if (hitsDowned && def.KnockdownTicks > 0 && def.transform.position.y <= 0.04f)
            {
                float dir = atk.Facing;
                float fx = atk.transform.position.x;
                float otgReach = move == MoveId.Phase2Ultimate ? 2.95f : 2.35f;
                var otgCap = new Capsule(
                    new Vector3(fx + dir * 0.10f, 0.24f, 0f),
                    new Vector3(fx + dir * otgReach, 0.24f, 0f),
                    0.34f
                );
                if (TestSweptAgainstZones(otgCap, otgCap, head, torso, legs, false, defRootY, out hitZone, out contactPoint))
                {
                    return true;
                }
            }

            // 2. For weapon attacks, ALSO test live 3D skeletal blade segment sweep (gated on forward facing & low clamp!)
            bool isMeleeWeapon = !SF4HeroCatalog.IsKickMove(move)
                && move != MoveId.ThrowForward && move != MoveId.ThrowBack
                && move != MoveId.Ranged && move != MoveId.EmperorTransform;
            if (isMeleeWeapon)
            {
                atk.SampleBladeSegment(out Vector3 prevBase, out Vector3 prevTip, out Vector3 curBase, out Vector3 curTip);
                // Project onto Z=0 combat plane so anti-clipping Z-separation never causes false whiffs!
                prevBase.z = 0f; prevTip.z = 0f;
                curBase.z = 0f; curTip.z = 0f;
                float segLen = Vector3.Distance(curBase, curTip);
                // Gate skeletal union on defender being in front of attacker (prevents Sun Deng 0.93m rear-staff back-hits!)
                bool omniHit = move == MoveId.Phase2Ultimate && atk.Hero == HeroId.WuYong;
                float signedDefDx = (def.transform.position.x - atk.transform.position.x) * atk.Facing;
                if (segLen > 0.15f && segLen < 3.5f && (omniHit || signedDefDx >= -0.15f))
                {
                    if (!omniHit)
                    {
                        // Clamp blade base forward of attacker's rear plane so long rear staff butt never clips behind!
                        float minRearX = atk.transform.position.x - atk.Facing * 0.10f;
                        if ((curBase.x - minRearX) * atk.Facing < 0f) curBase.x = minRearX;
                        if ((prevBase.x - minRearX) * atk.Facing < 0f) prevBase.x = minRearX;
                    }
                    // Grounded low sweeps stay below Y=0.62m so jumping ALWAYS clears WeaponDown cleanly!
                    if (moveData.isLow && !atkAirborne)
                    {
                        prevBase.y = Mathf.Min(prevBase.y, 0.62f);
                        prevTip.y = Mathf.Min(prevTip.y, 0.62f);
                        curBase.y = Mathf.Min(curBase.y, 0.62f);
                        curTip.y = Mathf.Min(curTip.y, 0.62f);
                    }
                    var skelA = new Capsule(prevBase, prevTip, 0.14f);
                    var skelB = new Capsule(curBase, curTip, 0.14f);
                    if (TestSweptAgainstZones(skelA, skelB, head, torso, legs, preferHigh, defRootY, out hitZone, out contactPoint))
                    {
                        return true;
                    }
                }
            }

            return false;
        }

        private static bool TestSweptAgainstZones(
            Capsule atkPrev,
            Capsule atkCurr,
            Capsule head,
            Capsule torso,
            Capsule legs,
            bool preferHigh,
            float defRootY,
            out HitZone hitZone,
            out Vector3 contactPoint)
        {
            hitZone = HitZone.Mid;
            contactPoint = Vector3.zero;
            const int substeps = 4;
            for (int s = 0; s <= substeps; s++)
            {
                float alpha = s / (float)substeps;
                Vector3 a = Vector3.Lerp(atkPrev.a, atkCurr.a, alpha);
                Vector3 b = Vector3.Lerp(atkPrev.b, atkCurr.b, alpha);
                float r = Mathf.Lerp(atkPrev.radius, atkCurr.radius, alpha);
                var sample = new Capsule(a, b, r);

                if (preferHigh)
                {
                    // High/airborne moves check Head first, then Torso, then Legs.
                    if (CapsulesIntersect(sample, head, out contactPoint))
                    {
                        hitZone = HitZone.High;
                        return true;
                    }
                    if (CapsulesIntersect(sample, torso, out contactPoint))
                    {
                        hitZone = HitZone.Mid;
                        return true;
                    }
                    if (CapsulesIntersect(sample, legs, out contactPoint))
                    {
                        hitZone = HitZone.Low;
                        return true;
                    }
                }
                else
                {
                    // Grounded mid/low strikes check Torso -> Legs -> Head so standard chest slashes
                    // trigger crisp torso hit reactions instead of snapping the defender's head backward!
                    if (CapsulesIntersect(sample, torso, out contactPoint))
                    {
                        hitZone = HitZone.Mid;
                        return true;
                    }
                    if (CapsulesIntersect(sample, legs, out contactPoint))
                    {
                        hitZone = HitZone.Low;
                        return true;
                    }
                    if (CapsulesIntersect(sample, head, out contactPoint))
                    {
                        hitZone = (contactPoint.y >= defRootY + 1.46f) ? HitZone.High : HitZone.Mid;
                        return true;
                    }
                }
            }
            return false;
        }

        public static bool CapsulesIntersect(Capsule c1, Capsule c2, out Vector3 contactPt)
        {
            float distSq = SegmentToSegmentDistSq(c1.a, c1.b, c2.a, c2.b, out Vector3 p1, out Vector3 p2);
            float radSum = c1.radius + c2.radius;
            contactPt = (p1 + p2) * 0.5f;
            return distSq <= radSum * radSum;
        }

        /// <summary>Exact closest points & squared distance between two 3D line segments [p1,q1] and [p2,q2].</summary>
        public static float SegmentToSegmentDistSq(
            Vector3 p1, Vector3 q1,
            Vector3 p2, Vector3 q2,
            out Vector3 c1, out Vector3 c2)
        {
            Vector3 d1 = q1 - p1;
            Vector3 d2 = q2 - p2;
            Vector3 r = p1 - p2;
            float a = Vector3.Dot(d1, d1);
            float e = Vector3.Dot(d2, d2);
            float f = Vector3.Dot(d2, r);

            float s, t;
            if (a <= 1e-6f && e <= 1e-6f)
            {
                c1 = p1; c2 = p2;
                return (c1 - c2).sqrMagnitude;
            }
            if (a <= 1e-6f)
            {
                s = 0f;
                t = Mathf.Clamp01(f / e);
            }
            else
            {
                float c = Vector3.Dot(d1, r);
                if (e <= 1e-6f)
                {
                    t = 0f;
                    s = Mathf.Clamp01(-c / a);
                }
                else
                {
                    float b = Vector3.Dot(d1, d2);
                    float denom = a * e - b * b;
                    s = denom != 0f ? Mathf.Clamp01((b * f - c * e) / denom) : 0f;
                    t = (b * s + f) / e;
                    if (t < 0f)
                    {
                        t = 0f;
                        s = Mathf.Clamp01(-c / a);
                    }
                    else if (t > 1f)
                    {
                        t = 1f;
                        s = Mathf.Clamp01((b - c) / a);
                    }
                }
            }

            c1 = p1 + d1 * s;
            c2 = p2 + d2 * t;
            return (c1 - c2).sqrMagnitude;
        }
    }
}
