# Contributing to Hoot-Up

Bug reports, compatibility tests and interface improvements are welcome. For security reports, use [private disclosure](SECURITY.md).

## Build a local copy

Use Xcode 27 with the macOS SDK, Swift 6, and the Command Line Tools selected in Xcode Settings → Locations. The app runs on macOS Sequoia 15 and later. No account or signing certificate is needed to build for yourself.

```sh
git clone https://github.com/juanjovn/hoot-up.git
cd hoot-up
swift test
Scripts/build.sh
open dist/Hoot-Up.app
```

Open `Package.swift` in Xcode to edit. The packaged build includes the icon, artwork, usage descriptions and login item identity. The build script compiles for Apple silicon and Intel. With Xcode 27 it uses SwiftPM's native driver to preserve the SDK version in the linked executable. SwiftPM has deprecated this driver. When changing toolchains, check the SDK and minimum version on both slices with `xcrun vtool -show-build dist/Hoot-Up.app/Contents/MacOS/Hoot-Up`.

## Make a disk image

The additional Python tools only run during packaging. From the project root, run

```sh
python3 -m venv .venv
.venv/bin/python -m pip install --require-hashes -r Scripts/requirements-dmg.txt
Scripts/dmg.sh
```

This creates a universal DMG and its SHA-256 file in `dist/`. The filename includes both the app version and build number. Give each new preview a unique build number and matching tag so that existing download hashes remain valid. The default build uses local ad hoc signing. For public production releases a maintainer must supply a Developer ID Application identity via `SIGN_IDENTITY`, sign the app and DMG with `Scripts/dmg.sh`, then follow [Apple’s notarization instructions](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). Never commit certificates, keys or tokens.

After Apple accepts the submission, staple and validate the DMG, regenerate its checksum, and mount the final image on a clean Mac. Check the Applications shortcut, app signature and Gatekeeper assessment. Test first launch, declining permission setup, read-only checks, review cancellation, and a disposable update. Run through an upgrade from the previous release before publishing.

## Test a change

- Use local fixtures with example domains and temporary directories. The unit tests do not contact publishers or change installed software.
- For refresh changes, cover a staged rollout, a self-update during lookup and a changed download after **On Quit** approval. Check that refreshing one app leaves other offers and the global schedule alone.
- For recovery changes, use two signed versions of a disposable app. Check a full update and restore, refusal after a changed installation, skip persistence, archive expiry and a failed cleanup. Keep real Applications folders and Trash out of the test.
- `swift run Check` performs real update lookups. `swift run Check --verify "App Name"` can also download a supported update and try the exchange on a temporary copy. Check the final output for a verification result. These commands print installed names and versions. Remove identifying information before sharing output.
- For catalog entries, provide the exact bundle ID, the official cask and tests for mismatched identity or artifacts. Keep the vendor’s update requirements intact. Unsupported downloads should get a clear handoff.
- When testing the installer, use a disposable copy. Verify that only the matching image offers Eject on the first launch from Applications. Check Keep Mounted, a second launch and a launch directly from the image.
- For UI changes, check the narrow window, keyboard navigation, Reduce Motion, and light and dark appearances. Use fictional data in screenshots.

## Pull requests

Explain the user-visible change, include reproduction steps or a regression test, and list the Macs and OS versions you tested. Keep each pull request focused. Code contributions use the [MIT license](LICENSE). See the [artwork notice](Assets/NOTICE.md) for branding and redistribution.
