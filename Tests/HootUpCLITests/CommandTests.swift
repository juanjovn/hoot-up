import Foundation
import Testing
@testable import HootUpCLI
@testable import HootUpKit

private func sample(_ name: String = "Little Owl", prefix: String = "/Applications",
                    id: String = "org.example.editor", to: String = "1.1", automatic: Bool = true,
                    handoff: Bool = false) -> Finding {
    let app = LocalApp(url: URL(fileURLWithPath: "\(prefix)/\(name).app"), bundleID: id, name: name,
                       version: "1.0", build: "1", source: .sparkle, cask: nil,
                       feed: URL(string: "https://example.org/feed?token=secret-test-fixture"),
                       key: nil, allowsAuto: automatic, signedFeed: false, bindFeed: false,
                       wrapped: false, minimumOS: nil, executable: name)
    let package = PackageFile(url: URL(string: "https://example.org/app.zip?private=not-for-output")!,
                              proof: .sha256("fixture"), kind: .zip, size: 100)
    let release = Release(version: to, build: "2", notes: nil, file: handoff ? nil : package)
    return Finding(app: app, status: .update(release))
}

private func withDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
    let name = "HootUpCLI-Tests-" + UUID().uuidString
    let prefs = UserDefaults(suiteName: name)!
    defer { prefs.removePersistentDomain(forName: name) }
    try body(prefs)
}

@Test func helpAndVersionAreReadOnlyAndCommandsAreExplicit() throws {
    #expect(try Command([]).verb == .help)
    #expect(try Command(["update", "-h"]).verb == .help)
    #expect(try Command(["--version", "--json"]).json)
    let check = try Command(["check", "Little Owl", "--exit-code", "--previews", "--json"])
    #expect(check.json && check.previews && check.exitCode && !check.unattended)
    let update = try Command(["update", "--jobs", "2", "--all", "--dry-run", "--json"])
    #expect(update.dryRun && update.unattended && update.jobs == 2 && update.names.isEmpty)
    let named = try Command(["update", "--reopen", "--", "-a"])
    #expect(named.names == ["-a"] && named.reopen && !named.unattended)
}

@Test func malformedOrUnattendedQuitRequestsAreRejected() {
    for args in [["not-a-command"], ["update"], ["verify"], ["verify", "--all"], ["list", "--yes"],
                 ["update", "--all", "Editor"], ["update", "--all", "--reopen"],
                 ["update", "Editor", "--reopen", "--yes"], ["update", "Editor", "--reopen", "-y"],
                 ["update", "Editor", "--json"], ["update", "Editor", "--jobs", "0"],
                 ["update", "--all", "--jobs", "4"], ["update", "--jobs"], ["check", "--reopen"],
                 ["update", "--yes"], ["list", ""], ["check", "--json", "--json"], ["--version", "abc"]] {
        #expect(throws: Usage.self) { _ = try Command(args) }
    }
}

@Test func exactUniqueSelectorsOnlyAndNoDoubleUpdates() throws {
    let app = sample().app
    let other = sample(prefix: "/Users/example/Applications").app
    let args = try Command(["update", "little OWL.app", app.bundleID, app.id])
    #expect(try args.selecting([app]) == [app])
    #expect(throws: Usage.self) { try args.selecting([app, other]) }
    #expect(throws: Usage.self) { try Command(["update", "Little"]).selecting([app]) }
    #expect(throws: Usage.self) { try Command(["update", "Little Owl", "Missing"]).selecting([app]) }
    #expect(try Command(["update", other.id]).selecting([app, other]) == [other])
}

@Test func updatePolicyRespectsRunningStateMajorVersionsAndExclusions() throws {
    try withDefaults { prefs in
        let regular = try Command(["update", "Little Owl"])
        let reopen = try Command(["update", "Little Owl", "--reopen"])
        let item = sample()
        func row(_ item: Finding, _ command: Command, running: Bool = false) -> AppRow {
            AppRow(item, command: command, preferences: UpdatePreferences(prefs), running: running)
        }
        #expect(row(item, regular).eligible(regular))
        #expect(!row(item, regular, running: true).eligible(regular))
        #expect(row(item, reopen, running: true).action == .reopen)
        #expect(row(item, reopen).action == .install)
        #expect(!row(sample(handoff: true), reopen, running: true).eligible(reopen))
        #expect(row(sample(to: "2.0"), regular).action == .review)
        for command in [try Command(["update", "--all"]), try Command(["update", "Little Owl", "--yes"])] {
            #expect(row(item, command).eligible(command))
            #expect(!row(item, command, running: true).eligible(command))
            #expect(!row(sample(to: "2.0"), command).eligible(command))
            #expect(!row(sample(automatic: false), command).eligible(command))
            prefs.set([item.id], forKey: "excluded")
            #expect(!row(item, command).eligible(command))
            #expect(row(item, regular).action == .review)
            prefs.removeObject(forKey: "excluded")
        }
        prefs.set([item.id: ["1.1:2"]], forKey: "skipped")
        #expect(!row(item, reopen, running: true).eligible(reopen))
        prefs.set([item.id: "old-backup"], forKey: "recovery")
        #expect(row(item, regular).action == .recovery)
    }
}

@Test @MainActor func skippedVersionsDoNotTriggerScriptAlertsAndPartialResultsFail() throws {
    try withDefaults { prefs in
        let check = try Command(["check", "--exit-code"])
        let all = try Command(["update", "--all", "--yes"])
        let one = try Command(["update", "Little Owl", "--yes"])
        let handoff = sample(handoff: true)
        func report(_ item: Finding) -> AppRow {
            AppRow(item, command: check, preferences: UpdatePreferences(prefs), running: false)
        }
        var row = report(handoff)
        #expect(Session.exitCode(check, rows: [row]) == 3)
        #expect(Session.exitCode(all, rows: [row]) == 0)
        #expect(Session.exitCode(one, rows: [row]) == 4)
        prefs.set([handoff.id: "1.1:2"], forKey: "skipped")
        row = report(handoff)
        #expect(row.action == .skipped && !row.hasUpdate)
        #expect(Report(check, [row]).summary.updates == 0)
        #expect(Session.exitCode(check, rows: [row]) == 0)
        row.status = .omitted
        #expect(Session.exitCode(all, rows: [row]) == 1)
        #expect(Report(all, [row]).summary.failed == 1)
        row.status = .failed
        #expect(Session.exitCode(check, rows: [row]) == 1)
        row.status = .installed
        row.warning = "Reopen failed"
        #expect(Session.exitCode(one, rows: [row]) == 1)
    }
}

@Test func outputContainsNoTerminalControlsOrFeedCredentials() throws {
    try withDefaults { prefs in
        let item = sample("Editor\u{1b}[2J\n\u{009b}\u{202e}new")
        let check = try Command(["check", "--json"])
        let row = AppRow(item, command: check, preferences: UpdatePreferences(prefs), running: false)
        #expect(!row.line.contains("\n"))
        #expect(!row.line.contains("\u{1b}"))
        #expect(!row.line.contains("\u{009b}"))
        #expect(!row.line.contains("\u{202e}"))
        let json = try JSONEncoder().encode(Report(check, [row]))
        let value = String(decoding: json, as: UTF8.self)
        #expect(!value.contains("secret-test-fixture") && !value.contains("not-for-output"))
        #expect(try JSONSerialization.jsonObject(with: json) is [String: Any])
        #expect(!Terminal.message(URLError(.timedOut, userInfo: [NSURLErrorFailingURLStringErrorKey: "private"])).contains("private"))
    }
}

@Test func updateReportsExposeThePlannedPolicyWithoutChangingCheckOutput() throws {
    let command = try Command(["update", "--all", "--dry-run", "--json"])
    let report = Report(command, [], policy: .discard)
    let encoded = try JSONEncoder().encode(report)
    let json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(json["previousVersionPolicy"] as? String == "discard")
    let check = try Command(["check", "--json"])
    #expect(Report(check, [], policy: .discard).previousVersionPolicy == nil)
}
