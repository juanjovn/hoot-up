#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in --sign|--verify|--online) ;; *)
    echo "Usage: $0 --sign | --verify | --online" >&2
    exit 2 ;;
esac

mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/update.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
verify="$scratch/verify"
xcrun swiftc -swift-version 6 -parse-as-library Sources/HootUpKit/*.swift Scripts/VerifyUpdate.swift -o "$verify"
case "$1" in
    --online) "$verify" --online Updates/appcast.xml; exit ;;
    --verify) "$verify" --local dist/appcast.xml; exit ;;
esac

# This step runs locally on the maintainer's Mac. Only the public key is in
# the repository. Never pass a private key through the shell or environment.
account=com.juanjovn.HootUp.releases.ed25519
tool="${SPARKLE_TOOLS:?Set SPARKLE_TOOLS to the verified Sparkle 2.10.1 bin directory}/sign_update"
expected="43c249771bafc3aa581228abae00731a012d324691b8292860896635050be76b"
[[ -x "$tool" && "$(shasum -a 256 "$tool" | cut -d ' ' -f 1)" == "$expected" ]] || {
    echo "Unexpected Sparkle signing tool." >&2
    exit 1
}
codesign --verify --strict --all-architectures "$tool"

info="dist/Hoot-Up.app/Contents/Info.plist"
version="$(plutil -extract CFBundleShortVersionString raw "$info")"
build="$(plutil -extract CFBundleVersion raw "$info")"
minimum="$(plutil -extract LSMinimumSystemVersion raw "$info")"
[[ "$version" =~ ^[0-9]+(\.[0-9]+){1,3}$ && "$build" =~ ^[1-9][0-9]*$ && "$minimum" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]
stem="$version-build.$build"
name="Hoot-Up-$stem.dmg"
dmg="dist/$name"
url="https://github.com/juanjovn/hoot-up/releases/download/v$stem/$name"
[[ "$(cat "$dmg.sha256")" == "$(cd dist && shasum -a 256 "$name")" ]]
"$verify" --preflight "$dmg"
size="$(stat -f %z "$dmg")"
signature="$("$tool" --account "$account" -p "$dmg")"
[[ "$signature" =~ ^[A-Za-z0-9+/]{86}==$ ]]
feed="$scratch/appcast.xml"
cat > "$feed" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Hoot-Up</title>
    <sparkle:bundleIdentifier>com.juanjovn.HootUp</sparkle:bundleIdentifier>
    <item>
      <title>Hoot-Up $version (build $build)</title>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <enclosure url="$url" length="$size" sparkle:edSignature="$signature" type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML
"$tool" --account "$account" --disable-signing-warning "$feed"
"$verify" --local "$feed"
mv "$feed" dist/appcast.xml
echo "Ready in dist/appcast.xml. Publish the DMG and checksum before updating the feed."
