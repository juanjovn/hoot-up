import Foundation
import Testing
@testable import HootUpKit
@testable import HootUp

private func withHome(_ test: (CommandLink, URL) throws -> Void) throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: home) }
    let executable = home.appendingPathComponent("mock-hoot-up")
    try Data().write(to: executable)
    try test(CommandLink(home: home, executable: executable), home)
}

@Test func welcomeInstallIsOptInAndDeferredUntilContinue() throws {
    try withHome { link, home in
        var cli = WelcomeCLI()
        cli.refresh(link)
        #expect(cli.state == .absent && !cli.selected)
        #expect(cli.finish(using: link) == nil)
        cli.selected = true
        cli.refresh(link)
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent(".local").path))
        let result = cli.finish(using: link)
        #expect(result?.command == "~/.local/bin/hoot-up check")
        #expect(link.state == .installed)
        cli.refresh(link)
        #expect(cli.state == .installed && !cli.selected)
        #expect(cli.finish(using: link) == nil)
    }
}

@Test func welcomeInstallHandlesAChangedLinkWithoutOverwriting() throws {
    try withHome { link, home in
        var cli = WelcomeCLI()
        cli.refresh(link)
        cli.selected = true
        #expect(cli.finish(using: nil)?.warning == true)
        #expect(link.state == .absent)
        let folder = home.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("hoot-up")
        try Data("mine".utf8).write(to: file)
        #expect(cli.finish(using: link)?.warning == true)
        cli.refresh(link)
        #expect(!cli.selected && cli.state == .conflict)
        #expect(try Data(contentsOf: file) == Data("mine".utf8))
        cli.refresh(nil)
        #expect(!cli.selected && cli.state == nil)
    }
}
