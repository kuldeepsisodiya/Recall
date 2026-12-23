#!/bin/bash
# Downloads Microsoft's official ONNX Runtime and wraps it for the Swift package.
set -euo pipefail
# Newer official macOS builds include Microsoft telemetry. Check docs/Privacy.md before upgrading.
version=1.22.0
checksum=cab6dcbd77e7ec775390e7b73a8939d45fec3379b017c7cb74f5b204c1a1cc07
vendor="$(cd "$(dirname "$0")/.." && pwd)/RecallKit/Vendor"
[ -d "$vendor/onnxruntime.xcframework" ] && { echo "Already installed"; exit 0; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
name="onnxruntime-osx-arm64-$version"
curl -fsSL -o "$work/ort.tgz" "https://github.com/microsoft/onnxruntime/releases/download/v$version/$name.tgz"
echo "$checksum  $work/ort.tgz" | shasum -a 256 -c -
tar xzf "$work/ort.tgz" -C "$work"
mkdir -p "$work/lib" "$work/include" "$vendor"
cp "$work/$name/lib/libonnxruntime.$version.dylib" "$work/lib/libonnxruntime.$version.dylib"
cp "$work/$name"/include/onnxruntime_c_api.h "$work/include/"
cp "$work/$name/LICENSE" "$vendor/onnxruntime-LICENSE"
cp "$work/$name/ThirdPartyNotices.txt" "$vendor/onnxruntime-ThirdPartyNotices.txt"
xcodebuild -create-xcframework -library "$work/lib/libonnxruntime.$version.dylib" -headers "$work/include" -output "$vendor/onnxruntime.xcframework"
