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

private func choice(_ name: String, _ build: String, _ track: [String: Any], _ path: String,
                    arch: String = "arm64") throws -> XcodeCatalog.Option {
    let rows: [[String: Any]] = [[
        "name":"Xcode", "requires":"15.0",
        "version":["number":name, "build":build, "release":track],
        "links":["download":["url":path]]
    ]]
    let data = try JSONSerialization.data(withJSONObject: rows)
    let results = try XcodeCatalog.check(data, apps: [tool("16.3","A1")], previews: true,
                                         system: Version("15.1")!, arch: arch)
    return try #require(results.first?.release?.xcodeOptions.first)
}

@Test func xcodeOffersExactAppleArchiveAndVersionedCommand() throws {
    let host = "https://download.developer.apple.com/Developer_Tools/"
    let plain = try choice("17.0","A5",["release":true],host + "Xcode_17/Xcode_17.xip")
    #expect(plain.archive?.absoluteString == "https://developer.apple.com/services-account/download?path=%2FDeveloper_Tools%2FXcode_17%2FXcode_17.xip")
    #expect(plain.installCommand == "xcodes install --update 17.0")
    #expect(plain.developerPage.absoluteString == "https://developer.apple.com/download/all/?q=Xcode%2017.0")
    let beta = try choice("17.1","B1",["beta":1],host + "Xcode_17.1_beta/Xcode_17.1_beta.xip")
    #expect(beta.archive != nil)
    #expect(beta.installCommand == "xcodes install --update 17.1 Beta 1")
    let rc = try choice("17.1","B3",["rc":2],host + "Xcode_17.1_Release_Candidate_2/Xcode_17.1_Release_Candidate_2_Universal.xip")
    #expect(rc.archive != nil)
    #expect(rc.installCommand == "xcodes install --update 17.1 Release Candidate 2")
    let silicon = host + "Xcode_17.1/Xcode_17.1_Apple_silicon.xip"
    #expect(try choice("17.1","B4",["release":true],silicon).archive != nil)
    #expect(try choice("17.1","B4",["release":true],silicon, arch: "x86_64").archive == nil)
}

@Test func xcodeActionsKeepStableAndPreviewSeparate() throws {
    let row = try #require(check([tool("16.3","A1")], previews: true).first)
    let choices = try #require(row.release?.xcodeOptions)
    #expect(choices.map(\.build) == ["B3","A5"])
    #expect(choices.map(\.installCommand) == ["xcodes install --update 17.1 Release Candidate","xcodes install --update 17.0"])
    #expect(choices.allSatisfy { $0.archive == nil })
    #expect(!row.canInstall && !row.permitsAuto)
    #expect(try check([tool("17.0","A5")], previews: true).first?.release?.xcodeOptions.count == 1)
    #expect(try check([tool("16.3","A1")]).first?.release?.xcodeOptions.map(\.build) == ["A5"])
}

@Test func sideBySidePreviewDoesNotHideAStableUpdate() throws {
    let old = tool("16.3","A1")
    let currentRC = tool("17.1","B3")
    let both = try check([old, tool("17.1","B2")], previews: true)
    #expect(both.compactMap(\.release).flatMap(\.xcodeOptions).map(\.build) == ["B3", "A5"])
    let remaining = try check([currentRC, old], previews: true)
    #expect(remaining.first?.status == .current)
    #expect(remaining.last?.release?.xcodeOptions.map(\.build) == ["A5"])
    #expect(try check([currentRC], previews: true).compactMap(\.release).isEmpty)
    #expect(try check([currentRC, tool("17.0","A5"), old], previews: true).compactMap(\.release).isEmpty)
}

@Test func xcodeArchiveRejectsUnrelatedFilesOrUnsafeURLs() throws {
    let url = "https://download.developer.apple.com/Developer_Tools/Xcode_17.1/Xcode_17.1.xip"
    for path in [url + "?a=1", url + "#fragment",url.replacingOccurrences(of:"apple.com",with:"apple.com.example.org"),
                 url.replacingOccurrences(of:"17.1",with:"17.2"),url.replacingOccurrences(of:"https:",with:"http:"),
                 url.replacingOccurrences(of:".xip",with:".pkg"),url.replacingOccurrences(of:"Xcode_17.1",with:"Xcode_17.1_beta")] {
        let entry = try choice("17.1","B4",["release":true],path)
        #expect(entry.archive == nil)
        #expect(entry.developerPage.host == "developer.apple.com")
    }
    #expect(throws: HootUpKit.Issue.self) {
        try choice("17.1 --select","B4",["release":true],url)
    }
}
