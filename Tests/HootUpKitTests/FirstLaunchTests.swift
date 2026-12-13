import Foundation
import Testing
@testable import HootUpKit

@Test func onlyInstalledCopiesCanOfferToEject() {
    func file(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }
    #expect(InstallerDisk.isInstalled(file("/Applications/Hoot-Up.app")))
    #expect(!InstallerDisk.isInstalled(file("/Volumes/Hoot-Up/Hoot-Up.app")))
    #expect(!InstallerDisk.isInstalled(file("/tmp/Applications/Hoot-Up.app")))
    #expect(InstallerDisk.possibleMount(file("/Volumes/Hoot-Up")))
    #expect(InstallerDisk.possibleMount(file("/Volumes/Hoot-Up 1")))
    #expect(!InstallerDisk.possibleMount(file("/Volumes/Hoot-Up backup")))
    #expect(!InstallerDisk.possibleMount(file("/Volumes/Other/Hoot-Up")))
    #expect(InstallerDisk.find(for: file("/Volumes/Hoot-Up/Hoot-Up.app")) == nil)
}

@Test func installerRequiresMatchingContentsAndShortcut() throws {
    let fm = FileManager.default
    let disk = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: disk) }
    let installed = disk.appendingPathComponent("Installed.app")
    let copy = disk.appendingPathComponent("Hoot-Up.app")
    try fm.createDirectory(at: installed.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    try Data("plist".utf8).write(to: installed.appendingPathComponent("Contents/Info.plist"))
    let binary = "Contents/MacOS/Hoot-Up"
    try Data("fixture".utf8).write(to: installed.appendingPathComponent(binary))
    try fm.copyItem(at: installed, to: copy)
    #expect(!InstallerDisk.matchesCopy(installed, on: disk))
    try fm.createSymbolicLink(atPath: disk.appendingPathComponent("Applications").path, withDestinationPath: "/Applications")
    #expect(InstallerDisk.matchesCopy(installed, on: disk))
    #expect(InstallerDisk.identify(disk, app: installed) == nil)
    try Data("another".utf8).write(to: copy.appendingPathComponent(binary))
    #expect(!InstallerDisk.matchesCopy(installed, on: disk))
    try fm.removeItem(at: copy.appendingPathComponent(binary))
    try fm.createSymbolicLink(at: copy.appendingPathComponent(binary), withDestinationURL: installed.appendingPathComponent(binary))
    #expect(!InstallerDisk.matchesCopy(installed, on: disk))
}

@Test func unattendedOffersExpire() {
    let now = Date()
    #expect(!Finding.isFreshForScheduling(nil))
    #expect(Finding.isFreshForScheduling(now.addingTimeInterval(-3600), now: now))
    #expect(!Finding.isFreshForScheduling(now.addingTimeInterval(-86400), now: now))
    #expect(!Finding.isFreshForScheduling(now.addingTimeInterval(1), now: now))
}
