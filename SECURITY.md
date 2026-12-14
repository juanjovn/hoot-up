# Security policy

Hoot-Up can replace application bundles. Treat a report about identity verification, update approval, archive handling, installation, or access to personal data as sensitive.

Use [GitHub private vulnerability reporting](https://github.com/juanjovn/hoot-up/security/advisories/new) to contact the maintainers. Avoid posting sensitive details in public issues. Include the Hoot-Up version, macOS version, CPU family, affected update source, expected behavior and a minimal safe reproduction using disposable fixtures. Remove account data, keys, signed URLs and your app inventory.

The latest preview receives fixes. Keep a backup of important data. If you suspect a problem, quit Hoot-Up and review App Management in System Settings. You can continue using each app’s own updater.

See [installation and recovery](README.md#installation-and-recovery) for the checks, limitations and previous-copy locations.

## Updates from the app and Terminal

The app and the bundled CLI use the same installer, verification checks, archive policy and per-user installation lock. Up to three downloads can be prepared together. The last checks, quit requests, exchanges and recovery actions run one app at a time. A failed post-exchange verification stops the batch and puts the affected app on hold.

Quitting another app always needs an explicit review. Approval is tied to a specific path, bundle ID, process ID and launch date. The updater requests a normal quit only after it verifies the staged copy. It refuses ambiguous instances and ancestor processes. A timeout leaves the installation untouched. Automatic updates and unattended commands never request a quit.

The optional command is a user-owned link in `~/.local/bin`. Keep this folder private to your account. Hoot-Up leaves existing commands and shell startup files alone. Run the CLI without elevated privileges. Review terminal output before sharing it, including JSON, which can reveal local paths, app names and versions.

App Management in Settings reports the last allowed or denied replacement at this installation path. It labels results from an earlier build as historical. The result can differ by target app and may change after you edit permissions. Hoot-Up never writes to another app as a permission probe. Use **Manage…** to inspect the current macOS setting.

Archive cleanup uses the same lock as installation and restoration. It verifies the selected records and archive digests, and leaves unrelated files and recovery folders alone. The optional **Don’t keep a copy** policy takes effect after confirmation. It applies to future verified updates from the app and CLI, including unattended installs. Restores still move the displaced app to Trash.

## Hoot-Up releases

Official builds starting with 1.0 build 7 contain an Ed25519 public key. The corresponding private key stays in the maintainer’s Keychain. The [release feed](https://github.com/juanjovn/hoot-up/blob/main/Updates/appcast.xml) and the exact DMG each have their own signature. Hoot-Up checks the feed before parsing it and verifies the DMG before mounting it. It accepts only newer builds from the expected repository. A valid release signature establishes that the signing key authorized those bytes. It cannot establish that the software is free of bugs or malware.

These previews use ad hoc macOS code signing. Apple has not notarized them. The first installation is a trust decision. Use the official release page, keep Gatekeeper enabled and stop if macOS reports malware or damage. A checksum from the same download page alone cannot establish who published the update.

The helper runs without elevation, checks its parent, stages a matching bundle, and waits for approval and process exit. Once a Developer ID release is installed, a replacement must keep its signing identity and pass the macOS assessment. The self-update path is separate from checks for other publishers.

Starting with 1.1.3, the app saves a single-use copy of selected preferences in local defaults before approving a replacement. Recovery requires a confirmed relaunch with the same request ID, target build and app path within five minutes. It respects explicit off selections, checks automatic update rules and leaves approval for network checks and App Management untouched. Hoot-Up can retry a previously active login registration once if macOS reports it missing. A request for approval goes to the user. An [ad hoc signature identifies one build](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements), so macOS can require fresh consent even with a valid update signature.

Report suspected signing-key loss or misuse privately. Maintainers should pause releases and publish recovery instructions through an independently verified channel. Anyone who suspects compromise should avoid in-app installation and verify a fresh installer independently.
