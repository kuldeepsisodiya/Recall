#!/bin/bash
# Builds Recall in Release and packs it into build/Recall-<version>.dmg.
# Without a Developer ID the app is signed ad hoc, so macOS asks people to approve it once.
set -euo pipefail
cd "$(dirname "$0")/.."
derived="$PWD/build/release"
xcodebuild -project Recall.xcodeproj -scheme Recall -configuration Release -derivedDataPath "$derived" build -quiet

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
app="$stage/dmg/Recall.app"
mkdir -p "$stage/dmg"
ditto "$derived/Build/Products/Release/Recall.app" "$app"

licenses="$app/Contents/Resources/Licenses"
mkdir -p "$licenses"
cp LICENSE "$licenses/Recall.txt"
cp THIRD_PARTY.md "$licenses/Third-party.md"
cp RecallKit/Vendor/onnxruntime-LICENSE "$licenses/ONNX Runtime.txt"
cp RecallKit/Vendor/onnxruntime-ThirdPartyNotices.txt "$licenses/ONNX Runtime third-party notices.txt"
cp "$derived/SourcePackages/checkouts/GRDB.swift/LICENSE" "$licenses/GRDB.txt"

# Ad hoc signatures have no team, so library validation would reject Recall's own ONNX Runtime.
# Remove this exception once builds are signed with a Developer ID.
cp App/Recall.entitlements "$stage/entitlements.plist"
/usr/libexec/PlistBuddy -c "Add :com.apple.security.cs.disable-library-validation bool true" "$stage/entitlements.plist"
find "$app/Contents/Frameworks" \( -name "*.dylib" -o -name "*.framework" \) -prune -exec codesign --force --options runtime --sign - {} \;
codesign --force --options runtime --entitlements "$stage/entitlements.plist" --sign - "$app"
codesign --verify --deep --strict "$app"

version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")"
dmg="$PWD/build/Recall-$version.dmg"
ln -s /Applications "$stage/dmg/Applications"
hdiutil create -quiet -ov -volname "Recall $version" -srcfolder "$stage/dmg" -format UDZO "$dmg"
hdiutil verify -quiet "$dmg"
(cd build && shasum -a 256 "Recall-$version.dmg" | tee "Recall-$version.dmg.sha256")
