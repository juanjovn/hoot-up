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
mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Helpers"
# Swift Build in Xcode 27 can stamp the deployment target as the SDK on
# SwiftPM executables. Link each architecture with the SwiftPM native driver.
slices=()
helpers=()
commands=()
for arch in arm64 x86_64; do
    flags=(--build-system native --scratch-path .build/portable --arch "$arch" -c "$mode")
    swift build "${flags[@]}" --product Hoot-Up
    swift build "${flags[@]}" --product HootUpRelaunch
    swift build "${flags[@]}" --product HootUpCLI
    bin="$(swift build "${flags[@]}" --show-bin-path)"
    slices+=("$bin/Hoot-Up")
    helpers+=("$bin/HootUpRelaunch")
    commands+=("$bin/HootUpCLI")
done
executable="$contents/MacOS/Hoot-Up"
helper="$contents/Helpers/HootUpRelaunch"
cli="$contents/Helpers/hoot-up"
xcrun lipo -create "${slices[@]}" -output "$executable"
xcrun lipo -create "${helpers[@]}" -output "$helper"
xcrun lipo -create "${commands[@]}" -output "$cli"
for arch in arm64 x86_64; do
    xcrun lipo "$executable" -verify_arch "$arch"
    xcrun lipo "$helper" -verify_arch "$arch"
    xcrun lipo "$cli" -verify_arch "$arch"
done
minimum="$(plutil -extract LSMinimumSystemVersion raw Assets/Info.plist)"
for component in "$executable" "$helper" "$cli"; do
    xcrun vtool -show-build "$component" | awk -v min="$minimum" '
    $1 == "minos" && $2 == min { minimumCount++ }
    $1 == "sdk" && $2 + 0 >= 26 { sdkCount++ }
    END { exit !(minimumCount == 2 && sdkCount == 2) }
' || { echo "Check the SDK and minimum macOS version for both architectures." >&2; exit 1; }
done
if [[ "$mode" == release ]]; then xcrun strip -S "$executable" "$helper" "$cli"; fi
cp Assets/Owl.png "$contents/Resources/"
cp LICENSE Assets/NOTICE.md "$contents/Resources/"
cp Assets/Info.plist "$contents/Info.plist"
if [[ "${HOOTUP_OFFICIAL:-0}" == 1 ]]; then
    plutil -insert HootUpOfficialRelease -bool true "$contents/Info.plist"
fi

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
codesign "${sign[@]}" --identifier com.juanjovn.HootUp.Relaunch "$helper"
codesign "${sign[@]}" --identifier com.juanjovn.HootUp.CLI "$cli"
helper_hash="$(shasum -a 256 "$helper" | cut -d ' ' -f 1)"
plutil -insert HootUpRelaunchSHA256 -string "$helper_hash" "$contents/Info.plist"
codesign "${sign[@]}" "$app"
codesign --verify --deep --strict "$app"
version="$(plutil -extract CFBundleShortVersionString raw "$contents/Info.plist")"
build="$(plutil -extract CFBundleVersion raw "$contents/Info.plist")"
test "$("$cli" --version)" = "Hoot-Up $version (build $build)"
"$cli" --help > /dev/null
if [[ -d dist/Hoot-Up.app ]]; then
    mv dist/Hoot-Up.app "$stage/previous.app"
fi
mv "$app" dist/
echo "$PWD/dist/Hoot-Up.app"
