import Darwin
import Dispatch
import Foundation
import HootUpKit

@main enum HootUpCLI {
    @MainActor static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let task = Task { @MainActor () -> Int32 in
            do {
                let command = try Command(args)
                switch command.verb {
                case .help: print(Command.help)
                case .version:
                    if command.json { Terminal.json(["version": Terminal.version()]) }
                    else { print("Hoot-Up " + Terminal.clean(Terminal.version())) }
                default:
                    guard let prefs = UserDefaults(suiteName: "com.juanjovn.HootUp") else {
                        throw Issue("Couldn’t load Hoot-Up preferences.")
                    }
                    return try await Session(command, prefs: prefs).run()
                }
                return 0
            } catch {
                let code: Int32 = Task.isCancelled || error is CancellationError ? 130 : error is Usage ? 2 : 1
                let message = code == 130 ? "Cancelled." : Terminal.message(error)
                if args.prefix(while: { $0 != "--" }).contains("--json") { Terminal.json(["error": message]) }
                else { Terminal.diagnostic("hoot-up: " + message) }
                return code
            }
        }
        // Give an exchange already in progress time to finish or roll back.
        let signals = [SIGINT, SIGTERM].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { task.cancel() }
            source.resume()
            return source
        }
        let code = await task.value
        for source in signals { source.cancel() }
        exit(code)
    }
}

@MainActor final class Session {
    let command: Command
    let prefs: UserDefaults
    private var rows: [AppRow] = []

    init(_ command: Command, prefs: UserDefaults) {
        self.command = command
        self.prefs = prefs
    }

    func run() async throws -> Int32 {
        guard getuid() != 0, getuid() == geteuid() else {
            throw Issue("Run hoot-up as your regular user, without sudo.")
        }
        let inventory = await Task.detached { Inventory.apps() }.value
        let selected = try command.selecting(inventory)
        try Task.checkCancellation()
        if command.verb == .list {
            rows = selected.map { AppRow($0, running: $0.isRunning) }
            return finish()
        }

        let preferences = UpdatePreferences(prefs)
        let checked = Date()
        let items = await HootUpKit.Scanner.scan(selected, in: inventory,
                                                includeXcodePreviews: command.previews || preferences.includePreviews)
        try Task.checkCancellation()
        rows = items.map { AppRow($0, command: command, preferences: preferences, running: $0.app.isRunning) }
        switch command.verb {
        case .check: break
        case .verify: try await verify(items)
        case .update:
            let plans = prepare(items, checked: checked)
            if !command.dryRun && !plans.isEmpty {
                let policy = preferences.previousVersions
                if !command.yes { try await confirm(plans, policy: policy) }
                try Task.checkCancellation()
                try await install(plans, policy: policy)
            }
        default: break
        }
        return finish(policy: preferences.previousVersions)
    }

    private func finish(policy: PreviousVersionPolicy? = nil) -> Int32 {
        let report = Report(command, rows, policy: policy)
        report.printResult(command)
        if Task.isCancelled { return 130 }
        return Self.exitCode(command, rows: rows)
    }

    static func exitCode(_ command: Command, rows: [AppRow]) -> Int32 {
        if rows.contains(where: { $0.failed || $0.warning != nil }) { return 1 }
        switch command.verb {
        case .check:
            if command.exitCode && rows.contains(where: \.hasUpdate) { return 3 }
        case .verify:
            if rows.contains(where: { $0.status != .verified }) { return 4 }
        case .update where !command.all:
            for row in rows where row.status != .installed && row.status != .current {
                if command.dryRun && row.eligible(command) { continue }
                return 4
            }
        default: break
        }
        return 0
    }

    private func verify(_ items: [Finding]) async throws {
        let json = command.json
        for (index, item) in items.enumerated() where rows[index].action == .verify {
            try Task.checkCancellation()
            do {
                try await Installer.verify(item) { Terminal.progress(item.app, $0, json: json) }
                rows[index].status = .verified
                rows[index].detail = "Verified on a disposable copy"
            } catch {
                try Task.checkCancellation()
                rows[index].status = .failed
                rows[index].detail = Terminal.message(error)
            }
        }
    }

    private func prepare(_ items: [Finding], checked: Date) -> [InstallPlan] {
        var plans = [InstallPlan]()
        for (index, item) in items.enumerated() where rows[index].eligible(command) {
            let reopen = rows[index].action == .reopen ? ReopenRequest.capture(item) : nil
            if rows[index].action == .reopen && reopen == nil {
                rows[index].action = .unavailable
                rows[index].detail = "Can’t safely quit this copy. Quit it yourself and try again."
                continue
            }
            plans.append(InstallPlan(item, checked: command.unattended ? checked : nil, reopen: reopen))
        }
        return plans
    }

    private func confirm(_ plans: [InstallPlan], policy: PreviousVersionPolicy) async throws {
        guard isatty(STDIN_FILENO) != 0, isatty(STDERR_FILENO) != 0 else {
            throw Usage("Confirmation requires a terminal. Use --dry-run to preview or --yes for eligible closed apps.")
        }
        let reopening = plans.contains { $0.reopen != nil }
        Terminal.diagnostic(plans.count == 1 ? "Review 1 update" : "Review \(plans.count) updates")
        for plan in plans {
            if let row = rows.first(where: { $0.path == plan.item.id }) {
                Terminal.diagnostic("  " + row.line)
                Terminal.diagnostic("    " + row.path)
            }
        }
        if reopening {
            Terminal.diagnostic("Save your work first. Selected open apps will be asked to quit after verification.")
            Terminal.diagnostic("Hoot-Up reopens them without forcing a quit. Unsaved windows may not return.")
        }
        Terminal.diagnostic(policy.explanation)
        let prompt = reopening ? "Quit, update and reopen selected apps?" : "Install selected updates?"
        FileHandle.standardError.write(Data((prompt + " [y/N] ").utf8))
        var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        while poll(&descriptor, 1, 0) == 0 { try await Task.sleep(for: .milliseconds(100)) }
        try Task.checkCancellation()
        guard descriptor.revents & Int16(POLLIN) != 0, let answer = readLine()?.lowercased(),
              answer == "y" || answer == "yes" else { throw CancellationError() }
    }

    private func install(_ plans: [InstallPlan], policy: PreviousVersionPolicy) async throws {
        let lock = try UpdateLock.acquire()
        defer { prefs.synchronize(); withExtendedLifetime(lock) {} }
        let json = command.json
        await UpdateBatch.run(plans, lock: lock, policy: policy, jobs: command.jobs, approve: { [self] plan in
            let options = UpdatePreferences(prefs)
            let item = plan.item
            guard !Task.isCancelled, options.previousVersions == policy, options.recovery[item.id] == nil, !options.isSkipped(item),
                  item.canInstall, plan.reopen != nil || !item.app.isRunning else { return false }
            return !command.unattended || (item.permitsAuto && !options.excluded.contains(item.id) &&
                                           Finding.isFreshForScheduling(plan.checked))
        }, progress: { item, stage in
            Terminal.progress(item.app, stage, json: json)
        }, completed: { [self] item, outcome in
            guard let index = rows.firstIndex(where: { $0.path == item.id }) else { return }
            switch outcome {
            case .installed(let result):
                let next = item.afterUpdate()
                if next.status == .current || next.needsCheck {
                    rows[index].status = .installed
                    rows[index].installedVersion = next.app.version
                    rows[index].installedBuild = next.app.build
                    rows[index].detail = next.needsCheck ? next.detail : "Installed"
                    if result.needsAttention { rows[index].warning = result.note }
                    let note = UpdateEvent.detail(item, after: next, installation: result)
                    UpdateEvent.record(item, note, success: true, in: prefs)
                } else { fail(item, at: index, reason: next.detail) }
            case .failed(let error):
                if let problem = error as? RecoveryRequired { UpdatePreferences.hold(item, problem, in: prefs) }
                fail(item, at: index, reason: Terminal.message(error))
            case .omitted:
                rows[index].status = .omitted
                rows[index].action = .unavailable
                rows[index].detail = "Skipped because the app or update choices changed"
            case .cancelled:
                rows[index].status = .cancelled
                rows[index].detail = "Cancelled"
            }
        })
    }

    private func fail(_ item: Finding, at index: Int, reason: String) {
        rows[index].status = .failed
        rows[index].detail = reason
        UpdateEvent.record(item, reason, success: false, in: prefs)
    }
}
