# Security policy

Hoot-Up can replace application bundles. Treat a report about identity verification, update approval, archive handling, installation, or access to personal data as sensitive.

Use [GitHub private vulnerability reporting](https://github.com/juanjovn/hoot-up/security/advisories/new) to contact the maintainers. Avoid posting sensitive details in public issues. Include the Hoot-Up version, macOS version, CPU family, affected update source, expected behavior and a minimal safe reproduction using disposable fixtures. Remove account data, keys, signed URLs and your app inventory.

The latest preview receives fixes. Keep a backup of important data. If you suspect a problem, quit Hoot-Up and review App Management in System Settings. You can continue using each app’s own updater.

See [installation and recovery](README.md#installation-and-recovery) for the checks, limitations and previous-copy locations.

## Hoot-Up releases

Official builds starting with 1.0 build 7 contain an Ed25519 public key. The corresponding private key stays in the maintainer’s Keychain. The [release feed](https://github.com/juanjovn/hoot-up/blob/main/Updates/appcast.xml) and the exact DMG each have their own signature. Hoot-Up checks the feed before parsing it and verifies the DMG before mounting it. It accepts only newer builds from the expected repository. A valid release signature establishes that the signing key authorized those bytes. It cannot establish that the software is free of bugs or malware.

These previews use ad hoc macOS code signing. Apple has not notarized them. The first installation is a trust decision. Use the official release page, keep Gatekeeper enabled and stop if macOS reports malware or damage. A checksum from the same download page alone cannot establish who published the update.

The helper runs without elevation, checks its parent, stages a matching bundle, and waits for approval and process exit. Once a Developer ID release is installed, a replacement must keep its signing identity and pass the macOS assessment. The self-update path is separate from checks for other publishers.

Report suspected signing-key loss or misuse privately. Maintainers should pause releases and publish recovery instructions through an independently verified channel. Anyone who suspects compromise should avoid in-app installation and verify a fresh installer independently.
