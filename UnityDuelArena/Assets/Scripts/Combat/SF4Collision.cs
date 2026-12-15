using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Continuous Swept 3D Weapon-Capsule vs Real Bone-Driven Multi-Zone (Head / Torso / Legs) Hurt-Capsule Collision:
    /// - Primary weapon contact uses the live 3D skeletal blade sweep (`SampleBladeSegment`), with tight calibrated
    ///   anatomical fallback (`BuildAttackCapsule`) only for unarmed/kicks/specials or unrigged meshes.
    /// - Hurtboxes track live world `PelvisTransform` / `ChestTransform` / `HeadTransform` positions projected onto the
    ///   combat plane (Z=0), eliminating lunge pelvis/torso hurtbox desync.
    /// - Computes exact normalized blade-contact parameter `hitBladeT` in `[0..1]` (`0` = hilt, `1` = blade tip) so
    ///   Blade-Tip Sweetspot (`>= 0.72`) and cramped Hilt Graze (`<= 0.25`) reflect physical geometry rather than X distance.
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

        /// <summary>Calibrated realistic weapon + forearm reach matching actual GLB blade geometry.</summary>
        public static float WeaponLengthMeters(HeroId hero, bool isBeastForm) => hero switch
        {
            HeroId.XuXiao => 1.44f,
            HeroId.SunDeng => 1.48f,
            HeroId.WuYong => 1.38f,
            HeroId.LiuQuanwei => isBeastForm ? 1.18f : 0.96f,
            _ => 1.36f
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

            // Sample real world Pelvis / Chest / Head bones projected onto Z=0 so lunges and leans track visual geometry!
            float pelvisX = fx;
            float pelvisY = Mathf.Max(0.24f, fy + 0.80f + duckOffset * 0.68f);
            float chestX = fx;
            float chestY = Mathf.Max(0.42f, fy + 1.32f + duckOffset * 0.86f);
            float headX = fx + dir * 0.04f;
            float headY = Mathf.Max(0.52f, fy + 1.56f + duckOffset);

            Transform pelvisTr = def.PelvisTransform;
            Transform chestTr = def.ChestTransform;
            Transform headTr = def.HeadTransform;
            if (pelvisTr != null)
            {
                Vector3 wp = pelvisTr.position;
                if (Mathf.Abs(wp.x - fx) <= 0.72f && wp.y >= fy - 0.15f && wp.y <= fy + 1.45f)
                {
                    pelvisX = wp.x;
                    pelvisY = Mathf.Clamp(wp.y, fy + 0.22f, fy + 1.18f);
                }
            }
            if (chestTr != null)
            {
                Vector3 wc = chestTr.position;
                if (Mathf.Abs(wc.x - fx) <= 0.78f && wc.y >= fy + 0.15f && wc.y <= fy + 1.75f)
                {
                    chestX = wc.x;
                    chestY = Mathf.Clamp(wc.y, pelvisY + 0.14f, fy + 1.52f);
                }
            }
            if (headTr != null)
            {
                Vector3 wh = headTr.position;
                if (Mathf.Abs(wh.x - fx) <= 0.82f && wh.y >= fy + 0.28f && wh.y <= fy + 2.05f)
                {
                    headX = wh.x;
                    headY = Mathf.Clamp(wh.y, chestY + 0.12f, fy + 1.82f);
                }
            }
            // Enforce crouch ducking clearance even if an animation clip lags 1 frame behind crouch state
            if (manualCrouch)
            {
                headY = Mathf.Min(headY, fy + 1.06f);
                chestY = Mathf.Min(chestY, fy + 0.86f);
            }

            head = new Capsule(
                new Vector3(headX, Mathf.Max(0.26f, headY - 0.10f), 0f),
                new Vector3(headX, Mathf.Max(0.42f, headY + 0.12f), 0f),
                0.13f
            );
            torso = new Capsule(
                new Vector3(pelvisX, Mathf.Max(0.20f, pelvisY), 0f),
                new Vector3(chestX, Mathf.Max(0.38f, chestY), 0f),
                0.22f
            );
            legs = new Capsule(
                new Vector3(fx - dir * 0.06f, fy + 0.08f, 0f),
                new Vector3(pelvisX, Mathf.Max(0.26f, pelvisY), 0f),
                0.19f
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
            bool airborne = atk.MoveStartedAirborne || fy > 0.12f;

            float originY = 1.06f;
            float originFwd = 0.22f;
            float length = baseLen;
            float startAng = 0.22f;
            float endAng = -0.18f;
            float radius = 0.15f;

            switch (move)
            {
                case MoveId.Jab:
                    originY = 1.10f; originFwd = 0.22f;
                    length = baseLen * 1.02f;
                    startAng = 0.16f; endAng = -0.08f; radius = 0.15f;
                    break;

                case MoveId.Cross:
                    originY = 1.06f; originFwd = 0.22f;
                    length = baseLen * 1.06f;
                    startAng = -0.12f; endAng = 0.18f; radius = 0.16f;
                    break;

                case MoveId.Finisher:
                    originY = 1.08f; originFwd = 0.24f;
                    length = baseLen * 1.12f;
                    startAng = 0.34f; endAng = -0.26f; radius = 0.17f;
                    break;

                case MoveId.Heavy:
                    originY = 1.14f; originFwd = 0.24f;
                    length = baseLen * 1.16f;
                    startAng = 0.42f; endAng = -0.32f; radius = 0.18f;
                    break;

                case MoveId.WeaponForward:
                    originY = 1.06f; originFwd = 0.24f;
                    length = baseLen * 1.14f;
                    startAng = 0.12f; endAng = -0.06f; radius = 0.16f;
                    break;

                case MoveId.WeaponUp:
                    originY = 1.08f; originFwd = 0.20f;
                    length = atk.Hero == HeroId.WuYong ? 1.44f : baseLen * 1.06f;
                    startAng = -0.02f; endAng = 0.94f; radius = 0.17f;
                    break;

                case MoveId.WeaponDown:
                    if (airborne)
                    {
                        originY = 0.94f; originFwd = 0.20f;
                        length = baseLen * 1.05f;
                        startAng = 0.10f; endAng = -0.82f; radius = 0.16f;
                    }
                    else
                    {
                        originY = 0.30f; originFwd = 0.22f;
                        length = baseLen * 1.08f;
                        startAng = -0.12f; endAng = 0.05f; radius = 0.13f;
                    }
                    break;

                case MoveId.WeaponBack:
                    originY = 1.08f; originFwd = 0.16f;
                    length = baseLen * 1.06f;
                    startAng = 0.24f; endAng = -0.16f; radius = 0.16f;
                    break;

                case MoveId.Kick:
                    originY = 0.96f; originFwd = 0.16f;
                    length = atk.IsBeastForm ? 1.06f : 0.96f;
                    startAng = -0.06f; endAng = 0.10f; radius = 0.15f;
                    break;

                case MoveId.KickForward:
                    originY = 0.96f; originFwd = 0.18f;
                    length = atk.IsBeastForm ? 1.16f : 1.08f;
                    startAng = 0.04f; endAng = -0.08f; radius = 0.16f;
                    break;

                case MoveId.KickUp:
                    if (airborne)
                    {
                        originY = 0.68f; originFwd = 0.16f;
                        length = atk.IsBeastForm ? 1.08f : 1.00f;
                        startAng = -0.22f; endAng = -0.64f; radius = 0.16f;
                    }
                    else
                    {
                        originY = 1.32f; originFwd = 0.14f;
                        length = atk.IsBeastForm ? 1.06f : 0.98f;
                        startAng = 0.08f; endAng = 0.50f; radius = 0.14f;
                    }
                    break;

                case MoveId.KickDown:
                case MoveId.WakeupKick:
                    originY = 0.24f; originFwd = 0.16f;
                    length = atk.IsBeastForm ? 1.04f : 0.96f;
                    startAng = -0.10f; endAng = 0.04f; radius = 0.13f;
                    break;

                case MoveId.KickBack:
                    originY = 0.92f; originFwd = 0.16f;
                    length = 1.02f;
                    startAng = 0.02f; endAng = -0.06f; radius = 0.15f;
                    break;

                case MoveId.MonkeyAscensionPlunge:
                    originY = 0.92f; originFwd = 0.22f;
                    length = baseLen * (atk.MoveChargeTicks == 1 ? 1.28f : 1.22f);
                    startAng = 0.28f; endAng = -0.68f; radius = 0.22f;
                    break;

                case MoveId.ShogunFierce:
                case MoveId.LegionShadowForward:
                case MoveId.EmperorBeastLunge:
                case MoveId.ShadowArt:
                    originY = 1.08f; originFwd = 0.24f;
                    length = Mathf.Max(1.78f, baseLen * 1.22f);
                    startAng = 0.30f; endAng = -0.22f; radius = 0.22f;
                    break;

                case MoveId.ShogunDespotism:
                case MoveId.EmperorBeastJump:
                    originY = 1.05f; originFwd = 0.20f;
                    length = 2.02f;
                    startAng = 0.45f; endAng = -0.58f; radius = 0.26f;
                    break;

                case MoveId.LegionShadowDown:
                    if (u < 0.42f)
                    {
                        originY = 1.24f; originFwd = 0.18f;
                        length = 1.82f;
                        startAng = 0.42f; endAng = -0.68f; radius = 0.26f;
                    }
                    else
                    {
                        originY = 0.36f; originFwd = 0.15f;
                        length = 2.18f;
                        startAng = -0.04f; endAng = 0.18f; radius = 0.30f;
                    }
                    break;

                case MoveId.MonkeyHeavenlyPillar:
                    originY = 1.48f; originFwd = 0.20f;
                    length = 2.26f;
                    startAng = 0.32f; endAng = -0.64f; radius = 0.28f;
                    break;

                case MoveId.EmperorTransform:
                    return new Capsule(
                        new Vector3(fx - 2.15f, fy + 1.15f, 0f),
                        new Vector3(fx + 2.15f, fy + 1.15f, 0f),
                        0.68f
                    );

                case MoveId.Phase2Ultimate:
                    originY = 1.06f;
                    originFwd = atk.Hero == HeroId.WuYong ? -0.28f : 0.08f;
                    length = atk.Hero == HeroId.WuYong ? 2.65f : 2.55f;
                    startAng = 0.34f; endAng = -0.40f; radius = 0.36f;
                    break;
            }

            if (atk.Hero == HeroId.SunDeng && atk.StaffStretch > 1.001f)
            {
                length += baseLen * (atk.StaffStretch - 1f) * 0.62f;
            }

            float ang = Mathf.Lerp(startAng, endAng, u);
            Vector3 a = new Vector3(fx + dir * originFwd, fy + originY, 0f);
            Vector3 b = a + new Vector3(dir * Mathf.Cos(ang) * length, Mathf.Sin(ang) * length, 0f);
            return new Capsule(a, b, radius);
        }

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
            return TestStrikeContact(atk, def, move, prevT, curT, hitsDowned, out hitZone, out contactPoint, out _);
        }

        /// <summary>
        /// Evaluates skeletal weapon contact FIRST (for true WYSIWYG sword/staff/claw collision and blade-tip sweetspot `hitBladeT`),
        /// falling back to tight calibrated anatomical arcs for kicks, energy waves, or unrigged assets.
        /// </summary>
        public static bool TestStrikeContact(
            SF4FighterController atk,
            SF4FighterController def,
            MoveId move,
            float prevT,
            float curT,
            bool hitsDowned,
            out HitZone hitZone,
            out Vector3 contactPoint,
            out float hitBladeT)
        {
            hitZone = HitZone.Mid;
            contactPoint = def.transform.position + Vector3.up * 1.05f;
            hitBladeT = 0.5f;

            if (def.KnockdownTicks > 0 && !hitsDowned) return false;
            if (def.InvulnTicks > 0) return false;

            GetHurtCapsules(def, out Capsule head, out Capsule torso, out Capsule legs);

            MoveFrameData moveData = SF4HeroCatalog.FrameData(atk.Hero, move, atk.IsBeastForm, atk.MoveChargeTicks);
            bool atkAirborne = atk.MoveStartedAirborne || atk.transform.position.y > 0.15f;
            bool preferHigh = moveData.isHigh || atkAirborne;
            float defRootY = def.transform.position.y;

            bool isMeleeWeapon = !SF4HeroCatalog.IsKickMove(move)
                && move != MoveId.ThrowForward && move != MoveId.ThrowBack
                && move != MoveId.Ranged && move != MoveId.EmperorTransform;
            bool isNormalWeapon = isMeleeWeapon && !moveData.isShadowSkill && !moveData.isPhase2Ultimate;

            // 1. PRIMARY: Live 3D skeletal blade segment sweep (true WYSIWYG collision & real blade-tip `hitBladeT`!)
            bool hasValidSkeletonBlade = false;
            if (isMeleeWeapon)
            {
                atk.SampleBladeSegment(out Vector3 prevBase, out Vector3 prevTip, out Vector3 curBase, out Vector3 curTip);
                prevBase.z = 0f; prevTip.z = 0f;
                curBase.z = 0f; curTip.z = 0f;
                float segLen = Vector3.Distance(curBase, curTip);
                bool omniHit = move == MoveId.Phase2Ultimate && atk.Hero == HeroId.WuYong;
                float signedDefDx = (def.transform.position.x - atk.transform.position.x) * atk.Facing;
                if (segLen > 0.18f && segLen < 3.4f)
                {
                    hasValidSkeletonBlade = true;
                    if (omniHit || signedDefDx >= -0.15f)
                    {
                        if (!omniHit)
                        {
                            float minRearX = atk.transform.position.x - atk.Facing * 0.10f;
                            if ((curBase.x - minRearX) * atk.Facing < 0f) curBase.x = minRearX;
                            if ((prevBase.x - minRearX) * atk.Facing < 0f) prevBase.x = minRearX;
                        }
                        if (moveData.isLow && !atkAirborne)
                        {
                            prevBase.y = Mathf.Min(prevBase.y, 0.62f);
                            prevTip.y = Mathf.Min(prevTip.y, 0.62f);
                            curBase.y = Mathf.Min(curBase.y, 0.62f);
                            curTip.y = Mathf.Min(curTip.y, 0.62f);
                        }
                        float bladeRadius = moveData.isShadowSkill ? 0.18f : 0.135f;
                        var skelA = new Capsule(prevBase, prevTip, bladeRadius);
                        var skelB = new Capsule(curBase, curTip, bladeRadius);
                        if (TestSweptAgainstZones(skelA, skelB, head, torso, legs, preferHigh, defRootY, out hitZone, out contactPoint, out hitBladeT))
                        {
                            return true;
                        }
                    }
                }
            }

            // 2. Anatomical swept capsule: primary for kicks/unarmed/shadow-energy waves, and tight reach-capped
            //    assist for standard weapons when a skeletal bone is briefly out of plane (never inflated ghost range!).
            if (!isNormalWeapon || !hasValidSkeletonBlade || move == MoveId.WeaponDown || move == MoveId.WeaponUp)
            {
                Capsule arcA = BuildAttackCapsule(atk, move, prevT);
                Capsule arcB = BuildAttackCapsule(atk, move, curT);
                if (TestSweptAgainstZones(arcA, arcB, head, torso, legs, preferHigh, defRootY, out hitZone, out contactPoint, out hitBladeT))
                {
                    return true;
                }
            }

            // 3. Dedicated ground-sweep OTG extension for hitsDowned Shadow Arts / Ultimates against prone opponents
            if (hitsDowned && def.KnockdownTicks > 0 && def.transform.position.y <= 0.04f)
            {
                float dir = atk.Facing;
                float fx = atk.transform.position.x;
                float otgReach = move == MoveId.Phase2Ultimate ? 2.55f : 2.10f;
                var otgCap = new Capsule(
                    new Vector3(fx + dir * 0.10f, 0.24f, 0f),
                    new Vector3(fx + dir * otgReach, 0.24f, 0f),
                    0.32f
                );
                if (TestSweptAgainstZones(otgCap, otgCap, head, torso, legs, false, defRootY, out hitZone, out contactPoint, out hitBladeT))
                {
                    return true;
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
            out Vector3 contactPoint,
            out float hitBladeT)
        {
            hitZone = HitZone.Mid;
            contactPoint = Vector3.zero;
            hitBladeT = 0.5f;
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
                    if (CapsulesIntersect(sample, head, out contactPoint, out hitBladeT))
                    {
                        hitZone = HitZone.High;
                        return true;
                    }
                    if (CapsulesIntersect(sample, torso, out contactPoint, out hitBladeT))
                    {
                        hitZone = HitZone.Mid;
                        return true;
                    }
                    if (CapsulesIntersect(sample, legs, out contactPoint, out hitBladeT))
                    {
                        hitZone = HitZone.Low;
                        return true;
                    }
                }
                else
                {
                    if (CapsulesIntersect(sample, torso, out contactPoint, out hitBladeT))
                    {
                        hitZone = HitZone.Mid;
                        return true;
                    }
                    if (CapsulesIntersect(sample, legs, out contactPoint, out hitBladeT))
                    {
                        hitZone = HitZone.Low;
                        return true;
                    }
                    if (CapsulesIntersect(sample, head, out contactPoint, out hitBladeT))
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
            return CapsulesIntersect(c1, c2, out contactPt, out _);
        }

        public static bool CapsulesIntersect(Capsule c1, Capsule c2, out Vector3 contactPt, out float seg1Param)
        {
            float distSq = SegmentToSegmentDistSq(c1.a, c1.b, c2.a, c2.b, out Vector3 p1, out Vector3 p2, out seg1Param);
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
            return SegmentToSegmentDistSq(p1, q1, p2, q2, out c1, out c2, out _);
        }

        public static float SegmentToSegmentDistSq(
            Vector3 p1, Vector3 q1,
            Vector3 p2, Vector3 q2,
            out Vector3 c1, out Vector3 c2,
            out float sOut)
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
                sOut = 0.5f;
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

            sOut = s;
            c1 = p1 + d1 * s;
            c2 = p2 + d2 * t;
            return (c1 - c2).sqrMagnitude;
        }
    }
}
