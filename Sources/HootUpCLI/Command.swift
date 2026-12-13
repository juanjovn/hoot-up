import Foundation
import HootUpKit

struct Usage: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Command {
    enum Verb: String { case help, version, list, check, verify, update }
    let verb: Verb
    var names: [String] = []
    var all = false
    var json = false
    var previews = false
    var exitCode = false
    var dryRun = false
    var yes = false
    var reopen = false
    var jobs = UpdateBatch.maximum
    var unattended: Bool { all || yes }

    static let help = """
    Hoot-Up  •  Mac app updates from your terminal

    Usage
      hoot-up list [APP …] [--json]
      hoot-up check [APP …] [--all] [--previews] [--exit-code] [--json]
      hoot-up verify APP … [--json]
      hoot-up update (APP … | --all) [--dry-run] [--jobs 1–3] [--yes | --reopen] [--json]
      hoot-up --version | --help

    Examples
      hoot-up list
      hoot-up check "Google Chrome" --json
      hoot-up update --all --dry-run
      hoot-up update "My Editor" --reopen

    APP matches an exact name, bundle ID or absolute path from list. Use -- before
    names beginning with a dash. Quote names containing spaces.

    list     Show local installations without network requests.
    check    Show updates and check failures. --all adds all results. --previews
             includes Xcode betas and RCs. --exit-code returns 3 for updates.
    verify   Download and test a supported update on a disposable copy.
    update   Review and confirm before installing. --dry-run only checks metadata.
             --all and --yes install eligible closed apps only. --yes skips the
             prompt. --reopen asks named open apps to quit after verification
             and reopens them. It requires confirmation, even in scripts.
             --jobs limits parallel preparation (default 3). Replacements run
             one at a time. For JSON updates, use --yes or --dry-run.

    Exit codes
      0 success   1 failed or incomplete   2 usage or selection   3 updates found
      4 requested update unavailable or blocked   130 cancelled
    """

    init(_ args: [String]) throws {
        guard let first = args.first else { verb = .help; return }
        switch first {
        case "--help", "-h": verb = .help
        case "--version", "-V": verb = .version
        default:
            guard let parsed = Verb(rawValue: first) else { throw Usage("Unknown command. Run hoot-up --help.") }
            if args.count == 2, ["-h", "--help"].contains(args[1]) { verb = .help; return }
            verb = parsed
        }
        var arguments = args.dropFirst().makeIterator()
        var positional = false
        var flags = Set<String>()
        while let argument = arguments.next() {
            if argument == "--", !positional { positional = true; continue }
            if positional || !argument.hasPrefix("-") {
                guard !argument.isEmpty else { throw Usage("App names cannot be empty.") }
                names.append(argument)
                continue
            }
            guard flags.insert(argument).inserted else { throw Usage("Repeated option \(argument).") }
            switch argument {
            case "--json" where verb != .help: json = true
            case "--all" where verb == .check || verb == .update: all = true
            case "--previews" where verb == .check: previews = true
            case "--exit-code" where verb == .check: exitCode = true
            case "--dry-run" where verb == .update: dryRun = true
            case "--yes" where verb == .update, "-y" where verb == .update: yes = true
            case "--reopen" where verb == .update: reopen = true
            case "--jobs" where verb == .update:
                guard let arg = arguments.next(), let n = Int(arg), (1...UpdateBatch.maximum).contains(n) else {
                    throw Usage("--jobs must be between 1 and \(UpdateBatch.maximum).")
                }
                jobs = n
            default: throw Usage("Unknown option \(argument) for \(verb.rawValue). Run hoot-up --help.")
            }
        }
        switch verb {
        case .version, .help:
            guard names.isEmpty else { throw Usage("Unexpected arguments. Run hoot-up --help.") }
        case .update:
            guard all == names.isEmpty else { throw Usage("Specify app names or --all, never both.") }
            guard !reopen || !unattended else { throw Usage("--reopen needs named apps and a confirmation. Omit --all and --yes.") }
            guard !json || yes || dryRun else { throw Usage("Use --yes or --dry-run for JSON updates.") }
        case .verify:
            guard !names.isEmpty else { throw Usage("Specify at least one app to verify.") }
        case .list, .check: break
        }
    }

    func selecting(_ apps: [LocalApp]) throws -> [LocalApp] {
        if names.isEmpty { return apps }
        var seen = Set<String>()
        var selected = [LocalApp]()
        for name in names {
            let matches = apps.filter { app in
                if name.hasPrefix("/") { return app.id == name }
                return [app.name, app.url.lastPathComponent, app.bundleID].contains {
                    $0.caseInsensitiveCompare(name) == .orderedSame
                }
            }
            guard let app = matches.first else { throw Usage("No app matches “\(name)”. See hoot-up list.") }
            guard matches.count == 1 else {
                throw Usage("More than one app matches “\(name)”. Use an absolute path from hoot-up list.")
            }
            if seen.insert(app.id).inserted { selected.append(app) }
        }
        return selected
    }
}
