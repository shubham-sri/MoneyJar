#!/bin/bash
# Builds dist/MoneyJar-Android.apk, signed with this computer's debug key. Needs JDK 17 or later and the Android SDK.
set -euo pipefail
cd "$(dirname "$0")/.."
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
# Without VERSION, the version in android/app/build.gradle.kts is used.
./android/gradlew -q -p android :app:assembleRelease
mkdir -p dist
cp android/app/build/outputs/apk/release/app-release.apk dist/MoneyJar-Android.apk
echo "Built dist/MoneyJar-Android.apk"
