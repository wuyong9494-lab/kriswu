#!/bin/bash
# Run the reference MapKit visual check in a disposable iPhone simulator only.
set -euo pipefail
tmp="$(mktemp -d)"
device=''
cleanup() {
  if [[ -n "$device" ]]; then xcrun simctl shutdown "$device" || true; xcrun simctl delete "$device" || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
app="$tmp/MapProbe.app"
mkdir -p "$app" wumind-layout-proof
runtime=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print(max((x for x in json.load(sys.stdin)["runtimes"] if x["isAvailable"] and ".iOS-" in x["identifier"]), key=lambda r:tuple(map(int,r["version"].split("."))))["identifier"])')
device=$(xcrun simctl create "MapProbe" com.apple.CoreSimulator.SimDeviceType.iPhone-Air "$runtime")
xcrun simctl boot "$device"
python3 - "$app" <<'PY'
import sys,plistlib,pathlib
(pathlib.Path(sys.argv[1])/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleExecutable='MapProbe',
    CFBundleIdentifier='test.duty.MapProbe', CFBundleName='MapProbe', CFBundlePackageType='APPL',
    CFBundleVersion='1', CFBundleShortVersionString='1.0', MinimumOSVersion='16.2',
    CFBundleSupportedPlatforms=['iPhoneSimulator'], UIDeviceFamily=[1], UILaunchScreen={})))
PY
xcrun --sdk iphonesimulator swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-ios16.2-simulator" -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" scripts/duty_map_probe.swift -o "$app/MapProbe"
codesign --force --sign - "$app"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
xcrun simctl launch "$device" test.duty.MapProbe -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
sleep 20
xcrun simctl io "$device" screenshot wumind-layout-proof/MapProbe.png
