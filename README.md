<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Assets/IconDark.png">
    <img src="Assets/Icon.png" alt="An amber owl carrying an update" width="128">
  </picture>
</p>
<h1 align="center">Hoot-Up</h1>
<p align="center">Check your Mac apps in one place. Update them when you’re done using them.</p>
<p align="center">
  <a href="https://github.com/juanjovn/hoot-up/releases/download/v1.1.0/Hoot-Up-1.1.0.dmg"><strong>Download the DMG preview</strong></a>
  · <a href="https://github.com/juanjovn/hoot-up/releases/tag/v1.1.0">Release notes and checksum</a>
  · <a href="CONTRIBUTING.md">Build from source</a>
</p>

**macOS Sequoia 15 or later · Apple silicon and Intel · Free and open source**

Hoot-Up uses native Liquid Glass controls on macOS 26 and later. Sequoia uses standard Mac controls.

> **Preview 1.1.0** uses an ad hoc signature and hasn’t been notarized by Apple. Gatekeeper may block the downloaded build. If that happens, [build locally with Xcode](CONTRIBUTING.md#build-a-local-copy) or wait for a notarized release. Keep your Mac’s security settings enabled.

## Getting started

1. Open the DMG, drag the owl to **Applications**, eject the image and open Hoot-Up from Applications.
2. Choose **Check for Updates** to start without special permissions. Hoot-Up checks at launch and every six hours while running. Change the schedule in Settings, or press **⌘R** at any time.
3. To set up installation access, choose **Set Up & Check** at first launch or **Hoot-Up → App Management** later. Drag the owl from the floating guide to the App Management list. If the drop is unavailable, click **+** and select Hoot-Up. If it’s already listed, use its switch. Only you can approve or revoke access in macOS.
4. Choose **Review Updates** to see a batch matching the current search and filter. Uncheck any apps you want to leave out of that batch. Use **On Quit** to queue an open app for this session. Hoot-Up never quits another app for you.
5. Turn on **Auto-update** only if you want eligible closed apps updated immediately and on future checks. This is separate from App Management. Use **••• → Skip This Version** or **Exclude from Automatic Updates** to keep an app out of future automatic runs. Unchecking a review row only affects that batch.

### Reading the results

| Group | What to do |
| --- | --- |
| Ready to update | Review one app or the matching batch. Some releases always require manual review. |
| In use | Quit the app when convenient. Queue it for later if eligible. |
| Finish elsewhere | Use the linked store, the app’s updater or the Homebrew command. These releases stay outside Hoot-Up’s batch. |
| Couldn’t check | Look at the reason in the row. Retry the check with **⌘R**. |

**All Apps** includes apps with no compatible source. Click the footer to see coverage. **History** keeps the last 100 install attempts locally. Switch tabs with **⌘1**, **⌘2**, **⌘3** and search with **⌘F**.

Closing the window keeps the scheduler running when the menu bar item is enabled. Quitting Hoot-Up stops all checks. There’s no background daemon. **Stop** cancels the batch, disables automatic updates and clears pending On Quit requests. **Open at login** is optional.

## What it can update

Hoot-Up looks at top-level apps in `/Applications` and `~/Applications`, plus their Utilities and Setapp folders. It skips symbolic links and itself. Version comparisons are conservative and use dotted numbers. Apps without a usable result stay separate from confirmed current apps.

| Source | Behavior |
| --- | --- |
| [Sparkle](https://sparkle-project.org/documentation/publishing/) | Reads HTTPS appcasts, including supported signed feeds. Considers compatible stable releases. Direct installs require a matching Ed25519 archive signature and a full ZIP or DMG containing the app. |
| [Homebrew catalog](https://formulae.brew.sh/docs/api/) | On Apple silicon, selected independently installed apps can use the vendor archive identified by an exact bundle ID mapping, matching app artifact and published SHA-256. No Homebrew installation or adoption required. |
| Homebrew-managed apps | Detects Caskroom links. Reports compatible feed or catalog versions and offers a command to copy. Hoot-Up leaves cask ownership and upgrades with Homebrew. |
| App Store | Looks up bundle identifiers in Apple's public catalog for your Mac’s region. Results are advisory. Availability depends on storefront, OS and account. Use [App Store automatic updates](https://support.apple.com/en-us/102629) for installation. |
| Setapp, macOS and other apps | Routes you to the appropriate manager or the app. No assumptions about the latest version. |

The supported catalog mappings live in [Feeds.swift](Sources/HootUpKit/Feeds.swift). The catalog can lag a publisher or contain a staged release. Hoot-Up doesn’t execute cask scripts or package installers. It doesn’t implement every vendor’s update policy or every Sparkle feature. Keep the vendor’s updater enabled where you need its release channels or special install steps.

## Installation and recovery

- Hoot-Up works without a privileged helper. Only closed, user-owned apps in the two top-level Applications folders are eligible. Minor and patch releases can run automatically. Changes to the first version component, detected phased rollouts and explicit publisher restrictions require manual review or a handoff.
- Hoot-Up verifies each archive before extraction. It checks bundle ID, versions, architecture, Developer ID, team and the original [designated requirement](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). It checks the staged signature and runs the macOS execution assessment. Failed checks leave the installed app in place.
- Immediately before a same-volume atomic exchange, Hoot-Up checks the original again. It sends the old copy to Trash or, if that fails, to `~/Library/Application Support/Hoot-Up/Backups`. A successful exchange does not test the new app’s runtime behavior. To restore an old version, turn off automatic updates, quit the app and restore its previous bundle. App data and migrations are outside Hoot-Up’s scope.
- A download can time out. Retry the row or use **••• → Open** to check with the publisher. Network errors are eligible for another attempt after a fresh scan. Review other failures manually. If macOS denies replacement, use the app’s own updater or review System Settings → Privacy & Security → App Management.

## Privacy

No Hoot-Up account, backend or analytics. Checking contacts publishers at app-provided feed URLs, Apple's lookup service for App Store identifiers, and Homebrew for relevant cask tokens. Downloads contact the host specified by the source and may follow HTTPS redirects. Preferences, exclusions and attempt history stay in local defaults. Diagnostic output contains app names and versions. Review it before sharing.

Hoot-Up does not ask for Full Disk Access, Accessibility, or your Apple Account password. [App Management](https://support.apple.com/en-bw/guide/mac-help/mchl211c911f/mac) allows an app to update or delete other applications. Grant it only to software you trust. To revoke access, turn off Hoot-Up in System Settings → Privacy & Security → App Management. If a replacement is denied, use the guide in the failed row and retry when ready.

## Development

The project uses SwiftUI, AppKit and Swift Package Manager with no runtime package dependencies. The [build guide](CONTRIBUTING.md) covers Xcode, tests, disposable verification and disk images. Report bugs through [Issues](https://github.com/juanjovn/hoot-up/issues) and sensitive problems through [private disclosure](SECURITY.md).

The code and documentation use the [MIT license](LICENSE). The [owl artwork and branding](Assets/NOTICE.md) are reserved separately. [Artwork sources and credits](Assets/README.md) include the editable Icon Composer document.
