# Contributing to Hoot-Up

Bug reports, compatibility tests and interface improvements are welcome. For security reports, use [private disclosure](SECURITY.md).

## Build a local copy

Use Xcode 27 with the macOS SDK, Swift 6, and the Command Line Tools selected in Xcode Settings → Locations. The app runs on macOS Sequoia 15 and later. No account or signing certificate is needed to build for yourself.

```sh
git clone https://github.com/juanjovn/hoot-up.git
cd hoot-up
swift test
swift run HootUpCLI --help
Scripts/build.sh
dist/Hoot-Up.app/Contents/Helpers/hoot-up --version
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

## Publish a signed Hoot-Up update

Local builds have self-updates disabled. Only a maintainer with the Hoot-Up release key in the login Keychain can authorize an official feed. The updater uses CryptoKit and a bundled, unprivileged helper. The [Sparkle signing tool](https://sparkle-project.org/documentation/) runs on the release Mac only.

1. Start with a clean, reviewed revision. Increment `CFBundleVersion` in `Assets/Info.plist` for every build, including previews with the same marketing version. Never reuse an existing tag or replace its assets.
2. Run `swift test` and `HOOTUP_OFFICIAL=1 Scripts/dmg.sh`. For a production release, complete Developer ID signing and notarization as described above. Finish stapling and recomputing the checksum before signing the update.
3. Use the official [Sparkle 2.10.1 tools](https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-2.10.1.tar.xz). Verify the archive SHA-256 against `1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27` before extracting it. Set `SPARKLE_TOOLS` to its `bin` directory. The script also checks the signing executable’s hash.
4. Run `Scripts/sign-update.sh --sign` locally. It checks the final DMG, uses the dedicated Keychain account, and writes `dist/appcast.xml` only after the shipping verifier accepts both signatures. Run `Scripts/sign-update.sh --verify` to repeat verification without private key access.
5. Tag the tested revision as `v<VERSION>-build.<BUILD>`. Publish `Hoot-Up-<VERSION>-build.<BUILD>.dmg` and its matching `.sha256` on that release. Verify the anonymous downloads before copying `dist/appcast.xml` to `Updates/appcast.xml` and updating the README links on `main`. Preserve the exact bytes, including line endings.
6. Run `Scripts/sign-update.sh --online` after publishing. It checks the public feed against your checkout, downloads the DMG over the same network path as Hoot-Up, verifies both signatures, and prints the SHA-256. It never launches the downloaded app.

Keep the private key out of Git, build logs, and CI. Never sign an unreviewed checkout or a contributor-supplied binary. A fork needs its own app identity, release URLs and keys. If the release key is lost, expect to distribute a new trusted copy manually.

## Test a change

- Use local fixtures with example domains and temporary directories. The unit tests do not contact publishers or change installed software.
- For network changes, test dropped connections, server delays, cancellation, timeout and certificate rejection. Keep retries limited to metadata lookups and exclude raw URLs from errors.
- For onboarding, test **Set Up App Management…**, **Check Only** and quitting the sheet. Opening the guide must never record a permission grant or switch on automatic updates.
- For refresh changes, cover a staged rollout, a self-update during lookup and a changed download after **On Quit** approval. Check that refreshing one app leaves other offers and the global schedule alone.
- For recovery changes, use two signed versions of a disposable app. Check a full update and restore, refusal after a changed installation, skip persistence, archive expiry and a failed cleanup. Keep real Applications folders and Trash out of the test.
- `swift run HootUpCLI list` stays local. `swift run HootUpCLI check "App Name"` looks up a specific app. `swift run HootUpCLI verify "App Name"` downloads a supported update and tries the exchange on a disposable copy. Remove identifying information from output before sharing it.
- For CLI work, test ambiguous names, JSON and exit codes, interactive refusal and cancellation. Test link changes with a temporary home directory. Run a second instance during an install and check that it can only read.
- For batch changes, check overlap during preparation and exclusive replacement. Use a disposable regular app to test **Update & Reopen**, refusal to quit, a changed process and reopening the verified original after a cancelled exchange. Never test quit requests on someone’s real apps.
- For catalog entries, provide the exact bundle ID, the official cask and tests for mismatched identity or artifacts. Keep the vendor’s update requirements intact. Unsupported downloads should get a clear handoff.
- When testing the installer, use a disposable copy. Verify that only the matching image offers Eject on the first launch from Applications. Check Keep Mounted, a second launch and a launch directly from the image.
- For UI changes, check the narrow window, keyboard navigation, Reduce Motion, and light and dark appearances. Use fictional data in screenshots.
- For menu bar changes, test closing and reopening the window, minimizing it, hiding the app, removing the menu item and quitting during a batch. Keep a way back into the app whenever it is running.
- For storage changes, cover filtered and bulk deletion, a new copy arriving after confirmation, an altered archive, interrupted cleanup and settings shared with the CLI. Verify the legacy off setting still means Trash.
- For Hoot-Up updates, use a throwaway bundle ID, isolated Applications and support folders, and a disposable key. Test a successful relaunch, an intentional immediate Quit, a modified DMG, cancellation, and exits both before and after the first window appears.
- For preference changes, check an upgrade from 1.1.2 without a saved login choice and a newer upgrade with one. Test both on and off, a stale receipt, changed exclusions and a pending macOS approval. Inject a test login service and isolated defaults. Never change real login items or privacy permissions to run these tests.

## Pull requests

Explain the user-visible change, include reproduction steps or a regression test, and list the Macs and OS versions you tested. Keep each pull request focused. Code contributions use the [MIT license](LICENSE). See the [artwork notice](Assets/NOTICE.md) for branding and redistribution.
