import Foundation
import Testing
@testable import HootUpKit

@Test func acceptsOnlyExternalHTTPSNames() {
    for host in ["localhost", "a.local", "a.LOCAL.", "test.localhost", "host.lan", "127.0.0.1",
                 "[::1]", "192.168.10.2", "0x7f.0x1", ".example.net", "example.net:8443"] {
        #expect(URL.web("https://\(host)/feed") == nil)
    }
    #expect(URL.web("https://releases.example.org:443/builds/42.zip?build=123") != nil)
}

@Test func rejectsInvalidDownloadsBeforeNetworkAccess() async {
    let url = URL(string: "https://example.org/download.zip")!
    for size in [-1, 0, HTTPS.maxArchiveSize + 1] {
        let package = PackageFile(url: url, proof: .sha256(""), kind: .zip, size: size)
        await #expect(throws: HootUpKit.Issue.self) { _ = try await HTTPS.download(package) }
    }
    await #expect(throws: HootUpKit.Issue.self) {
        _ = try await HTTPS.metadata(URL(fileURLWithPath: "/unsupported"))
    }
}

@Test func publisherControlsSurviveDiscoveryAndRescans() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let app = folder.appendingPathComponent("Figma.app")
    let contents = app.appendingPathComponent("Contents")
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let info: [String: Any] = [
        "CFBundleIdentifier": "com.figma.Desktop", "CFBundleShortVersionString": "1.1",
        "SURequireSignedFeed": true, "LSMinimumSystemVersion": "13.1",
        "LSMinimumSystemVersionByArchitecture": ["arm64": "14.1", "x86_64": "12.0"]
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    try data.write(to: contents.appendingPathComponent("Info.plist"))
    let installed = try #require(Inventory.inspect(app))
    #expect(installed.source == .other)
    #if arch(arm64)
    #expect(installed.minimumOS == "14.1")
    #else
    #expect(installed.minimumOS == "13.1")
    #endif
    let file = PackageFile(url: URL(string: "https://example.org/update.zip")!, proof: .sha256(""), kind: .zip, size: 12)
    let release = Release(version: "1.2", build: "12", notes: nil, file: file, manualOnly: true)
    let item = Finding(app: installed, status: .update(release))
    #expect(!item.shouldInstall(automatic: true, excluded: false, explicitlyQueued: true,
                                hasError: false, running: false, skipped: nil))
}
