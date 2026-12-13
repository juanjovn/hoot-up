<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Assets/IconDark.png">
    <img src="Assets/Icon.png" alt="" width="96" height="96">
  </picture>
</p>

<h1 align="center">Hoot-Up</h1>
<p align="center">Find updates for your Mac apps. Install them now or when you quit each app.</p>

<p align="center">
  <a href="https://github.com/juanjovn/hoot-up/releases/download/v1.0-build.5/Hoot-Up-1.0-build.5.dmg"><img src="Assets/Readme/Download.svg" width="292" height="58" alt="Download Hoot-Up for Mac (.dmg)"></a>
</p>
<p align="center">
  <strong>Free · 1.0 preview</strong><br>
  macOS 15 Sequoia or later · Apple silicon and Intel<br>
  <a href="#install-hoot-up"><strong>How to install</strong></a> ·
  <a href="https://github.com/juanjovn/hoot-up/releases/tag/v1.0-build.5">Release notes</a> ·
  <a href="https://github.com/juanjovn/hoot-up/releases/download/v1.0-build.5/Hoot-Up-1.0-build.5.dmg.sha256">SHA-256</a> ·
  <a href="CONTRIBUTING.md#build-a-local-copy">Build from source</a>
</p>

> [!IMPORTANT]
> This preview uses an ad hoc signature and hasn’t been notarized by Apple. Keep Gatekeeper enabled. You can also [build with Xcode](CONTRIBUTING.md#build-a-local-copy) or wait for a notarized release.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Assets/Readme/Night.png">
    <img src="Assets/Readme/Day.png" width="650" alt="Hoot-Up sample window showing two updates ready to review and an open app that can update on quit">
  </picture>
</p>

## Install Hoot-Up

Use steps 2 and 3 only if macOS can’t verify Hoot-Up and you trust the [official download](https://github.com/juanjovn/hoot-up/releases/download/v1.0-build.5/Hoot-Up-1.0-build.5.dmg). **Stop if macOS reports damage or malware.**

<p align="center">
  <img src="Assets/Readme/Install.png" width="232" alt="1. Open the DMG, drag Hoot-Up to Applications, then open it from there.">
  <img src="Assets/Readme/Privacy.png" width="232" alt="2. If macOS can’t verify Hoot-Up, dismiss the alert and open System Settings → Privacy &amp; Security.">
  <img src="Assets/Readme/OpenAnyway.png" width="232" alt="3. Scroll to Security, find Hoot-Up, choose Open Anyway and confirm when prompted.">
</p>

**Can’t find Open Anyway?** Try opening Hoot-Up from Applications, then dismiss the alert. Check **Privacy & Security → Security** within [about an hour](https://support.apple.com/en-gb/guide/mac-help/mh40617/mac). Click **Open** first if shown.

## Get started

Choose **Eject** if prompted, then **Check for Updates**. Checking needs no special permissions. Use **Review Updates** to choose what to install.

Hoot-Up checks at launch and every six hours while running. Change the schedule in Settings or press **⌘R**. Closing the window keeps the scheduler running if the menu bar owl is enabled. Quit Hoot-Up to stop all checks.

## Work without interruptions

| In the Updates tab | What you can do |
| --- | --- |
| **Ready to update** | Review one app or a batch. Search first to narrow the batch. |
| **In use** | Choose **On Quit** to queue an eligible update for this session. Hoot-Up never quits another app for you. |
| **Finish elsewhere** | Follow the link to Apple, the publisher, or the app’s store. For Homebrew apps, copy the suggested command. |
| **Couldn’t check** | See why the check failed and press **⌘R** to try again. |

**All Apps** includes apps with no compatible source. Click the footer to see coverage. **History** keeps the last 100 installation attempts locally. Switch tabs with **⌘1**, **⌘2**, **⌘3** and search with **⌘F**.

### Keep track of Xcode

Hoot-Up recognizes renamed and side-by-side Xcode installations in the Applications folders. It checks for compatible stable versions by default. Turn on **Settings → Xcode → Include betas and release candidates** to see previews too.

Choose **Get Xcode…** under **Finish elsewhere**. When both a preview and a newer stable version are available, you can switch between them in the same panel. Hoot-Up compares product builds so it won’t offer a final release identical to an installed RC.

- **Copy Version & Open Xcodes** appears when Hoot-Up finds the signed [Xcodes app](https://github.com/XcodesOrg/XcodesApp). Paste the version into its search field and choose the build shown in Hoot-Up.
- **Download .xip from Apple** opens the selected archive in your browser when the catalog path matches the expected Apple host, version and release channel. Apple may ask you to sign in. The [Apple Developer Downloads](https://developer.apple.com/download/all/?q=Xcode) link is always available, filtered to the version.
- **Copy command** puts a version-specific [xcodes CLI](https://github.com/XcodesOrg/xcodes) command on your clipboard. Review it and run it yourself in Terminal if you use the CLI.

Hoot-Up never runs that command, handles your Apple credentials, replaces a toolchain or changes your selected developer directory.

### Choose how much to automate

- **App Management** is optional. Choose **Set Up & Check** at first launch or **Hoot-Up → App Management** later. Drag the owl from the guide to the settings list, or click **+** and select Hoot-Up. If it’s already listed, use its switch.
- **Auto-update** starts off. Turning it on updates eligible closed apps immediately and after future checks. Major upgrades and phased releases stay manual. Unattended offers expire after 24 hours. If checks run only at launch, press **⌘R** to refresh expired offers.
- **Skip This Version** ignores a specific release. **Exclude from Automatic Updates** keeps an app manual. Unchecking a review row only changes that batch.
- **Stop** cancels the batch, disables automatic updates and clears pending On Quit requests.

## What Hoot-Up can check

Hoot-Up looks in `/Applications`, `~/Applications`, and their Utilities and Setapp folders. It skips symbolic links and itself. It compares dotted numeric versions and keeps unknown results separate from confirmed current apps.

| Source | How updates work |
| --- | --- |
| [Sparkle](https://sparkle-project.org/documentation/publishing/) | Reads HTTPS appcasts, including supported signed feeds. Direct installs require a full ZIP or DMG, a verified Ed25519 archive signature and a stated app version. A build number alone goes to the publisher’s updater. |
| [Homebrew catalog](https://formulae.brew.sh/docs/api/) | On Apple silicon, selected independently installed apps can use a vendor archive matched by bundle ID, app artifact and SHA-256. No Homebrew installation required. |
| Homebrew-managed apps | Detects Caskroom links and offers a command to copy. Homebrew remains in charge of the installation. |
| Mac App Store | Checks Apple’s public catalog for your region. Results depend on storefront, OS and account. Use [App Store automatic updates](https://support.apple.com/en-us/102629) to install them. |
| Xcode | Checks the independent [Xcode Releases](https://xcodereleases.com/) catalog for your macOS version and processor. Downloads go through Apple. |
| Setapp, macOS and other apps | Points you to the appropriate manager or the app itself. |

<details>
<summary><strong>Compatibility and limitations</strong></summary>

The [catalog mappings](Sources/HootUpKit/Feeds.swift) can lag a publisher or contain a staged release. Hoot-Up doesn’t run cask scripts or package installers. It supports a subset of Sparkle features. Keep the vendor’s updater enabled where you need its release channels or special install steps.

The interface uses native Liquid Glass controls on macOS 26 and later, and standard Mac controls on Sequoia. The example window above uses fictional apps and static controls.

</details>

## Privacy

Hoot-Up has no account, backend or analytics. Checking contacts the feed URLs supplied by your apps, including any query parameters. Publisher feeds and downloads may follow HTTPS redirects. Apple receives eligible App Store bundle IDs in groups of up to 20 with your region. Homebrew receives relevant cask names. If Xcode is present, Hoot-Up fetches one public release catalog and compares builds locally. It sends no installed Xcode versions to the catalog.

Preferences, exclusions and attempt history stay in local defaults. Diagnostic output can include app names and versions. Review it before sharing.

Hoot-Up never asks for Full Disk Access, Accessibility access or an Apple Account password. [App Management](https://support.apple.com/en-bw/guide/mac-help/mchl211c911f/mac) allows an app to update or delete other applications. Grant it only to software you trust. To revoke access, turn off Hoot-Up in **System Settings → Privacy & Security → App Management**.

## Installation and recovery

Only closed, user-owned apps in the two top-level Applications folders are eligible. Hoot-Up runs without a privileged helper. It checks the archive before extraction, then verifies the bundle ID, versions, architecture, Developer ID, team and original [designated requirement](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). It checks the staged signature and runs the macOS execution assessment.

Hoot-Up rechecks both apps before an atomic exchange on the same volume. It checks the result before moving the old app to Trash. If the exchange can’t be confirmed, Hoot-Up stops the batch, disables automatic updates and preserves the previous app in `~/Library/Application Support/Hoot-Up/Backups`. That folder also holds old copies when Trash is unavailable.

To restore a previous version, turn off automatic updates, quit the affected app and restore its previous bundle. A successful exchange can’t guarantee runtime behavior or undo app data migrations.

## Contribute

[Build and test](CONTRIBUTING.md) · [Report a bug](https://github.com/juanjovn/hoot-up/issues) · [Report a security issue privately](SECURITY.md)

The code and documentation use the [MIT license](LICENSE). The [owl artwork and branding](Assets/NOTICE.md) are reserved separately. [Artwork sources and credits](Assets/README.md) include the editable Icon Composer document.
