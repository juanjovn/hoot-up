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

@Test func catalogRequestsStayAtTheExpectedService() {
    let apple = URL(string: "https://itunes.apple.com/lookup")
    let brew = URL(string: "https://formulae.brew.sh/api/cask/sample.json")
    #expect(HTTPS.permits(apple, lookup: .apple))
    #expect(HTTPS.permits(brew, lookup: .homebrew))
    #expect(!HTTPS.permits(apple, lookup: .homebrew))
    #expect(!HTTPS.permits(brew, lookup: .apple))
    for text in ["https://itunes.apple.com.example.org", "https://formulae.brew.sh.example.org",
                 "https://user@itunes.apple.com", "https://formulae.brew.sh:8443", "http://itunes.apple.com",
                 "https://itunes.apple.com/" + String(repeating: "a", count: 2048)] {
        #expect(!HTTPS.permits(URL(string: text), lookup: .apple))
        #expect(!HTTPS.permits(URL(string: text), lookup: .homebrew))
    }
    #expect(HTTPS.permits(URL(string: "https://cdn.example.org/file.zip"), lookup: nil))
    #expect(!HTTPS.permits(URL(string: "http://cdn.example.org/file.zip"), lookup: nil))
}

@Test func storeIdentifiersHaveBoundedComponentsAndNoQueryDelimiters() {
    #expect(Scanner.validStoreID("com.Example-Tools.App2"))
    for id in ["", "Sample", ".example", "sample.", "org..sample", "org.sämple", "org.app\n",
               "org.sample,org.other", "org.sample?key", "org.sample&other", "org." + String(repeating: "x", count: 252)] {
        #expect(!Scanner.validStoreID(id))
    }
}

private func storeFixture(_ folder: URL, name: String, id: String, wrapped: Bool = false,
                          markers: [String] = []) throws -> LocalApp {
    let bundle = folder.appendingPathComponent(name + ".app")
    let contents = bundle.appendingPathComponent(wrapped ? "Wrapper/Sample.app" : "Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": "1.0"]
    try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
    for marker in markers {
        let file = bundle.appendingPathComponent(marker)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: file)
    }
    return try #require(Inventory.inspect(bundle))
}

@Test func ambiguousStoreAppsStayLocalWithoutDroppingOtherLookups() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let mac = ["Contents/_MASReceipt/receipt"]
    let ios = ["Wrapper/iTunesMetadata.plist", "Wrapper/BundleMetadata.plist"]
    let valid = try storeFixture(folder, name: "Mac", id: "org.example.mac", markers: mac)
    let mobile = try storeFixture(folder, name: "Mobile", id: "org.example.mobile", wrapped: true, markers: ios)
    let unconfirmed = try storeFixture(folder, name: "Unknown", id: "org.example.unknown", wrapped: true)
    let malformed = try storeFixture(folder, name: "Invalid", id: "org.invalid,org.other", markers: mac)
    let groups = Scanner.storeBatches([unconfirmed, valid, malformed, mobile])
    #expect(groups.batches.count == 2)
    #expect(Set(groups.batches.flatMap { $0 }.map(\.id)) == [valid.id, mobile.id])
    #expect(Set(groups.unchecked.map(\.id)) == [unconfirmed.id, malformed.id])
    #expect(groups.unchecked.allSatisfy { !$0.checked && !$0.canInstall })
    #expect(Scanner.storeURL([malformed]) == nil)
    #expect(Scanner.storeURL([valid, mobile]) == nil)
}

@Test func storeBatchesObserveBothCountAndURLLengthLimits() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let longID = Array(repeating: String(repeating: "a", count: 60), count: 4).joined(separator: ".")
    let list = try (0..<21).map { index in
        try storeFixture(folder, name: "App\(index)", id: "\(longID).\(index)", markers: ["Contents/_MASReceipt/receipt"])
    }
    let groups = Scanner.storeBatches(list)
    #expect(groups.batches.count > 2)
    #expect(groups.batches.flatMap { $0 } == list)
    for batch in groups.batches {
        let url = try #require(Scanner.storeURL(batch))
        #expect(url.absoluteString.utf8.count <= 2048)
    }
    let small = try storeFixture(folder, name: "Short", id: "org.example", markers: ["Contents/_MASReceipt/receipt"])
    #expect(Scanner.storeBatches(Array(repeating: small, count: 21)).batches.map(\.count) == [20, 1])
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
