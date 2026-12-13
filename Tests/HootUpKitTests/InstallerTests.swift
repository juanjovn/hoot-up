import Foundation
import Testing
@testable import HootUpKit

private var files: FileManager { .default }

private func fixture(_ root: URL, name: String, version: String, build: String) throws -> LocalApp {
    let url = root.appendingPathComponent(name + ".app")
    let contents = url.appendingPathComponent("Contents")
    try files.createDirectory(at: contents, withIntermediateDirectories: true)
    let info = ["CFBundleIdentifier": "example.test", "CFBundleShortVersionString": version, "CFBundleVersion": build]
    try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
    return try #require(Inventory.inspect(url))
}

@Test func stagedVersionMustMatchTheReviewedRelease() throws {
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let old = try fixture(root, name: "Old", version: "1.1", build: "1.1")
    let next = try fixture(root, name: "Next", version: "1.2", build: "1.2")
    let major = try fixture(root, name: "Major", version: "2.0", build: "1.2")
    let stale = try fixture(root, name: "Stale", version: "1.0", build: "1.2")
    var release = Release(version: "1.2", build: "1.2", notes: nil, file: nil)
    try Installer.verifyVersions(next, app: old, release: release)
    #expect(throws: HootUpKit.Issue.self) { try Installer.verifyVersions(major, app: old, release: release) }
    release.manualOnly = true
    #expect(throws: HootUpKit.Issue.self) { try Installer.verifyVersions(major, app: old, release: release) }
    #expect(throws: HootUpKit.Issue.self) { try Installer.verifyVersions(stale, app: old, release: release) }
    #expect(throws: HootUpKit.Issue.self) { try Installer.verifyVersions(next, app: next, release: release) }
    release.usesBuildAsVersion = true
    #expect(throws: HootUpKit.Issue.self) { try Installer.verifyVersions(major, app: old, release: release) }
    #expect(throws: HootUpKit.Issue.self) { try Installer.verifyVersions(next, app: old, release: release) }
}

@Test func stagedFilesRejectInternalLinksButAllowSystemTemporaryAliases() throws {
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let bundle = try fixture(root, name: "Real", version: "1", build: "1").url
    #expect(Installer.realFile(["Contents", "Info.plist"], in: bundle))
    try files.createSymbolicLink(at: bundle.appendingPathComponent("Alias"), withDestinationURL: bundle.appendingPathComponent("Contents"))
    #expect(!Installer.realFile(["Alias", "Info.plist"], in: bundle))
}

@Test func nativeArchitectureCheckDoesNotNeedDeveloperTools() throws {
    #expect(Installer.supportsHost(URL(fileURLWithPath: "/usr/bin/codesign")))
    let file = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: file) }
    try Data("plain text".utf8).write(to: file)
    #expect(!Installer.supportsHost(file))
}

@Test func failedBackupCleanupKeepsTheOriginalAndCommitsTheUpdate() throws {
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let old = try fixture(root, name: "Old", version: "1", build: "1")
    let next = try fixture(root, name: "New", version: "2", build: "2")
    let backups = root.appendingPathComponent("Backups")
    var confirmed = [URL]()
    try Installer.commit(next.url, to: old.url, backups: backups, recheck: {}, confirm: { url in
        confirmed.append(url)
        #expect(Inventory.inspect(url)?.version == "2")
    }, trash: { _ in
        throw HootUpKit.Issue("Trash unavailable")
    })
    #expect(Inventory.inspect(old.url)?.version == "2")
    let folder = try #require(Inventory.contents(backups).first)
    let backup = folder.appendingPathComponent("Old.app")
    #expect(confirmed.map { $0.resolvingSymlinksInPath().path } ==
            [backup, old.url].map { $0.resolvingSymlinksInPath().path })
    #expect(Inventory.inspect(backup)?.version == "1")
}

@Test func lastMinuteFailureLeavesTheOriginalInPlace() throws {
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let old = try fixture(root, name: "Old", version: "1", build: "1")
    let next = try fixture(root, name: "New", version: "2", build: "2")
    let backups = root.appendingPathComponent("Backups")
    #expect(throws: HootUpKit.Issue.self) {
        try Installer.commit(next.url, to: old.url, backups: backups, recheck: {
            throw HootUpKit.Issue("App reopened")
        }, confirm: { _ in }, trash: { _ in Testing.Issue.record("Unexpected trash operation") })
    }
    #expect(Inventory.inspect(old.url)?.version == "1")
    #expect(Inventory.contents(backups).isEmpty)
}

@Test func relocatedCandidateMustStillVerifyBeforeExchange() throws {
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let old = try fixture(root, name: "Old", version: "1", build: "1")
    let next = try fixture(root, name: "New", version: "2", build: "2")
    let backups = root.appendingPathComponent("Backups")
    #expect(throws: HootUpKit.Issue.self) {
        try Installer.commit(next.url, to: old.url, backups: backups, recheck: {}, confirm: { _ in
            throw HootUpKit.Issue("Candidate could not be verified")
        }, trash: { _ in Testing.Issue.record("Unexpected trash operation") })
    }
    #expect(Inventory.inspect(old.url)?.version == "1")
    #expect(Inventory.contents(backups).isEmpty)
}

@Test func unconfirmedExchangeKeepsBothCopies() throws {
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let old = try fixture(root, name: "Old", version: "1", build: "1")
    let next = try fixture(root, name: "New", version: "2", build: "2")
    let backups = root.appendingPathComponent("Backups")
    #expect(throws: RecoveryRequired.self) {
        try Installer.commit(next.url, to: old.url, backups: backups, recheck: {}, confirm: { url in
            if url.path == old.url.path { throw HootUpKit.Issue("Destination unverifiable") }
        }, trash: { _ in Testing.Issue.record("Unexpected trash operation") })
    }
    #expect(Inventory.inspect(old.url)?.version == "2")
    let folder = try #require(Inventory.contents(backups).first)
    #expect(Inventory.inspect(folder.appendingPathComponent("Old.app"))?.version == "1")
}

@Test func replacementIdentityMustSurviveTheFinalRecheck() throws {
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let old = try fixture(root, name: "Old", version: "1", build: "1")
    let next = try fixture(root, name: "New", version: "2", build: "2")
    let backups = root.appendingPathComponent("Backups")
    #expect(throws: HootUpKit.Issue.self) {
        try Installer.commit(next.url, to: old.url, backups: backups, recheck: {
            let folder = try #require(Inventory.contents(backups).first)
            let staged = folder.appendingPathComponent("Old.app")
            try files.moveItem(at: staged, to: next.url)
            try files.copyItem(at: next.url, to: staged)
        }, confirm: { _ in }, trash: { _ in Testing.Issue.record("Unexpected trash operation") })
    }
    #expect(Inventory.inspect(old.url)?.version == "1")
}

@Test func extractionSpaceBudgetKeepsAReserveAndLimitsDiskGrowth() throws {
    try Installer.checkSpace(available: 1_000_000_000, required: 100_000_000)
    try Installer.checkSpace(available: 2_000_000_000, initial: 5_000_000_000)
    #expect(throws: HootUpKit.Issue.self) { try Installer.checkSpace(available: 100_000_000) }
    #expect(throws: HootUpKit.Issue.self) {
        try Installer.checkSpace(available: 1_000_000_000, required: 700_000_000)
    }
    #expect(throws: HootUpKit.Issue.self) {
        try Installer.checkSpace(available: 2_000_000_000, initial: 11_000_000_000)
    }
}

@Test func downloadReservesSpaceEvenWithoutAnAdvertisedSize() throws {
    #expect(try Installer.downloadBudget(available: 600_000_000, declaredSize: nil) == 88_000_000)
    #expect(try Installer.downloadBudget(available: 10_000_000_000, declaredSize: nil) == HTTPS.maxArchiveSize)
    #expect(throws: HootUpKit.Issue.self) {
        try Installer.downloadBudget(available: 600_000_000, declaredSize: 88_000_001)
    }
    #expect(throws: HootUpKit.Issue.self) {
        try Installer.downloadBudget(available: 512_000_000, declaredSize: nil)
    }
}
