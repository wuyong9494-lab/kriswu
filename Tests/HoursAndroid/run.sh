#!/usr/bin/env bash
set -euo pipefail
test -c /dev/kvm
if ! test -w /dev/kvm; then sudo setfacl -m "u:$(id -un):rw" /dev/kvm; fi
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"
image="system-images;android-34;default;x86_64"
sdkmanager --install "$image" "platforms;android-34" "build-tools;35.0.0" emulator >/dev/null
export ANDROID_USER_HOME="$RUNNER_TEMP/user"
export ANDROID_EMULATOR_HOME="$ANDROID_USER_HOME"
export ANDROID_AVD_HOME="$ANDROID_USER_HOME/avd"
mkdir -p "$ANDROID_AVD_HOME"
echo no | avdmanager create avd --name hours --package "$image" --device pixel_5 --force >/dev/null
if ! test -f "$ANDROID_AVD_HOME/hours.ini"; then
  ini=$(find "$RUNNER_TEMP" "$HOME/.android" "$HOME/.config" -name hours.ini -type f 2>/dev/null | head -1 || true)
  test -n "$ini" || { echo 'Missing hours.ini after AVD creation'; exit 1; }
  export ANDROID_AVD_HOME="${ini%/*}"
fi
emulator -list-avds | grep -x hours
adb start-server
emulator -avd hours -no-window -no-snapshot -no-audio -no-boot-anim \
  -gpu swiftshader_indirect -accel on -cores 2 -memory 2048 -camera-back none -camera-front none \
  > "$RUNNER_TEMP/avd.log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
bash Tests/HoursAndroid/build.sh
for attempt in {1..100}; do
  if ! kill -0 "$pid" 2>/dev/null; then
    echo "AVD failed to start"
    grep -Ei '^ERROR|^FATAL' "$RUNNER_TEMP/avd.log" | head -4
    exit 1
  fi
  if [[ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' || true)" = 1 ]]; then
    booted=1
    break
  fi
  sleep 2
done
test "${booted:-}" = 1
adb shell input keyevent 82
adb shell wm size 1080x2160
adb shell wm density 420
adb shell svc wifi disable
adb shell svc data disable
adb install -r host.apk
mkdir -p proof
{
  echo "AOSP Android $(adb shell getprop ro.build.version.release)"
  adb shell dumpsys webviewupdate | grep -i 'Current WebView package' | head -1 || true
} | tee proof/device.txt
timeout 155 node Tests/HoursAndroid/probe.mjs | tee proof/checks.txt
