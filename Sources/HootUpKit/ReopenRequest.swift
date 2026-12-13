import AppKit
import Darwin
import Foundation

/// Consent applies to one running instance of the exact selected installation.
/// A second copy or a relaunch during download invalidates the request.
public struct ReopenRequest: Equatable, Sendable {
    let path: String
    let identifier: String
    let pid: pid_t
    let started: Date

    @MainActor private static func instance(_ app: LocalApp) -> NSRunningApplication? {
        let copies = app.instances
        guard copies.count == 1, let live = copies.first, !live.isTerminated,
              live.activationPolicy == .regular, live.processIdentifier > 1,
              live.bundleURL?.resolvingSymlinksInPath().path == app.id,
              let executable = app.executable,
              live.executableURL?.resolvingSymlinksInPath().path ==
                  app.url.appendingPathComponent("Contents/MacOS").appendingPathComponent(executable).path,
              app.bundleID != HootRelease.identifier, !isAncestor(live.processIdentifier) else { return nil }
        return live
    }

    // A terminal or editor hosting this command must not be asked to quit.
    private static func isAncestor(_ candidate: pid_t) -> Bool {
        var cursor = getpid()
        for _ in 0..<128 {
            if cursor == candidate { return true }
            if cursor <= 1 { return false }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(cursor, PROC_PIDTBSDINFO, 0, &info, size) == size else { return true }
            cursor = pid_t(info.pbi_ppid)
        }
        return true
    }

    @MainActor public static func capture(_ item: Finding) -> ReopenRequest? {
        guard item.canInstall, let live = instance(item.app), let date = live.launchDate else { return nil }
        return ReopenRequest(path: item.id, identifier: item.app.bundleID, pid: live.processIdentifier, started: date)
    }

    @MainActor func quit(_ item: Finding) async throws {
        try Task.checkCancellation()
        guard item.id == path, item.app.bundleID == identifier, let live = Self.instance(item.app),
              live.processIdentifier == pid, live.launchDate == started else {
            throw Issue("The running copy changed. Review it again before quitting.")
        }
        guard live.terminate() else {
            throw Issue("Couldn’t ask this app to quit. Quit it yourself and try again.")
        }
        // The user may be responding to a save dialog. A cancelled batch still
        // waits for this one request so it can reopen the verified original.
        try await Task { @MainActor in
            for _ in 0..<450 {
                if LocalApp.exited(pid) { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw Issue("The app stayed open. Nothing was replaced. Save your work and try again.")
        }.value
    }

    @MainActor func reopen(_ app: LocalApp) async throws {
        guard app.id == path, app.bundleID == identifier else { throw Self.couldNotReopen }
        if let live = Self.instance(app), live.bundleURL?.path == path { return }
        guard !app.isRunning else { throw Self.couldNotReopen }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.createsNewApplicationInstance = false
        // A late Launch Services callback must not hold the queue or trigger a
        // second launch. At most one result can win, including on cancellation.
        let (results, reply) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let timeout = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            reply.finish()
        }
        defer { timeout.cancel(); reply.finish() }
        NSWorkspace.shared.openApplication(at: app.url, configuration: configuration) { launched, _ in
            if let launched, launched.bundleIdentifier == identifier,
               launched.bundleURL?.resolvingSymlinksInPath().path == path,
               !launched.isTerminated, !LocalApp.exited(launched.processIdentifier) {
                reply.yield(true)
            }
            reply.finish()
        }
        for await success in results where success { return }
        throw Self.couldNotReopen
    }

    static let couldNotReopen = Issue("Couldn’t confirm the app reopened. Check Applications.")
}
