import Foundation
import Testing
@testable import HootUpKit

private struct ArchiveFixture {
    let root: URL
    let store: VersionStore
    let now = Date(timeIntervalSinceReferenceDate: 700_000_000)
    let files = FileManager.default

    init() throws {
        root = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        store = VersionStore(base: root.appendingPathComponent("Hoot-Up"))
        try files.createDirectory(at: root, withIntermediateDirectories: false)
    }

    func directory(_ saved: SavedVersion) -> URL {
        store.base.appendingPathComponent("Versions.noindex").appendingPathComponent(saved.id.uuidString)
    }

    func insert(_ name: String = "Sample", age: Double = 0, buildOnly: Bool = false) throws -> SavedVersion {
        let id = UUID()
        let folder = root.appendingPathComponent(id.uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let archive = VersionStore.archive(in: folder)
        try Data("Sample payload".utf8).write(to: archive)
        let fingerprint = try VersionStore.fingerprint(archive)
        let saved = SavedVersion(id: id, savedAt: now.addingTimeInterval(-age), path: "/Applications/\(name).app",
                                 bundleID: "test.sample", version: "1.1", build: "10",
                                 installedVersion: buildOnly ? "1.1" : "1.2", installedBuild: "11", installedInode: 123,
                                 team: "EXAMPLE", previousHash: Data([1]), installedHash: Data([2]),
                                 releaseVersion: buildOnly ? "1.1" : "1.2", releaseBuild: "11",
                                 size: fingerprint.size, digest: fingerprint.digest)
        try store.publish(saved, staged: folder)
        return saved
    }

    func cleanup() { try? files.removeItem(at: root) }
}

@Test func archiveRetentionOnlyPrunesKnownPreviousVersions() throws {
    let fixture = try ArchiveFixture()
    defer { fixture.cleanup() }
    let old = try fixture.insert(age: 30)
    let other = try fixture.insert("Second", age: 20)
    let newest = try fixture.insert()
    let future = try fixture.insert(age: -8 * 86400)
    let emergency = try fixture.store.backups().appendingPathComponent(UUID().uuidString)
    try fixture.files.createDirectory(at: emergency.appendingPathComponent("Sample.app"), withIntermediateDirectories: true)
    let extra = fixture.directory(old).appendingPathComponent("personal.txt")
    try Data("keep".utf8).write(to: extra)
    #expect(fixture.store.list(now: fixture.now) == [newest, other])
    #expect(throws: HootUpKit.Issue.self) { try fixture.store.validate(old, now: fixture.now) }
    #expect(fixture.store.list(now: fixture.now, prune: true) == [newest, other])
    #expect(!fixture.files.fileExists(atPath: VersionStore.archive(in: fixture.directory(old)).path))
    #expect(try Data(contentsOf: extra) == Data("keep".utf8))
    #expect(fixture.store.list(now: newest.expires.addingTimeInterval(-1), prune: true) == [newest])
    #expect(throws: HootUpKit.Issue.self) { try fixture.store.validate(newest, now: newest.expires) }
    #expect(fixture.store.list(now: newest.expires, prune: true).isEmpty)
    #expect(!fixture.files.fileExists(atPath: fixture.directory(newest).path))
    #expect(fixture.files.fileExists(atPath: fixture.directory(future).path))
    #expect(fixture.files.fileExists(atPath: emergency.path))
}

@Test func restoreAuthenticatesAnIndependentArchiveSnapshot() throws {
    let fixture = try ArchiveFixture()
    defer { fixture.cleanup() }
    let saved = try fixture.insert()
    let archive = VersionStore.archive(in: fixture.directory(saved))
    let copy = fixture.root.appendingPathComponent("copy.zip")
    try fixture.store.snapshot(saved, to: copy, now: fixture.now)
    try Data("Edited payload".utf8).write(to: archive)
    #expect(try Data(contentsOf: copy) == Data("Sample payload".utf8))
    #expect(throws: HootUpKit.Issue.self) {
        try fixture.store.snapshot(saved, to: fixture.root.appendingPathComponent("again.zip"), now: fixture.now)
    }
    #expect(throws: HootUpKit.Issue.self) { try fixture.store.validate(saved, now: fixture.now.addingTimeInterval(-1)) }
    try Data("{}".utf8).write(to: fixture.directory(saved).appendingPathComponent("Version.json"))
    #expect(fixture.store.list(now: saved.expires, prune: true).isEmpty)
    #expect(fixture.files.fileExists(atPath: archive.path))
}

@Test func archiveCleanupRefusesLinksAndUnrelatedDirectories() throws {
    let f = try ArchiveFixture()
    defer { f.cleanup() }
    let saved = try f.insert()
    let folder = f.directory(saved)
    let outside = f.root.appendingPathComponent("outside", isDirectory: true)
    try f.files.moveItem(at: folder, to: outside)
    try f.files.createSymbolicLink(at: folder, withDestinationURL: outside)
    #expect(f.store.list(now: f.now).isEmpty)
    f.store.remove(saved)
    #expect(f.files.fileExists(atPath: VersionStore.archive(in: outside).path))
    try f.files.removeItem(at: folder)
    try f.files.moveItem(at: outside, to: folder)
    let archive = VersionStore.archive(in: folder)
    let other = f.root.appendingPathComponent("other.zip")
    try f.files.moveItem(at: archive, to: other)
    try f.files.createSymbolicLink(at: archive, withDestinationURL: other)
    #expect(f.store.list(now: f.now).isEmpty)
    f.store.remove(saved)
    #expect(try f.files.destinationOfSymbolicLink(atPath: archive.path) == other.path)
    #expect(try Data(contentsOf: other) == Data("Sample payload".utf8))
    #expect(f.store.emergencyFolder("../../Applications") == nil)
    try f.files.createSymbolicLink(at: f.store.base.appendingPathComponent("Backups"), withDestinationURL: f.root)
    #expect(throws: HootUpKit.Issue.self) { try f.store.backups() }
}

@Test func retirementPreservesCopiesOnErrorsOrCancellation() throws {
    let f = try ArchiveFixture()
    defer { f.cleanup() }
    let saved = try f.insert()
    let folder = try f.store.backups().appendingPathComponent(UUID().uuidString)
    let backup = folder.appendingPathComponent("Demo.app")
    try f.files.createDirectory(at: backup, withIntermediateDirectories: true)
    var calls = 0
    var checks = 0
    #expect(throws: RecoveryRequired.self) {
        try Installer.retire(backup, save: { throw HootUpKit.Issue("No space") }, confirm: {
            checks += 1
            if checks == 2 { throw HootUpKit.Issue("Changed during archiving") }
        }, trash: { _ in calls += 1 })
    }
    #expect(calls == 0 && f.files.fileExists(atPath: backup.path))
    let fallback = try Installer.retire(backup, save: { throw CancellationError() }, confirm: {}, trash: { _ in calls += 1 })
    #expect(fallback == .archiveUnavailable && calls == 1)
    let off = try Installer.retire(backup, save: nil, confirm: {}, trash: { _ in calls += 1 })
    #expect(off == .trashed && calls == 2)
    let result = try Installer.retire(backup, save: { saved }, confirm: {}, trash: { _ in calls += 1 })
    #expect(result == .archived(saved) && calls == 2)
    #expect(!f.files.fileExists(atPath: folder.path))
}

@Test func restoreRequiresTheExactPairAndSupportsBuildOnlyChanges() throws {
    let f = try ArchiveFixture()
    defer { f.cleanup() }
    let saved = try f.insert(buildOnly: true)
    func app(_ build: String, path: String = saved.path, source: Source = .sparkle) -> LocalApp {
        LocalApp(url: URL(fileURLWithPath: path), bundleID: "test.sample", name: "Sample", version: "1.1", build: build,
                 source: source, cask: nil, feed: nil, key: nil, allowsAuto: true, signedFeed: false, bindFeed: false,
                 wrapped: false, minimumOS: nil, executable: "Sample", installationID: 123)
    }
    try saved.verifyPair(app("10"), current: app("11"))
    var differentCopy = app("11")
    differentCopy.installationID = 124
    #expect(!saved.matches(differentCopy))
    #expect(saved.label == "Build 10" && saved.installedLabel == "Build 11")
    #expect(saved.releaseKey == "1.1:11")
    for current in [app("12"), app("11", path: "/Applications/Alias.app"), app("11", source: .brew),
                     app("11", source: .store), app("11", source: .system)] {
        #expect(throws: HootUpKit.Issue.self) { try saved.verifyPair(app("10"), current: current) }
    }
    #expect(throws: HootUpKit.Issue.self) { try saved.verifyPair(app("9"), current: app("11")) }
}

@Test func deleteOnlyTheConfirmedVersionsAndNeverRecoveryFolders() throws {
    let f = try ArchiveFixture()
    defer { f.cleanup() }
    let first = try f.insert("One", age: 10)
    let second = try f.insert("Two", age: 5)
    let extra = f.directory(first).appendingPathComponent("keep.txt")
    try Data("keep".utf8).write(to: extra)
    let recovery = try f.store.backups().appendingPathComponent(first.id.uuidString)
    try f.files.createDirectory(at: recovery, withIntermediateDirectories: false)
    let rescued = recovery.appendingPathComponent("Previous.zip")
    try Data("rescue".utf8).write(to: rescued)
    let single = try f.store.delete([first], now: f.now)
    #expect(single.removed == [first])
    #expect(single.remaining == [second])
    #expect(try Data(contentsOf: extra) == Data("keep".utf8))
    let third = try f.insert("Three", age: 2)
    let confirmed = f.store.list(now: f.now)
    let arrivedLater = try f.insert("Two")
    let bulk = try f.store.delete(confirmed, now: f.now)
    #expect(bulk.removed == [third, second])
    #expect(bulk.remaining == [arrivedLater])
    #expect(try Data(contentsOf: rescued) == Data("rescue".utf8))
    #expect(!f.files.fileExists(atPath: f.directory(third).path))
    #expect(!f.files.fileExists(atPath: f.directory(second).path))
}

@Test func deletionRefusesChangedOrLinkedPayloadsAndReportsPartialSuccess() throws {
    let f = try ArchiveFixture()
    defer { f.cleanup() }
    let edited = try f.insert("Edited")
    let linked = try f.insert("Linked")
    let other = try f.insert("Untouched")
    let valid = try f.insert("Valid")
    let editedFile = VersionStore.archive(in: f.directory(edited))
    let linkedFile = VersionStore.archive(in: f.directory(linked))
    let target = VersionStore.archive(in: f.directory(other))
    try Data("Edited payload".utf8).write(to: editedFile)
    try f.files.removeItem(at: linkedFile)
    try f.files.createSymbolicLink(at: linkedFile, withDestinationURL: target)
    let result = try f.store.delete([edited, valid, linked], now: f.now)
    #expect(result.removed == [valid])
    #expect(try Data(contentsOf: target) == Data("Sample payload".utf8))
    #expect(try Data(contentsOf: editedFile) == Data("Edited payload".utf8))
    #expect(try f.files.destinationOfSymbolicLink(atPath: linkedFile.path) == target.path)
    _ = try f.insert("Edited", age: -1)
    _ = f.store.list(now: f.now.addingTimeInterval(2), prune: true)
    #expect(try Data(contentsOf: editedFile) == Data("Edited payload".utf8))
    _ = f.store.list(now: edited.expires.addingTimeInterval(2), prune: true)
    #expect(try Data(contentsOf: editedFile) == Data("Edited payload".utf8))
}

@Test func cleaningVersionsHonorsTheSharedUpdateLock() throws {
    let f = try ArchiveFixture()
    defer { f.cleanup() }
    let item = try f.insert()
    let lock = try UpdateLock(store: f.store)
    defer { withExtendedLifetime(lock) {} }
    #expect(throws: HootUpKit.Issue.self) { try f.store.delete([item], now: f.now) }
    #expect(f.store.list(now: f.now) == [item])
}

@Test func discardRequiresVerifiedCopiesAndNeverEmptiesTheRecoveryFolder() throws {
    let f = try ArchiveFixture()
    defer { f.cleanup() }
    let folder = try f.store.backups().appendingPathComponent(UUID().uuidString)
    let displaced = folder.appendingPathComponent("Sample.app")
    let other = folder.appendingPathComponent("keep.txt")
    try f.files.createDirectory(at: displaced, withIntermediateDirectories: true)
    try Data("keep".utf8).write(to: other)
    var trashed = false
    #expect(throws: RecoveryRequired.self) {
        try Installer.retire(displaced, save: nil, discard: true, confirm: {
            throw HootUpKit.Issue("The app changed")
        }, trash: { _ in trashed = true })
    }
    #expect(!trashed && f.files.fileExists(atPath: displaced.path))
    let fallback = try Installer.retire(displaced, save: { throw CancellationError() },
                                       discard: true, confirm: {}, trash: { _ in trashed = true })
    #expect(fallback == .archiveUnavailable && trashed)
    #expect(f.files.fileExists(atPath: displaced.path))
    trashed = false
    let result = try Installer.retire(displaced, save: nil, discard: true, confirm: {}, trash: { _ in trashed = true })
    #expect(result == .discarded && !trashed)
    #expect(!f.files.fileExists(atPath: displaced.path))
    #expect(try Data(contentsOf: other) == Data("keep".utf8))
}

@Test func incompleteCleanupNeverPromisesARecoverableApp() throws {
    let f = try ArchiveFixture()
    defer { f.cleanup() }
    let folder = try f.store.backups().appendingPathComponent(UUID().uuidString)
    let app = folder.appendingPathComponent("Example.app")
    try f.files.createDirectory(at: app, withIntermediateDirectories: true)
    let result = try Installer.retire(app, save: nil, confirm: {
        guard f.files.fileExists(atPath: app.path) else { throw HootUpKit.Issue("Missing") }
    }, trash: { url in
        try f.files.removeItem(at: url)
        throw HootUpKit.Issue("Interrupted")
    })
    #expect(result == .cleanupIncomplete(folder.lastPathComponent))
    #expect(Installation(previous: result, reopenWarning: nil).needsAttention)
}
