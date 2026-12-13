#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-release}"
case "$mode" in debug|release) ;; *) echo "Usage: $0 [debug|release]" >&2; exit 2 ;; esac
mkdir -p .build dist
stage="$(mktemp -d "$PWD/.build/package.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Hoot-Up.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
# Swift Build in Xcode 27 can stamp the deployment target as the SDK on
# SwiftPM executables. Link each architecture with the SwiftPM native driver.
slices=()
for arch in arm64 x86_64; do
    flags=(--build-system native --scratch-path .build/portable --arch "$arch" -c "$mode")
    swift build "${flags[@]}" --product Hoot-Up
    bin="$(swift build "${flags[@]}" --show-bin-path)"
    slices+=("$bin/Hoot-Up")
done
executable="$contents/MacOS/Hoot-Up"
xcrun lipo -create "${slices[@]}" -output "$executable"
for arch in arm64 x86_64; do xcrun lipo "$executable" -verify_arch "$arch"; done
minimum="$(plutil -extract LSMinimumSystemVersion raw Assets/Info.plist)"
xcrun vtool -show-build "$executable" | awk -v min="$minimum" '
    $1 == "minos" && $2 == min { minimumCount++ }
    $1 == "sdk" && $2 + 0 >= 26 { sdkCount++ }
    END { exit !(minimumCount == 2 && sdkCount == 2) }
' || { echo "Check the SDK and minimum macOS version for both architectures." >&2; exit 1; }
if [[ "$mode" == release ]]; then xcrun strip -S "$executable"; fi
cp Assets/Owl.png "$contents/Resources/"
cp LICENSE Assets/NOTICE.md "$contents/Resources/"
cp Assets/Info.plist "$contents/Info.plist"

# Xcode compiles the layered icon and the compatibility .icns in one pass.
# Its partial plist supplies both CFBundleIconName and CFBundleIconFile.
xcrun actool Assets/AppIcon.icon --compile "$contents/Resources" \
    --platform macosx --target-device mac --minimum-deployment-target "$minimum" \
    --app-icon AppIcon --output-partial-info-plist "$stage/icon.plist" \
    --output-format human-readable-text --warnings --notices
/usr/libexec/PlistBuddy -c "Merge '$stage/icon.plist'" "$contents/Info.plist"
test "$(plutil -extract CFBundleIconName raw "$contents/Info.plist")" = AppIcon
test -s "$contents/Resources/Assets.car"
test -s "$contents/Resources/AppIcon.icns"
sign=(--force --options runtime --sign "${SIGN_IDENTITY:--}")
if [[ -n "${SIGN_IDENTITY:-}" && "$SIGN_IDENTITY" != "-" ]]; then sign+=(--timestamp); fi
codesign "${sign[@]}" "$app"
codesign --verify --strict "$app"
if [[ -d dist/Hoot-Up.app ]]; then
    mv dist/Hoot-Up.app "$stage/previous.app"
fi
mv "$app" dist/
echo "$PWD/dist/Hoot-Up.app"
