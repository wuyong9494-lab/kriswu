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
        public event Action<FighterInputState> OnHostInputUpdated;
        public event Action OnPauseToggled;
        public event Action<bool> OnPauseStateSet;
        public event Action OnRematchRequested;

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
            public bool p1ShadowActive;
            public int p2Hp;
            public int p2MaxHp;
            public int p2Energy;
            public int p2Guard;
            public bool p2ShadowActive;
            public int p1Wins;
            public int p2Wins;
            public int roundNumber;
            public int roundTimeSeconds;
            public int comboHits;
            public int comboDamage;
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
            public int p1ThrowMode; // 0 = none, 1 = forward throw, 2 = back throw, 3 = throw tech
        }

#if UNITY_IOS && !UNITY_EDITOR
        [DllImport("__Internal")]
        private static extern void BladeRiftUnity_OnBridgeReady();

        [DllImport("__Internal")]
        private static extern void BladeRiftUnity_OnHudSnapshot(string json);

        [DllImport("__Internal")]
        private static extern void BladeRiftUnity_OnHapticEvent(int style, float intensity);

        [DllImport("__Internal")]
        private static extern void BladeRiftUnity_OnSoundEvent(string cueRaw, float volume, float pan);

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

        /// <summary>Called by SwiftUI host touch/gamepad controller at 60Hz.</summary>
        public void PushInputJson(string json)
        {
            try
            {
                var p = JsonUtility.FromJson<InputPacket>(json);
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
                    quickThrowPressed = p.quickThrow
                });
            }
            catch (Exception ex)
            {
                Debug.LogWarning($"[SF4NativeBridge] Bad input packet: {ex.Message}");
            }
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

        public void HandleMemoryWarning(string _)
        {
            Resources.UnloadUnusedAssets();
            GC.Collect();
        }

        public void NotifyBridgeReady()
        {
#if UNITY_IOS && !UNITY_EDITOR
            BladeRiftUnity_OnBridgeReady();
#endif
        }

        public void EmitHudSnapshot(HudSnapshotPacket snapshot)
        {
            if (float.IsNaN(snapshot.hitScreenX) || float.IsInfinity(snapshot.hitScreenX)) snapshot.hitScreenX = 0.5f;
            if (float.IsNaN(snapshot.hitScreenY) || float.IsInfinity(snapshot.hitScreenY)) snapshot.hitScreenY = 0.5f;
#if UNITY_IOS && !UNITY_EDITOR
            BladeRiftUnity_OnHudSnapshot(JsonUtility.ToJson(snapshot));
#endif
        }

        public void EmitHaptic(int style, float intensity)
        {
#if UNITY_IOS && !UNITY_EDITOR
            BladeRiftUnity_OnHapticEvent(style, Mathf.Clamp01(intensity));
#endif
        }

        public void EmitSound(string cueRaw, float volume = 0.80f, float pan = 0f)
        {
#if UNITY_IOS && !UNITY_EDITOR
            if (!string.IsNullOrEmpty(cueRaw))
            {
                BladeRiftUnity_OnSoundEvent(cueRaw, Mathf.Clamp01(volume), Mathf.Clamp(pan, -1f, 1f));
            }
#else
            _ = (cueRaw, volume, pan);
#endif
        }

        public void EmitMatchFinished(int winnerIndex)
        {
#if UNITY_IOS && !UNITY_EDITOR
            BladeRiftUnity_OnMatchFinished(winnerIndex);
#endif
        }
    }
}
