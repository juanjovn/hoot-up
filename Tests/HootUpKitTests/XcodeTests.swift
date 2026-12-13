import Foundation
import Testing
@testable import HootUpKit

private let catalog = Data("""
[
 {"name":"Xcode","requires":"15.0","version":{"number":"17.1","build":"B3","release":{"rc":1}}},
 {"name":"Xcode","requires":"15.0","version":{"number":"17.1","build":"B2","release":{"beta":2}}},
 {"name":"Xcode","requires":"15.0","version":{"number":"17.0","build":"A5","release":{"release":true}}},
 {"name":"Xcode","requires":"15.0","version":{"number":"17.0","build":"A5","release":{"rc":2}}},
 {"name":"Xcode","requires":"15.0","version":{"number":"17.0","build":"A4","release":{"rc":1}}},
 {"name":"Xcode","requires":"16.0","version":{"number":"17.2","build":"C2","release":{"release":true}},
  "links":{"download":{"architectures":["arm64"],"url":"https://example.org/ignore.xip"}}},
 {"name":"Xcode","requires":"99.0","version":{"number":"99","build":"Z1","release":{"release":true}}}
]
""".utf8)

private func tool(_ number: String, _ build: String) -> LocalApp {
    LocalApp(url: URL(fileURLWithPath: "/Applications/Tools-\(build).app"), bundleID: "com.apple.dt.Xcode",
             name: "Tools", version: number, build: build, source: .xcode, cask: nil,
             feed: nil, key: nil, allowsAuto: false, signedFeed: false, bindFeed: false,
             wrapped: false, minimumOS: nil, executable: "Xcode")
}

private func check(_ apps: [LocalApp], previews: Bool = false) throws -> [Finding] {
    try XcodeCatalog.check(catalog, apps: apps, previews: previews, system: Version("15.1")!, arch: "arm64")
}

@Test func renamedXcodeUsesProductBuildEvenWithStoreReceipt() throws {
    let app = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".app")
    defer { try? FileManager.default.removeItem(at: app) }
    let contents = app.appendingPathComponent("Contents")
    try FileManager.default.createDirectory(at: contents.appendingPathComponent("_MASReceipt"), withIntermediateDirectories: true)
    try Data([1]).write(to: contents.appendingPathComponent("_MASReceipt/receipt"))
    let info = ["CFBundleIdentifier": "com.apple.dt.Xcode", "CFBundleShortVersionString": "17.0",
                "CFBundleVersion": "8877.12.3", "DTXcodeBuild": "A1"]
    try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
    try PropertyListEncoder().encode(["ProductBuildVersion":"A5"]).write(to: contents.appendingPathComponent("version.plist"))
    let item = try #require(Inventory.inspect(app))
    #expect(item.source == .xcode)
    #expect(item.build == "A5")
    #expect(try check([item]).first?.status == .current)
}

@Test func xcodePreviewsAreOptionalAndAdvisory() throws {
    let older = tool("16.3","A1")
    let stable = try #require(check([older]).first)
    #expect(stable.release?.version == "17.0")
    #expect(!stable.canInstall && !stable.permitsAuto && stable.release?.notes == nil)
    let preview = try #require(check([older], previews: true).first)
    #expect(preview.release?.version == "17.1 RC 1")
    #expect(!preview.canInstall && !preview.permitsAuto)
    #expect(XcodeCatalog.downloads.host == "developer.apple.com")
    #expect(!HTTPS.permits(URL(string: "https://example.org/data.json"), lookup: .xcode))
}

@Test func xcodeTracksBuildsAndDoesNotRecommendDowngrades() throws {
    #expect(try check([tool("17.0","A4")]).first?.release?.build == "A5")
    #expect(try check([tool("17.0","A5")]).first?.status == .current)
    #expect(try check([tool("17.1","B2")]).first?.release == nil)
    #expect(try check([tool("17.1","B2")], previews: true).first?.release?.build == "B3")
    #expect(try check([tool("17.1","unknown")], previews: true).first?.release == nil)
    let mixed = [tool("16.3","A1"), tool("17.1","B2")]
    #expect(try check(mixed).compactMap(\.release).first?.build == "A5")
    #expect(try check(mixed, previews: true).compactMap(\.release).first?.build == "B3")
    let copies = [tool("16.3","A1"), tool("17.0","A5")]
    #expect(try check(copies).compactMap(\.release).isEmpty)
    #expect(try check(copies, previews: true).compactMap(\.release).count == 1)
}

@Test func xcodeFiltersOnProcessorAndMinimumSystem() throws {
    let apps = [tool("16.3","A1")]
    for arch in ["arm64","x86_64"] {
        let matches = try XcodeCatalog.check(catalog, apps: apps, previews: false, system: Version("16")!, arch: arch)
        #expect(matches.first?.release?.version == (arch == "arm64" ? "17.2" : "17.0"))
    }
    #expect(throws: HootUpKit.Issue.self) {
        try XcodeCatalog.check(catalog, apps: apps, previews: true, system: Version("14")!)
    }
}
