#!/usr/bin/env bash
set -euo pipefail
# Throwaway APK, no Gradle or third-party libraries.
src="$PWD/Tests/HoursAndroid"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
out="$PWD/host.apk"
cd "$tmp"
tools="$ANDROID_HOME/build-tools/35.0.0"
sdk="$ANDROID_HOME/platforms/android-34/android.jar"
mkdir classes dex
javac -encoding UTF-8 --release 11 -classpath "$sdk" -d classes "$src/Hours.java"
"$tools/d8" --min-api 30 --lib "$sdk" --output dex classes/test/local/hours/*.class
"$tools/aapt" package -f -M "$src/AndroidManifest.xml" -I "$sdk" -F unsigned.apk
(cd dex && zip -q ../unsigned.apk classes.dex)
"$tools/zipalign" -f 4 unsigned.apk aligned.apk
# Disposable emulator fixture, no project signing assets.
export LOCAL_FIXTURE_PASSWORD
LOCAL_FIXTURE_PASSWORD=$(openssl rand -hex 18)
keytool -genkeypair -alias local -keystore temporary.p12 -storepass:env LOCAL_FIXTURE_PASSWORD \
  -keyalg RSA -keysize 2048 -validity 2 -dname 'CN=Test Fixture' >/dev/null
"$tools/apksigner" sign --ks temporary.p12 --ks-pass env:LOCAL_FIXTURE_PASSWORD --out "$out" aligned.apk
"$tools/apksigner" verify "$out"
