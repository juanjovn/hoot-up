import Foundation
import Testing
@testable import HootUpKit

private func local(_ version: String, build: String? = nil, source: Source = .chrome,
                   id: String = ChromeReleases.bundleID, path: String = "/Applications/Browser.app") -> LocalApp {
    LocalApp(url: URL(fileURLWithPath: path), bundleID: id, name: "Browser", version: version,
             build: build ?? version, source: source, cask: source == .brew ? "google-chrome" : nil,
             feed: nil, key: nil, allowsAuto: true, signedFeed: false, bindFeed: false,
             wrapped: false, minimumOS: nil, executable: "Browser")
}

private func live(_ version: String, _ fraction: Double, pinned: Bool = false,
                  ended: Bool = false, channel: String = "stable", group: String = "200") -> String {
    let end = ended ? #", "endTime": "2026-09-10T00:00:00Z""# : ""
    return """
    {"name":"chrome/platforms/\(ChromeReleases.platform)/channels/\(channel)/versions/\(version)/releases/123",
     "serving":{"startTime":"2026-09-01T00:00:00Z"\(end)},"version":"\(version)","fraction":\(fraction),
     "fractionGroup":"\(group)","pinnable":\(pinned)}
    """
}

private func google(_ rows: [String], for app: LocalApp, paged: Bool = false) throws -> Finding {
    let page = paged ? #", "nextPageToken":"incomplete""# : ""
    let data = Data("{\"releases\":[\(rows.joined(separator: ","))]\(page)}".utf8)
    return Finding(app: app, status: try ChromeReleases.check(data, app: app))
}

@Test func liveChromeBuildIsNotMistakenForAnAvailableUpdate() throws {
    let rows = [live("160.0.8195.19", 0.005), live("159.0.8154.59", 1, pinned: true),
                live("159.0.8154.59", 0), live("159.0.8154.58", 0.2475), live("158.0.8127.109", 0.2475),
                live("158.0.8127.110", 0.005), live("158.0.8127.108", 0.495)]
    for source: Source in [.chrome, .brew] {
        let app = local("158.0.8127.109", source: source)
        let result = try google(rows, for: app)
        #expect(result.checked && result.release == nil && !result.canInstall && !result.permitsAuto)
        #expect(result.detail.contains("rolling out"))
        #expect(try google(rows.reversed(), for: app) == result)
        #expect(try google([live("158.0.8127.109", 1)], for: app).status == .current)
        #expect(try google([live("158.0.8127.109", 0.5), live("158.0.8127.110", 0.5)], for: app).release == nil)
        let outdated = try google([live("158.0.8127.109", 1, ended: true), live("159.0.8154.59", 1)], for: app)
        #expect(outdated.release?.version == "159.0.8154.59")
        #expect(!outdated.permitsAuto && !outdated.canInstall)
        #expect(try google(rows, for: local("158.0.8127.110", source: source)).release == nil)
        #expect(try google(rows, for: local("161.0.0.1", source: source)).release == nil)
        let manifest = Data("""
        {"token":"google-chrome","tap":"homebrew/cask","version":"159.0.8154.59",
         "sha256":"\(String(repeating:"0",count:64))","url":"https://example.org/c.dmg","artifacts":[{"app":["Browser.app"]}]}
        """.utf8)
        let status = try Catalog.check(manifest, token: "google-chrome", app: app)
        #expect(Finding(app: app, status: status).release == nil)
    }
}

@Test func chromeAbstainsOnIncompleteOrAmbiguousResponses() throws {
    let app = local("158.0.8127.109")
    let target = "159.0.8154.59"
    for rows in [[], [live(target, 0)], [live(target, 1, pinned: true)], [live(target, 1, channel: "beta")],
                 [live(target, 0.005)], [live(target, 0.7), live("160.0.1.1", 0.3, group: "199")],
                 [live("159.0.1", 1)], [live(target, -1)], [live(target, 1.1)]] {
        #expect(throws: HootUpKit.Issue.self) { try google(rows, for: app) }
    }
    #expect(throws: HootUpKit.Issue.self) { try google([live(target, 1)], for: app, paged: true) }
    #expect(try google([live(target, 1)], for: local("158.0.8127.109", id: "com.google.Chrome.beta")).release == nil)
    #expect(HTTPS.permits(ChromeReleases.endpoint, lookup: .chrome))
    #expect(!ChromeReleases.endpoint.absoluteString.contains(app.version))
    #expect(!HTTPS.permits(URL(string: "https://versionhistory.googleapis.com.example.org"), lookup: .chrome))
}

@Test func stableChromeUsesGoogleEvenIfRenamed() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("My browser.app")
    let contents = url.appendingPathComponent("Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let info = ["CFBundleIdentifier": ChromeReleases.bundleID, "CFBundleShortVersionString": "158.0.8127.109"]
    try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
    #expect(Inventory.inspect(url)?.source == .chrome)
    #expect(Inventory.inspect(url, cask: "google-chrome")?.source == .brew)
}

@Test func freshDiskSnapshotRetiresExternalUpdatesWithoutReusingOldOffers() throws {
    let offer = Release(version: "2.0", build: nil, notes: nil, file: nil)
    let old = Finding(app: local("1.0", source: .catalog, id: "app.sample"), status: .update(offer))
    func refresh(_ app: LocalApp) throws -> Finding {
        try #require(Scanner.reconcile([old], with: [app]).first)
    }
    #expect(try refresh(old.app) == old)
    #expect(Scanner.reconcile([old], with: []).isEmpty)
    #expect(try refresh(local("2.0", source: .catalog, id: "app.sample")).status == .current)
    let intermediate = try refresh(local("1.9", source: .catalog, id: "app.sample"))
    #expect(intermediate.app.version == "1.9" && intermediate.release?.version == "2.0")
    #expect(try refresh(local("1.0", source: .catalog, id: "other.bundle")).needsCheck)
    #expect(try refresh(local("2.0", source: .store, id: "app.sample")).needsCheck)
    #expect(try refresh(local("1.0", build: "3", source: .catalog, id: "app.sample")).needsCheck)
    let copy = local("1.0", source: .catalog, id: "app.sample", path: "/Applications/Copy.app")
    #expect(try refresh(copy).needsCheck)
    let stale = Finding(app: old.app, status: .update(Release(version: "2", build: "20", notes: nil,
        file: PackageFile(url: URL(string: "https://example.org/archive.zip")!, proof: .sha256(""), kind: .zip, size: nil))))
    for version in ["1.9", "2"] {
        let next = local(version, build: "19", source: .catalog, id: "app.sample")
        #expect(Scanner.reconcile([stale], with: [next]).first?.needsCheck == true)
    }
    #expect(Scanner.reconcile([stale], with: [local("2", build: "20", source: .catalog, id: "app.sample")]).first?.status == .current)
    let brew = Finding(app: local("1.0", build: "10", source: .brew, id: "sample"),
                       status: .update(Release(version: "2.0", build: "20", notes: nil, file: nil)))
    let backport = local("1.9", build: "30", source: .brew, id: "sample")
    #expect(Scanner.reconcile([brew], with: [backport]).first?.needsCheck == true)
}

@Test func changedXcodeCopyInvalidatesTheEntireChannelComparison() {
    let a = local("16.3", source: .xcode, id: "com.apple.dt.Xcode")
    let b = local("17.0", source: .xcode, id: "com.apple.dt.Xcode", path: "/Applications/B.app")
    let first = Finding(app: a, status: .update(Release(version: "17.0", build: nil, notes: nil, file: nil)))
    let items = Scanner.reconcile([first], with: [a, b])
    #expect(items.count == 2 && items.allSatisfy(\.needsCheck))
}
@Test func replacingAnAppWithTheSameVersionInvalidatesItsOffer() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let path = root.appendingPathComponent("Example.app")
    let contents = path.appendingPathComponent("Contents")
    try files.createDirectory(at: contents, withIntermediateDirectories: true)
    let plist = ["CFBundleIdentifier": "com.figma.Desktop", "CFBundleShortVersionString": "1.0"]
    try PropertyListEncoder().encode(plist).write(to: contents.appendingPathComponent("Info.plist"))
    let before = try #require(Inventory.inspect(path))
    let copy = root.appendingPathComponent("Original.app")
    try files.moveItem(at: path, to: copy)
    try files.copyItem(at: copy, to: path)
    let after = try #require(Inventory.inspect(path))
    #expect(before.installationID != nil && after.installationID != before.installationID)
    let old = Finding(app: before, status: .update(Release(version: "1.1", build: nil, notes: nil, file: nil)))
    #expect(Scanner.reconcile([old], with: [after]).first?.needsCheck == true)
}
