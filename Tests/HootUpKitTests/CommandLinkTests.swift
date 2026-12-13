import Foundation
import Testing
@testable import HootUpKit

private func linkFixture(_ test: (CommandLink, URL, URL) throws -> Void) throws {
    let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    let target = home.appendingPathComponent("Applications/Hoot-Up.app/Contents/Helpers/hoot-up")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: home) }
    try test(CommandLink(home: home, executable: target), home.appendingPathComponent(".local/bin/hoot-up"), target)
}

@Test func aCommandLinkIsOptInAndFollowsNewAppVersionsAtTheSameLocation() throws {
    try linkFixture { link, path, target in
        let fm = FileManager.default
        #expect(link.state == .absent)
        #expect(!fm.fileExists(atPath: path.deletingLastPathComponent().path))
        try link.install()
        #expect(link.state == .installed)
        #expect(try fm.destinationOfSymbolicLink(atPath: path.path) == target.path)
        #expect(throws: HootUpKit.Issue.self) { try link.install() }
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        for version in ["1.1", "1.2"] {
            try Data(version.utf8).write(to: target, options: .atomic)
            #expect(try String(contentsOf: path, encoding: .utf8) == version)
        }
        try link.remove()
        #expect(link.state == .absent)
        #expect(fm.fileExists(atPath: target.path))
    }
}

@Test func commandInstallAndRemovalNeverOverwriteUnrelatedFilesOrLinks() throws {
    try linkFixture { link, path, _ in
        let fm = FileManager.default
        try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = Data("existing command".utf8)
        try original.write(to: path)
        #expect(link.state == .conflict)
        #expect(throws: HootUpKit.Issue.self) { try link.install() }
        #expect(throws: HootUpKit.Issue.self) { try link.remove() }
        #expect(try Data(contentsOf: path) == original)
        try fm.removeItem(at: path)
        try fm.createSymbolicLink(atPath: path.path, withDestinationPath: "/nonexistent/another-command")
        #expect(link.state == .conflict)
        #expect(throws: HootUpKit.Issue.self) { try link.remove() }
        #expect(throws: HootUpKit.Issue.self) { try link.install() }
        #expect(try fm.destinationOfSymbolicLink(atPath: path.path) == "/nonexistent/another-command")
    }
}

@Test func redirectedAndUntrustedParentsCannotReceiveCommands() throws {
    try linkFixture { link, path, _ in
        let fm = FileManager.default
        let local = path.deletingLastPathComponent().deletingLastPathComponent()
        let root = local.deletingLastPathComponent()
        try fm.createSymbolicLink(at: local, withDestinationURL: root)
        #expect(link.state == .unavailable)
        #expect(throws: HootUpKit.Issue.self) { try link.install() }
        #expect(!fm.fileExists(atPath: root.appendingPathComponent("bin").path))
        try fm.removeItem(at: local)
        try fm.createDirectory(at: local, withIntermediateDirectories: false)
        try fm.setAttributes([.posixPermissions: 0o777], ofItemAtPath: local.path)
        #expect(link.state == .unavailable)
        #expect(throws: HootUpKit.Issue.self) { try link.install() }
    }
}
