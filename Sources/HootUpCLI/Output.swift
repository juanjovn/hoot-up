import Darwin
import Foundation
import HootUpKit

enum Terminal {
    /// Bundle names and feed text can contain escape sequences or newlines.
    static func clean(_ value: String) -> String {
        var output = ""
        for scalar in value.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: output.append("�")
            default: output.unicodeScalars.append(scalar)
            }
        }
        return output
    }

    static func diagnostic(_ message: String) {
        FileHandle.standardError.write(Data((clean(message) + "\n").utf8))
    }

    static func progress(_ app: LocalApp, _ step: String, json: Bool) {
        if !json && isatty(STDERR_FILENO) != 0 { diagnostic("  \(app.name)  ·  \(step)") }
    }

    static func json<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else {
            diagnostic("Couldn’t format JSON.")
            exit(1)
        }
        FileHandle.standardOutput.write(data + Data([10]))
    }

    static func message(_ error: Error) -> String {
        switch error {
        case is Issue, is Usage, is ReplacementDenied, is RecoveryRequired: return error.localizedDescription
        case is URLError: return "Couldn’t reach the update service."
        case is CancellationError: return "Cancelled."
        default: return "The operation failed. Check the app and try again."
        }
    }

    static func version() -> String {
        guard let binary = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return "development" }
        let contents = binary.deletingLastPathComponent().deletingLastPathComponent()
        guard contents.lastPathComponent == "Contents",
              let bundle = Bundle(url: contents.deletingLastPathComponent()),
              bundle.bundleIdentifier == "com.juanjovn.HootUp",
              let name = bundle.infoDictionary?["CFBundleShortVersionString"] as? String,
              let number = bundle.infoDictionary?["CFBundleVersion"] as? String else { return "development" }
        return "\(name) (build \(number))"
    }
}

struct AppRow: Encodable {
    enum Status: String, Encodable {
        case local, current, update, managed, advisory, recheck, failed, installed, verified, cancelled, omitted
    }
    enum Action: String, Encodable {
        case install, review, reopen, quitFirst, external, excluded, skipped, recovery, verify, unavailable
    }

    let name: String
    let bundleID: String
    let path: String
    let version: String
    let build: String
    let source: String
    let running: Bool
    var status: Status = .local
    var availableVersion: String?
    var availableBuild: String?
    var action: Action?
    var detail: String?
    var hint: String?
    var warning: String?
    var installedVersion: String?
    var installedBuild: String?

    init(_ app: LocalApp, running: Bool) {
        name = app.name
        bundleID = app.bundleID
        path = app.id
        version = app.version
        build = app.build
        source = app.source.rawValue
        self.running = running
    }

    init(_ item: Finding, command: Command, preferences: UpdatePreferences, running: Bool) {
        self.init(item.app, running: running)
        detail = item.detail
        switch item.status {
        case .managed: status = .managed
        case .current: status = .current
        case .advisory: status = .advisory
        case .failed: status = .failed
        case .recheck: status = .recheck
        case .update(let release):
            status = .update
            availableVersion = release.version
            availableBuild = release.build
            if let token = item.app.cask {
                hint = "brew upgrade --cask --greedy-auto-updates \(token)"
            } else if let xcode = release.xcodeOptions.first {
                hint = xcode.developerPage.absoluteString
            }
        }
        if preferences.recovery[path] != nil {
            action = .recovery
            detail = "Review the recovery copy in Hoot-Up → History"
        } else if item.release != nil {
            if preferences.isSkipped(item) && command.verb != .verify {
                action = .skipped
                detail = "Skipped in Hoot-Up"
            } else if !item.canInstall {
                action = .external
            } else if command.verb == .verify {
                action = .verify
            } else if preferences.excluded.contains(path) && (command.unattended || command.verb == .check) {
                action = .excluded
                detail = "Excluded from automatic updates"
            } else if !item.permitsAuto && command.unattended {
                action = .review
                detail = "Review this app individually"
            } else if running {
                action = command.reopen ? .reopen : .quitFirst
                detail = command.reopen ? "Quit, update & reopen" : "In use · quit first or use --reopen with the app name"
            } else if !item.permitsAuto || preferences.excluded.contains(path) {
                action = .review
                detail = "Requires review"
            } else {
                action = .install
            }
        }
    }

    func eligible(_ command: Command) -> Bool {
        switch action {
        case .install: true
        case .review: !command.unattended
        case .reopen: command.reopen && !command.unattended
        default: false
        }
    }

    var hasUpdate: Bool { availableVersion != nil && action != .skipped }
    var failed: Bool {
        status == .failed || status == .recheck || status == .omitted || status == .cancelled || action == .recovery
    }
    var line: String {
        let transition: String
        if let availableVersion {
            if availableVersion == version, let availableBuild {
                transition = "\(version) (build \(build) → \(availableBuild))"
            } else {
                transition = "\(version) → \(availableVersion)"
            }
        } else { transition = version }
        let state = detail ?? (running ? "Open" : "")
        return [name, transition, source, state, hint, warning].compactMap { $0 }
            .filter { !$0.isEmpty }.map(Terminal.clean).joined(separator: "  ·  ")
    }
}

struct Report: Encodable {
    let command: String
    let dryRun: Bool
    let previousVersionPolicy: PreviousVersionPolicy?
    var apps: [AppRow]
    struct Summary: Encodable {
        let total, updates, installed, verified, failed, warnings: Int
    }
    let summary: Summary

    init(_ command: Command, _ apps: [AppRow], policy: PreviousVersionPolicy? = nil) {
        self.command = command.verb.rawValue
        dryRun = command.dryRun
        previousVersionPolicy = command.verb == .update ? policy : nil
        self.apps = apps
        summary = Summary(total: apps.count, updates: apps.filter(\.hasUpdate).count,
                          installed: apps.filter { $0.status == .installed }.count,
                          verified: apps.filter { $0.status == .verified }.count,
                          failed: apps.filter(\.failed).count, warnings: apps.filter { $0.warning != nil }.count)
    }

    func printResult(_ options: Command) {
        if options.json { Terminal.json(self); return }
        if dryRun, let previousVersionPolicy { print(previousVersionPolicy.explanation) }
        for row in apps {
            if options.verb == .list {
                print(row.line)
                print("  " + Terminal.clean(row.path) + "  ·  " + Terminal.clean(row.bundleID))
            } else if options.verb == .verify || options.verb == .check && options.all ||
                        !options.names.isEmpty || row.failed || row.status == .advisory || row.hasUpdate {
                print(row.line)
            }
        }
        var counts = [summary.total == 1 ? "1 app" : "\(summary.total) apps"]
        if options.verb != .list {
            counts.append(summary.updates == 1 ? "1 update found" : "\(summary.updates) updates found")
            if options.verb == .update {
                if dryRun { counts.append("\(apps.filter { $0.eligible(options) }.count) eligible · dry run") }
                else { counts.append("\(summary.installed) installed") }
            }
            if options.verb == .verify { counts.append("\(summary.verified) verified") }
            if summary.failed > 0 { counts.append("\(summary.failed) incomplete") }
            if summary.warnings > 0 { counts.append(summary.warnings == 1 ? "1 warning" : "\(summary.warnings) warnings") }
        }
        print(counts.joined(separator: "  ·  "))
    }
}
