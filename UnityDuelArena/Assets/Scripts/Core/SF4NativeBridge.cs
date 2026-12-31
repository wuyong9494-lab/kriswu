using System;
using System.Runtime.InteropServices;
using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Native iOS Unity-as-a-Library (UAAL) bidirectional message bridge.
    /// SwiftUI host sends launch config, virtual stick/button events, and lifecycle commands via
    /// UnitySendMessage("SF4NativeBridge", ...); Unity posts HUD snapshots, Foley audio cues,
    /// haptics, and match outcomes back via C extern.
    /// </summary>
    public sealed class SF4NativeBridge : MonoBehaviour
    {
        public static SF4NativeBridge Instance { get; private set; }

        public event Action<MatchLaunchConfig> OnLaunchRequested;
        public event Action OnUnloadRequested;
        public event Action<FighterInputState> OnHostInputUpdated;
        public event Action<FighterInputState> OnGuestInputUpdated;
        public event Action<string> OnControlModeChanged;
        public event Action<string> OnAuthoritativeSyncAnchor;
        public event Action OnPauseToggled;
        public event Action<bool> OnPauseStateSet;
        public event Action OnRematchRequested;
        public event Action<int, bool, bool, int, bool, bool> OnPracticeOptionsUpdated;
        public event Action<int> OnThermalTargetFpsChanged;
        public event Action<int> OnGraphicsTierChanged;
        public event Action<bool> OnP1AutoPilotChanged;
        public event Action<int, bool> OnHeadgearChanged;

        [Serializable]
        private struct PracticeOptionsPacket
        {
            public int dummyMode;
            public bool fillShadow;
            public bool autoShadow;
            public int comboTrialId;
            public bool resetPositions;
            public bool toggleBeastForm;
        }

        [Serializable]
        private struct InputPacket
        {
            public int moveX;
            public int vertical;
            public bool weapon;
            public bool weaponHeld;
            public bool heavy;
            public bool kick;
            public bool ranged;
            public bool shadow;
            public bool guard;
            public bool quickThrow;
            public bool ultimate;
            public bool assist;
            public bool impact;
            public bool modernSpecial;
        }

        [Serializable]
        public struct HudSnapshotPacket
        {
            public int p1Hp;
            public int p1MaxHp;
            public int p1Energy;
            public int p1Guard;
            public bool p1UltReady;
            public int p1RangedCd;
            public int p1RangedCdSecTenths;
            public bool p1ShadowActive;
            public bool p1BeastForm;
            public int p1IaidoPct;
            public int p1PerchPct;
            public bool p1WakeupReady;
            public bool p1ReviveReady;
            public int p2Hp;
            public int p2MaxHp;
            public int p2Energy;
            public int p2Guard;
            public bool p2UltReady;
            public bool p2ShadowActive;
            public bool p2BeastForm;
            public bool p2ReviveReady;
            public int p1Wins;
            public int p2Wins;
            public int roundNumber;
            public int roundTimeSeconds;
            public bool isIntroActive;
            public int comboHits;
            public int comboDamage;
            public int p2ComboHits;
            public int p2ComboDamage;
            public int maxCombo;
            public int counterHits;
            public int parryCount;
            public string banner;
            public bool matchOver;
            public int winnerIndex;
            public int hitSeq;
            public int hitDmg;
            public int hitTarget;
            public int hitKind;
            public float hitScreenX;
            public float hitScreenY;
            public int healSeq;
            public int healAmt;
            public int healTarget;
            public int p1ThrowMode; // 0 = none, 1 = forward throw, 2 = back throw, 3 = throw tech
            // Plan C additions (Swift decodes with decodeIfPresent -> fully backward compatible)
            public int p1FrameAdv;    // last P1 on-hit/on-block frame advantage (+ = P1 recovers first)
            public int frameAdvSeq;   // increments every time a new frame-advantage sample is recorded
            public int p1HeroStacks;  // hero loop meter (Oni Mark / War Spirit / Monkey combo / Soul Rend)
            public int p2HeroStacks;
            public int p1IaidoTier;   // Wu Yong 3-tier Iaido charge stage (0..3)
            public int comboTrialStep; // practice combo-trial progress (-1 = inactive, 0..3)
            public int p1TotalHits;    // cumulative landed hits by P1 (Practice Dojo & Tutorial HUD)
            public int p1TotalDamage;  // cumulative damage dealt by P1 (Practice Dojo & Tutorial HUD)
            public bool p1Burnout;
            public bool p2Burnout;
            public int p1VenomGreyHp;
            public int p2VenomGreyHp;
            public bool p1Modern;
            public bool p2Modern;
            public int p2ControlMode;
            public float p1PosX;
            public float p2PosX;
            public int clashBindTicks;
            public int clashWinsP1, clashWinsP2;
            public bool clashLocked;
            public bool courtRules;
            public int deflectP1, blockP1, breakP1, replyP1;
            public int precisionP1, replyHitsP1;
            public int catchP1, catchCooldownP1;
            public int p1StyleGrade;
            public int p1StylePoints;
            public int p1GhostPacked;
            public int p1WarriorOptId;
            public int p2WarriorOptId;
            // GOTY 753 additions (Swift uses decodeIfPresent -> 100% backward compatible)
            public string p1FrameRibbon;       // 40-char FrameCellKind ribbon (Practice/Dojo only)
            public string p2FrameRibbon;
            public int masterTrialStage;       // 0 = off, 1..12
            public int masterTrialProgress;
            public int masterTrialTarget;
            public int masterTrialClearedMask; // 12-bit cleared bitmask
            public int weatherAct;             // 1=TwilightMist, 2=MonsoonRain, 3=CrimsonRift
            public int riftExecutions;
            public int whiffPunishes;
            public int sweetspotHits;
            public int tutorialBeat;           // 0..3 for 4-beat interactive bamboo-rain prologue
            // GOTY Sprints 1-4 additions (Swift uses decodeIfPresent -> 100% backward compatible)
            public bool cinematicLetterbox;    // 2.35:1 black bars during Deathblow / Ultimate / Standoff
            public bool p1PostureBroken;       // P1 in 1.1s Stagger Breakdown (shadow burst escape prompt)
            public bool p2PostureBroken;       // P2 in 1.1s Stagger Breakdown (heavy deathblow prompt)
            public bool standoffActive;        // Opening Standoff Duel ("对峙一闪") active
            public int standoffPhase;          // 0=off, 1=holdReady/feinting, 2=trueLungeFlash, 3=win, 4=fail
            public bool p1AutoPilotActive;     // ABD Pillar D: AI Sword-Soul Auto-Invasion active (tap to live takeover!)
            public int p1SynergyMask;          // ABD Pillar A: active 4-bit build school resonance mask (Thunder/Flame/Blood/Shadow)
            // Sekiro core additions (Swift uses decodeIfPresent -> 100% backward compatible)
            public int p2PerilousKind;         // 0=None, 1=Thrust(危·突刺), 2=Sweep(危·下扫), 3=Grab(危·危投)
            public int p2PerilousSeq;          // increments on each new perilous attack telegraph
            public int deflectStreakP1;        // consecutive clean deflects for rhythm feedback
            public bool p1CombatArtReady;      // true when Mortal Draw (不死斩) energy >= 50
            public float deathblowScreenX;     // normalized 0..1 screen coords for red-dot Deathblow reticle
            public float deathblowScreenY;
        }

        // ── Plan C staggered SFX / Taptic scheduler (preallocated ring, ZERO per-frame GC) ──
        private struct ScheduledFx
        {
            public bool active;
            public bool isHaptic;
            public string cue;
            public float volume;
            public float pan;
            public float pitch;
            public int hapticStyle;
            public float fireAt;
        }
        private const int ScheduleCapacity = 24;
        private readonly ScheduledFx[] scheduled = new ScheduledFx[ScheduleCapacity];
        private int scheduleCursor;
        private float scheduleClock;
        public int PendingScheduledCount { get; private set; }
        public int TotalScheduledFired { get; private set; }

        /// <summary>Queue a cue to fire `delaySec` later on the unscaled clock (0ms transient -> 35ms thump -> 75ms tail).</summary>
        public void ScheduleSound(string cueRaw, float volume, float pan, float pitchScale, float delaySec)
        {
            if (delaySec <= 0.0005f) { EmitSound(cueRaw, volume, pan, pitchScale); return; }
            EnqueueScheduled(false, cueRaw, volume, pan, pitchScale, 0, delaySec);
        }

        public void ScheduleHaptic(int style, float intensity, float delaySec)
        {
            if (delaySec <= 0.0005f) { EmitHaptic(style, intensity); return; }
            EnqueueScheduled(true, null, intensity, 0f, 1f, style, delaySec);
        }

        private void EnqueueScheduled(bool haptic, string cue, float vol, float pan, float pitch, int style, float delay)
        {
            // Overwrite the oldest slot when saturated (never allocates)
            int slot = scheduleCursor;
            for (int i = 0; i < ScheduleCapacity; i++)
            {
                int k = (scheduleCursor + i) % ScheduleCapacity;
                if (!scheduled[k].active) { slot = k; break; }
            }
            if (!scheduled[slot].active) PendingScheduledCount++;
            scheduled[slot] = new ScheduledFx
            {
                active = true, isHaptic = haptic, cue = cue, volume = vol, pan = pan, pitch = pitch,
                hapticStyle = style, fireAt = scheduleClock + Mathf.Clamp(delay, 0f, 1.5f)
            };
            scheduleCursor = (slot + 1) % ScheduleCapacity;
        }

        /// <summary>Advance the scheduler clock (called from Update; tests may call directly).</summary>
        public void TickScheduler(float unscaledDt)
        {
            scheduleClock += Mathf.Max(0f, unscaledDt);
            if (PendingScheduledCount <= 0) return;
            for (int i = 0; i < ScheduleCapacity; i++)
            {
                if (!scheduled[i].active || scheduled[i].fireAt > scheduleClock) continue;
                scheduled[i].active = false;
                PendingScheduledCount = Mathf.Max(0, PendingScheduledCount - 1);
                TotalScheduledFired++;
                if (scheduled[i].isHaptic) EmitHaptic(scheduled[i].hapticStyle, scheduled[i].volume);
                else EmitSound(scheduled[i].cue, scheduled[i].volume, scheduled[i].pan, scheduled[i].pitch);
                scheduled[i].cue = null;
            }
        }

        public void ClearScheduled()
        {
            for (int i = 0; i < ScheduleCapacity; i++) { scheduled[i].active = false; scheduled[i].cue = null; }
            PendingScheduledCount = 0;
        }

        private void Update()
        {
            TickScheduler(Time.unscaledDeltaTime);
        }

#if UNITY_IOS && !UNITY_EDITOR
        [DllImport("__Internal")]
        private static extern void BladeRiftUnity_OnBridgeReady();

        [DllImport("__Internal")]
        private static extern void BladeRiftUnity_OnLaunchAck();

        [DllImport("__Internal")]
        private static extern void BladeRiftUnity_OnHudSnapshot(string json);

        [DllImport("__Internal")]
        private static extern void BladeRiftUnity_OnHapticEvent(int style, float intensity);

        [DllImport("__Internal")]
        private static extern void BladeRiftUnity_OnSoundEvent(string cueRaw, float volume, float pan, float pitchScale);

        [DllImport("__Internal")]
        private static extern void BladeRiftUnity_OnMatchFinished(int winnerIndex);
#endif

        private void Awake()
        {
            if (Instance != null && Instance != this)
            {
                Destroy(gameObject);
                return;
            }
            Instance = this;
            gameObject.name = "SF4NativeBridge";
            DontDestroyOnLoad(gameObject);
        }

        /// <summary>Called by SwiftUI host via UnitySendMessage("SF4NativeBridge", "LaunchMatchJson", json).</summary>
        public void LaunchMatchJson(string json)
        {
            try
            {
                var cfg = JsonUtility.FromJson<MatchLaunchConfig>(json);
                OnLaunchRequested?.Invoke(cfg);
            }
            catch (Exception ex)
            {
                Debug.LogError($"[SF4NativeBridge] Invalid LaunchMatchJson: {ex.Message}");
            }
        }

        /// <summary>Called by SwiftUI host when exiting Duel back to main app to release 100% of stage/hero GLBs & GPU buffers!</summary>
        public void UnloadMatch(string _)
        {
            OnUnloadRequested?.Invoke();
        }

        /// <summary>
        /// Called by SwiftUI host touch/gamepad controller at 60Hz (only on state delta).
        /// Supports zero-GC compact format `"moveX,vertical,bitmask"` AND legacy JSON fallback.
        /// Bitmask: 0=weapon, 1=weaponHeld, 2=heavy, 3=kick, 4=ranged, 5=shadow, 6=guard, 7=quickThrow, 8=ultimate, 9=assist, 10=impact, 11=modernSpecial, 12=bind deflect tap.
        /// </summary>
        public void PushInputJson(string payload)
        {
            if (string.IsNullOrEmpty(payload)) return;
            if (payload[0] != '{' && TryParseCompactInput(payload, out FighterInputState compactState))
            {
                OnHostInputUpdated?.Invoke(compactState);
                return;
            }
            try
            {
                var p = JsonUtility.FromJson<InputPacket>(payload);
                OnHostInputUpdated?.Invoke(new FighterInputState
                {
                    moveX = Mathf.Clamp(p.moveX, -1, 1),
                    vertical = Mathf.Clamp(p.vertical, -1, 1),
                    weaponPressed = p.weapon,
                    weaponHeld = p.weaponHeld,
                    weaponHeldHeavy = p.heavy,
                    kickPressed = p.kick,
                    rangedPressed = p.ranged,
                    shadowPressed = p.shadow,
                    guardHeld = p.guard,
                    quickThrowPressed = p.quickThrow,
                    ultimatePressed = p.ultimate,
                    assistHeld = p.assist,
                    impactPressed = p.impact,
                    modernSpecialPressed = p.modernSpecial
                });
            }
            catch (Exception ex)
            {
                Debug.LogWarning($"[SF4NativeBridge] Bad input packet: {ex.Message}");
            }
        }

        public void PushP2InputJson(string payload)
        {
            if (string.IsNullOrEmpty(payload)) return;
            if (payload[0] != '{' && TryParseCompactInput(payload, out FighterInputState compactState))
            {
                OnGuestInputUpdated?.Invoke(compactState);
                return;
            }
            try
            {
                var p = JsonUtility.FromJson<InputPacket>(payload);
                OnGuestInputUpdated?.Invoke(new FighterInputState
                {
                    moveX = Mathf.Clamp(p.moveX, -1, 1),
                    vertical = Mathf.Clamp(p.vertical, -1, 1),
                    weaponPressed = p.weapon,
                    weaponHeld = p.weaponHeld,
                    weaponHeldHeavy = p.heavy,
                    kickPressed = p.kick,
                    rangedPressed = p.ranged,
                    shadowPressed = p.shadow,
                    guardHeld = p.guard,
                    quickThrowPressed = p.quickThrow,
                    ultimatePressed = p.ultimate,
                    assistHeld = p.assist,
                    impactPressed = p.impact,
                    modernSpecialPressed = p.modernSpecial
                });
            }
            catch (Exception) { }
        }

        public void SetControlModeJson(string payload)
        {
            if (!string.IsNullOrEmpty(payload)) OnControlModeChanged?.Invoke(payload);
        }

        public void PushRemoteSyncAnchor(string payload)
        {
            if (!string.IsNullOrEmpty(payload)) OnAuthoritativeSyncAnchor?.Invoke(payload);
        }

        private static bool TryParseCompactInput(string s, out FighterInputState state)
        {
            state = default;
            int c1 = s.IndexOf(',');
            if (c1 <= 0) return false;
            int c2 = s.IndexOf(',', c1 + 1);
            if (c2 <= c1 + 1 || c2 + 1 >= s.Length) return false;
            if (!TryParseIntSlice(s, 0, c1, out int mx)
                || !TryParseIntSlice(s, c1 + 1, c2, out int vy)
                || !TryParseIntSlice(s, c2 + 1, s.Length, out int bits))
            {
                return false;
            }
            state = new FighterInputState
            {
                moveX = Mathf.Clamp(mx, -1, 1),
                vertical = Mathf.Clamp(vy, -1, 1),
                weaponPressed = (bits & (1 << 0)) != 0,
                weaponHeld = (bits & (1 << 1)) != 0,
                weaponHeldHeavy = (bits & (1 << 2)) != 0,
                kickPressed = (bits & (1 << 3)) != 0,
                rangedPressed = (bits & (1 << 4)) != 0,
                shadowPressed = (bits & (1 << 5)) != 0,
                guardHeld = (bits & (1 << 6)) != 0,
                quickThrowPressed = (bits & (1 << 7)) != 0,
                ultimatePressed = (bits & (1 << 8)) != 0,
                assistHeld = (bits & (1 << 9)) != 0,
                impactPressed = (bits & (1 << 10)) != 0,
                modernSpecialPressed = (bits & (1 << 11)) != 0,
                clashDeflectPressed = (bits & (1 << 12)) != 0
            };
            return true;
        }

        private static bool TryParseIntSlice(string s, int start, int end, out int value)
        {
            value = 0;
            if (start >= end) return false;
            int idx = start;
            bool neg = false;
            if (s[idx] == '-')
            {
                neg = true;
                idx++;
                if (idx >= end) return false;
            }
            int acc = 0;
            for (; idx < end; idx++)
            {
                char ch = s[idx];
                if (ch < '0' || ch > '9') return false;
                acc = acc * 10 + (ch - '0');
            }
            value = neg ? -acc : acc;
            return true;
        }

        public void TogglePause(string _) => OnPauseToggled?.Invoke();

        /// <summary>Explicit idempotent pause control ("1"/"true" or "0"/"false") preventing blind toggle inversion!</summary>
        public void SetPaused(string state)
        {
            bool shouldPause = string.Equals(state, "1", StringComparison.Ordinal)
                || string.Equals(state, "true", StringComparison.OrdinalIgnoreCase);
            OnPauseStateSet?.Invoke(shouldPause);
        }

        public void RequestRematch(string _) => OnRematchRequested?.Invoke();

        /// <summary>Live Practice Dojo option updates (dummy mode, fill shadow, auto-shadow, combo trial) without reloading the arena.</summary>
        public void SetPracticeOptionsJson(string json)
        {
            if (string.IsNullOrEmpty(json)) return;
            try
            {
                var p = JsonUtility.FromJson<PracticeOptionsPacket>(json);
                OnPracticeOptionsUpdated?.Invoke(p.dummyMode, p.fillShadow, p.autoShadow, p.comboTrialId, p.resetPositions, p.toggleBeastForm);
            }
            catch (Exception ex)
            {
                Debug.LogWarning($"[SF4NativeBridge] Bad PracticeOptionsJson: {ex.Message}");
            }
        }

        public bool IsMatchActive { get; set; }
        private bool pendingMemorySweep;

        public void SetThermalTargetFps(string fpsStr)
        {
            if (int.TryParse(fpsStr, out int fps))
            {
                int normalized = fps >= 110 ? 120 : (fps >= 80 ? 90 : 60);
                OnThermalTargetFpsChanged?.Invoke(normalized);
            }
        }

        public void SetGraphicsTier(string tierStr)
        {
            if (int.TryParse(tierStr, out int tier))
            {
                OnGraphicsTierChanged?.Invoke(Mathf.Clamp(tier, 0, 3));
            }
        }

        public void SetP1AutoPilot(string enabledStr)
        {
            bool enable = string.Equals(enabledStr, "1", StringComparison.Ordinal)
                || string.Equals(enabledStr, "true", StringComparison.OrdinalIgnoreCase);
            OnP1AutoPilotChanged?.Invoke(enable);
        }

        /// <summary>Live manual toggle for wearing/removing headgear mid-match ("0,1" = P1 wear, "0,0" = P1 remove).</summary>
        public void SetHeadgearJson(string payload)
        {
            if (string.IsNullOrEmpty(payload)) return;
            int comma = payload.IndexOf(',');
            if (comma <= 0 || comma + 1 >= payload.Length) return;
            if (!int.TryParse(payload.Substring(0, comma), out int side)) return;
            string wornStr = payload.Substring(comma + 1).Trim();
            bool worn = string.Equals(wornStr, "1", StringComparison.Ordinal)
                || string.Equals(wornStr, "true", StringComparison.OrdinalIgnoreCase);
            OnHeadgearChanged?.Invoke(Mathf.Clamp(side, 0, 1), worn);
        }

        public void HandleMemoryWarning(string _)
        {
            // Never trigger Resources.UnloadUnusedAssets() mid-combat (10-50ms main-thread hitch on iOS).
            if (IsMatchActive)
            {
                pendingMemorySweep = true;
                return;
            }
            pendingMemorySweep = false;
            Resources.UnloadUnusedAssets();
        }

        public void FlushDeferredMemorySweep()
        {
            if (!pendingMemorySweep) return;
            pendingMemorySweep = false;
            Resources.UnloadUnusedAssets();
        }

        public void NotifyBridgeReady()
        {
#if UNITY_IOS && !UNITY_EDITOR
            BladeRiftUnity_OnBridgeReady();
#endif
        }

        public void NotifyLaunchAck()
        {
#if UNITY_IOS && !UNITY_EDITOR
            BladeRiftUnity_OnLaunchAck();
#endif
        }

        public void EmitHudSnapshot(HudSnapshotPacket snapshot)
        {
            if (!float.IsFinite(snapshot.hitScreenX)) snapshot.hitScreenX = 0.5f;
            if (!float.IsFinite(snapshot.hitScreenY)) snapshot.hitScreenY = 0.5f;
#if UNITY_IOS && !UNITY_EDITOR
            BladeRiftUnity_OnHudSnapshot(JsonUtility.ToJson(snapshot));
#endif
        }

        public void EmitHaptic(int style, float intensity)
        {
            float safeIntensity = float.IsFinite(intensity) ? Mathf.Clamp01(intensity) : 0.5f;
#if UNITY_IOS && !UNITY_EDITOR
            BladeRiftUnity_OnHapticEvent(style, safeIntensity);
#else
            _ = (style, safeIntensity);
#endif
        }

        public void EmitSound(string cueRaw, float volume = 0.80f, float pan = 0f, float pitchScale = 1f)
        {
            float safeVol = float.IsFinite(volume) ? Mathf.Clamp01(volume) : 0.80f;
            float safePan = float.IsFinite(pan) ? Mathf.Clamp(pan, -1f, 1f) : 0f;
            float safePitch = float.IsFinite(pitchScale) ? Mathf.Clamp(pitchScale, 0.55f, 1.85f) : 1f;
#if UNITY_IOS && !UNITY_EDITOR
            if (!string.IsNullOrEmpty(cueRaw))
            {
                BladeRiftUnity_OnSoundEvent(cueRaw, safeVol, safePan, safePitch);
            }
#else
            _ = (cueRaw, safeVol, safePan, safePitch);
#endif
        }

        public void EmitMatchFinished(int winnerIndex)
        {
#if UNITY_IOS && !UNITY_EDITOR
            BladeRiftUnity_OnMatchFinished(winnerIndex);
#else
            _ = winnerIndex;
#endif
        }
    }
}
