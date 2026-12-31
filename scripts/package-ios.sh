#!/bin/bash
# Builds dist/MoneyJar-iPhone-unsigned.ipa. Needs Xcode. An iPhone only accepts it once it's signed with an Apple Account.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Without VERSION, the version in the Xcode project is used.
xcodebuild archive -quiet -project ios/MoneyJar.xcodeproj -scheme MoneyJar -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$WORK/MoneyJar.xcarchive" \
  CODE_SIGNING_ALLOWED=NO ${VERSION:+"MARKETING_VERSION=$VERSION"}

mkdir -p "$WORK/Payload" dist
cp -R "$WORK/MoneyJar.xcarchive/Products/Applications/MoneyJar.app" "$WORK/Payload/"
rm -f dist/MoneyJar-iPhone-unsigned.ipa
(cd "$WORK" && zip -qry MoneyJar.ipa Payload)
mv "$WORK/MoneyJar.ipa" dist/MoneyJar-iPhone-unsigned.ipa
echo "Built dist/MoneyJar-iPhone-unsigned.ipa"
