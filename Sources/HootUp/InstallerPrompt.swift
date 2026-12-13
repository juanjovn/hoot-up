import AppKit
import HootUpKit

@MainActor
enum InstallerPrompt {
    static func offerIfNeeded() async {
        let app = Bundle.main.bundleURL
        let prefs = UserDefaults.standard
        let key = "checkedInstallerBuild"
        guard !AppLocation.isTransient, InstallerDisk.isInstalled(app),
              let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              prefs.string(forKey: key) != build else { return }
        prefs.set(build, forKey: key)
        let disk = await Task.detached { InstallerDisk.find(for: app) }.value
        guard let disk, !Task.isCancelled else { return }
        let alert = NSAlert()
        alert.messageText = "Eject the Hoot-Up installer?"
        alert.informativeText = "Hoot-Up is running from Applications. Ejecting the installer keeps the downloaded .dmg file on your Mac."
        alert.addButton(withTitle: "Eject")
        alert.addButton(withTitle: "Keep Mounted").keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try await Task.detached { try disk.eject(for: app) }.value
        } catch {
            // If the user already ejected the installer in Finder, we're done.
            guard await Task.detached(operation: { InstallerDisk.find(for: app) }).value == disk else { return }
            let warning = NSAlert()
            warning.messageText = "The installer is still mounted"
            warning.informativeText = "Close any files on the Hoot-Up disk, then eject it in Finder."
            warning.runModal()
        }
    }
}
