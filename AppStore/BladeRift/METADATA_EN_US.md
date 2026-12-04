# BladeRift — App Store Connect Metadata (English en-US)

## Core Listing
- **App Name (<= 30 chars)**: `BladeRift: Steel & Shadow`
- **Subtitle (<= 30 chars)**: `3D Weapon Fighter & Roguelite`
- **Bundle ID**: `com.kriswu.bladerift`
- **Primary Category**: `Games → Action`
- **Secondary Category**: `Games → Role Playing`
- **Age Rating**: `12+` (Infrequent/Mild Realistic Martial Weapon Violence; Zero Gore, Zero Loot Boxes)
- **Monetization**: Free to Play with 100% Cosmetic-Only StoreKit 2 Purchases (Zero Pay-to-Win)

## Promotional Text (<= 170 chars)
> Six frames separate triumph from defeat. Master steel-on-steel Perfect Parries, Bullet-Time Perfect Evades, the 9-floor Rift Tower Roguelite, and 16 Master Dojo Trials.

## Keywords (<= 100 chars)
`fighting,martial arts,sword,parry,roguelite,3d fighter,duel,samurai,controller,120fps,action,dojo`

## Full Description
**Forged steel. Six-frame parries. Pure martial discipline.**

*BladeRift* is a 3D dark-realistic weapon fighting game crafted natively for iPhone and iPad. Powered by a deterministic 60Hz fixed-point combat engine, hardware ACES Filmic color grading, and finely tuned Core Haptics, every clash carries unmistakable steel weight and frame-exact responsiveness.

### Key Features
- **Perfect Parry & Bullet-Time Evade**
  Deflect incoming blades within a crisp 6-frame window to shatter enemy momentum, reclaim posture, and open a 24-frame counter punish—or roll through unblockable crimson heavies to ignite a Perfect Evade slow-motion counter window.
- **Active Posture & Guard Break**
  Infinite turtling is over. Every blocked strike chips away the Platinum Guard Integrity bar directly beneath each health gauge—sustain relentless offense to trigger a dramatic Guard Break stun.
- **Nine-Floor Rift Tower (Roguelite Mode)**
  Ascend 3 acts of escalating foes and boss modifiers. Draft 1 of 3 mechanic-changing Rift Relics after each victory (*Thunder Parry*, *Phoenix Ash*, *Crimson Edge*, *Wind Step*, and more) to forge unstoppable combat builds.
- **Master Combo Dojo (16 Trials)**
  Four progressive mastery trials per warrior—cancels, Perfect Parries, Guard-Breaking heavies, and Shadow Finishers—with real-time objective tracking and Hero Mastery XP.
- **Built for Apple Silicon & Game Controllers**
  Adaptive left-half floating thumbstick with customizable HUD scale & opacity, DualSense/Xbox/Backbone controller support, 120Hz ProMotion with 4-tier thermal governance, Game Center Leaderboards & Achievements, iCloud progress sync, and ReplayKit highlight capture.
- **Fair Play Guarantee**
  Zero Pay-to-Win stats. Play immediately as a guest with no login wall.

## App Review Notes (Guideline Compliance Summary)
1. **Guest Play First (Guideline 5.1.1)**: Players enter combat immediately with zero account registration or login wall. Game Center and iCloud sync are optional system integrations.
2. **Cosmetic-Only Monetization (Guideline 3.1.1)**: All StoreKit 2 products (`pass.season1`, `pack.allheroes`, `skin.celestial_aura`, `skin.obsidian_crown`) are strictly cosmetic or collection conveniences and confer zero competitive combat stat advantages.
3. **Standalone Game Architecture (Guideline 4.2)**: `BladeRift` (`com.kriswu.bladerift`) is an independent game target with dedicated game assets, `PrivacyInfo.xcprivacy`, and full landscape gaming UX.
4. **Original IP Compliance Gate (Guideline 4.1 / 5.2)**: Final public App Store release requires swapping all temporary development character GLBs in `App/Resources/DuelCharacters/` with the signed 100% original sculpted IP character models audited by `ArtPipeline/OriginalIP/verify_sf4_pbr_quality.py` (see `LAUNCH_READINESS_CHECKLIST.md`).
