#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
builder="${DMGBUILD:-.venv/bin/dmgbuild}"
if [[ ! -x "$builder" ]]; then
    echo "Install the DMG tools as described in CONTRIBUTING.md." >&2
    exit 1
fi
Scripts/build.sh
app=dist/Hoot-Up.app
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
build="$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")"
dmg="dist/Hoot-Up-$version-build.$build.dmg"
stage="$(mktemp -d "$PWD/.build/dmg.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
xcrun swift Scripts/InstallerBackground.swift
"$builder" -s Scripts/dmg-settings.py "Hoot-Up" "$stage/Hoot-Up.dmg"
if [[ -n "${SIGN_IDENTITY:-}" && "$SIGN_IDENTITY" != "-" ]]; then
    codesign --timestamp --sign "$SIGN_IDENTITY" "$stage/Hoot-Up.dmg"
    codesign --verify --strict "$stage/Hoot-Up.dmg"
fi
hdiutil verify "$stage/Hoot-Up.dmg"
mv "$stage/Hoot-Up.dmg" "$dmg"
(cd dist && shasum -a 256 "$(basename "$dmg")" > "$(basename "$dmg").sha256")
echo "$PWD/$dmg"
