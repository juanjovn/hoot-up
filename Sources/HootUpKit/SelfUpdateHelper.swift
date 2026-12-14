import AppKit
import Darwin
import Foundation

/// A short-lived, unprivileged child of the installed app. This is deliberately
/// separate from ordinary installs, which never replace a running application.
@MainActor public enum SelfUpdateHelper {
    public static func run() async {
        let parent = getppid()
        do {
            let app = try SelfUpdateBundle.authorize(host: SelfUpdateBundle.executable(of: parent),
                                                     helper: SelfUpdateBundle.executable(of: getpid()))
            guard CommandLine.arguments.count == 2, let feed = Data(base64Encoded: CommandLine.arguments[1]) else {
                throw HootRelease.invalid
            }
            let release = try HootRelease.decode(feed)
            let original = try SelfUpdateBundle(app)
            try original.confirmDestination()
            try original.confirmRunningHost(parent)
            guard parent == getppid(), try release.isNewer(than: original.app.version, build: original.app.build) else {
                throw HootRelease.invalid
            }
            let (replies, sender) = AsyncStream<Bool>.makeStream()
            let task = Task {
                try await prepare(release, replacing: original, parent: parent, approval: replies)
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let allowed = readLine() == "install"
                if !allowed { task.cancel() }
                sender.yield(allowed)
                sender.finish()
            }
            try await task.value
        } catch {
            if error is CancellationError { return }
            if error is URLError { send("network") }
            else if error.localizedDescription == SelfUpdateBundle.location.localizedDescription { send("location") }
            else { send("invalid") }
        }
    }

    private static func send(_ text: String) {
        _ = fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)
        try? FileHandle.standardOutput.write(contentsOf: Data((text + "\n").utf8))
    }

    private static func prepare(_ release: HootRelease, replacing old: SelfUpdateBundle, parent: pid_t,
                                approval: AsyncStream<Bool>) async throws {
        let scratch = try Installer.temporaryFolder()
        defer { Installer.cleanup(scratch) }
        let file = release.package
        let budget: Int64
        do {
            budget = try Installer.downloadBudget(available: Installer.availableBytes(scratch), declaredSize: file.size)
        } catch { send("space"); return }
        send(SelfUpdateStep.downloading.rawValue)
        let (url, response) = try await HTTPS.download(file, budget: budget, lookup: .hootArchive)
        defer { try? FileManager.default.removeItem(at: url) }
        guard (response as? HTTPURLResponse)?.statusCode == 200, HTTPS.permits(response.url, lookup: .hootArchive) else {
            send("network")
            return
        }
        try Task.checkCancellation()
        send(SelfUpdateStep.verifying.rawValue)
        let image = scratch.appendingPathComponent("release.dmg")
        try FileManager.default.moveItem(at: url, to: image)
        try Installer.verifyArchive(image, file)
        try Task.checkCancellation()
        send(SelfUpdateStep.unpacking.rawValue)
        let candidate = try Installer.stage(.dmg, archive: image, directory: scratch, app: old.app)
        let new = try SelfUpdateBundle(candidate, replacing: old, expected: release)
        try old.confirmDestination()
        try old.confirmRunningHost(parent)
        let backups = try VersionStore.standard.backups()
        guard try Installer.FileID(backups).device == old.node.device, new.node.device == old.node.device,
              parent == getppid() else { throw SelfUpdateBundle.location }
        try Task.checkCancellation()
        send(try RestartReceipt.readyMessage(in: scratch))
        var answer = approval.makeAsyncIterator()
        guard await answer.next() == true else { return }
        try Task.checkCancellation()
        // No action on a crashed or disconnected parent without the approval word.
        for _ in 0..<300 {
            if getppid() != parent && exited(parent) {
                await finish(old: old, new: new, backups: backups, scratch: scratch)
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    nonisolated private static func exited(_ pid: pid_t) -> Bool {
        pid > 1 && Darwin.kill(pid, 0) != 0 && errno == ESRCH
    }

    // AppKit can lag a process exit or temporarily omit a new launch. Never
    // exchange files under a known-live PID, even with no matching bundle URL.
    nonisolated static func canRestore(launchedPID: pid_t?, running: Bool) -> Bool {
        !running && (launchedPID.map(exited) ?? true)
    }

    @MainActor private static func running(_ target: URL) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: HootRelease.identifier).contains {
            let pid = $0.processIdentifier
            guard pid != getpid(), !exited(pid) else { return false }
            guard let bundle = $0.bundleURL else { return true }
            return bundle.resolvingSymlinksInPath().path == target.path
        }
    }

    @MainActor private static func finish(old: SelfUpdateBundle, new: SelfUpdateBundle, backups: URL, scratch: URL) async {
        let target = old.app.url
        guard !running(target) else { return }
        let backup: URL
        do {
            backup = try Installer.commit(new.app.url, to: target, backups: backups, recheck: {
                try old.confirmDestination()
                guard !running(target) else { throw SelfUpdateBundle.unsafe }
            }, confirm: new.confirm)
        } catch let error as RecoveryRequired {
            warn("The exchange couldn’t be verified. Check the installed app and the recovery copy in Backups/\(error.folder).")
            return
        } catch {
            if !running(target) { await reopen(old) }
            return
        }

        var launchedApp: NSRunningApplication?
        var restart: RestartReceipt?
        do {
            let receipt = try RestartReceipt(directory: scratch, build: new.app.build)
            restart = receipt
            let launched = try await launch(target, arguments: receipt.arguments)
            launchedApp = launched
            let pid = launched.processIdentifier
            for _ in 0..<300 {
                if exited(pid) { break }
                if receipt.received(from: pid) {
                    // Early exits can race the first window. Keep the recovery
                    // copy until the new process is still alive after startup.
                    try await Task.sleep(for: .seconds(3))
                    guard !exited(pid), launched.bundleURL?.path == target.path else { break }
                    try new.confirm(at: target)
                    try old.confirm(at: backup)
                    try new.confirmRunningHost(pid)
                    guard !exited(pid) else { break }
                    try receipt.confirm(pid)
                    for _ in 0..<30 {
                        if receipt.finished(pid) || exited(pid) { break }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    do {
                        try FileManager.default.removeItem(at: backup)
                        _ = rmdir(backup.deletingLastPathComponent().path)
                    } catch {
                        warn("Hoot-Up updated. The previous copy is still in Backups/\(backup.deletingLastPathComponent().lastPathComponent).")
                    }
                    return
                }
                try await Task.sleep(for: .milliseconds(100))
            }
        } catch {
            // A failed launch may leave a valid running process. Never replace it.
        }
        // A normal Quit while verification was delayed must never reopen the
        // old app. Keep its recovery copy if completion was not confirmed.
        if let pid = launchedApp?.processIdentifier, restart?.quitNormally(pid) == true { return }
        guard canRestore(launchedPID: launchedApp?.processIdentifier, running: running(target)) else {
            warn("Hoot-Up is open, but the restart couldn’t be confirmed. The previous copy is in Backups/\(backup.deletingLastPathComponent().lastPathComponent).")
            return
        }
        do {
            try new.confirm(at: target)
            try old.confirm(at: backup)
            if let pid = launchedApp?.processIdentifier, restart?.quitNormally(pid) == true { return }
            guard canRestore(launchedPID: launchedApp?.processIdentifier, running: running(target)) else {
                throw SelfUpdateBundle.unsafe
            }
            try Installer.swap(backup, target)
            try old.confirm(at: target)
            try new.confirm(at: backup)
            try? FileManager.default.removeItem(at: backup)
            _ = rmdir(backup.deletingLastPathComponent().path)
            await reopen(old)
        } catch {
            warn("Hoot-Up couldn’t restore the previous version safely. Check the application and Backups/\(backup.deletingLastPathComponent().lastPathComponent).")
        }
    }

    @MainActor private static func launch(_ target: URL, arguments: [String]) async throws -> NSRunningApplication {
        guard !running(target) else { throw SelfUpdateBundle.unsafe }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = false
        config.arguments = arguments
        return try await NSWorkspace.shared.openApplication(at: target, configuration: config)
    }

    @MainActor private static func reopen(_ original: SelfUpdateBundle) async {
        do {
            try original.confirm(at: original.app.url)
            _ = try await launch(original.app.url, arguments: ["--hoot-update-interrupted"])
        } catch {
            warn("Couldn’t reopen Hoot-Up. Open the original copy in Applications or download the official installer.")
        }
    }

    @MainActor private static func warn(_ message: String) {
        _ = NSApplication.shared.setActivationPolicy(.accessory)
        let dialog = NSAlert()
        dialog.messageText = "Check Hoot-Up"
        dialog.informativeText = message + "\n\nRecovery copies are in ~/Library/Application Support/Hoot-Up."
        dialog.addButton(withTitle: "OK")
        dialog.runModal()
    }
}
