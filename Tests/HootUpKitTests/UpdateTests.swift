import Foundation
import CryptoKit
import Testing
@testable import HootUpKit

private func sample(key: Data? = Data(repeating: 3, count: 32), bind: Bool = false) -> LocalApp {
    LocalApp(url: URL(fileURLWithPath: "/Applications/Sample.app"), bundleID: "test.sample",
             name: "Sample", version: "1.2", build: "12", source: .sparkle, cask: nil,
             feed: URL(string: "https://example.com/feed.xml"), key: key, allowsAuto: true,
             signedFeed: bind, bindFeed: bind, wrapped: false, minimumOS: nil, executable: "Sample")
}

private func feed(_ items: String, key: Curve25519.Signing.PrivateKey? = nil) throws -> Data {
    var payload = Data("""
    <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    <channel><sparkle:bundleIdentifier>test.sample</sparkle:bundleIdentifier>\(items)</channel></rss>
    """.utf8)
    if let key {
        let sig = try key.signature(for: payload).base64EncodedString()
        payload.append(Data("<!-- sparkle-signatures:\nedSignature: \(sig)\nlength: \(payload.count)\n-->\n".utf8))
    }
    return payload
}

private func entry(_ build: Int, _ version: String = "1.3", _ info: String = "", file: String = "test.zip") -> String {
    let signature = Data(repeating: 0, count: 64).base64EncodedString()
    return """
    <item>\(info)<enclosure url="https://example.com/\(file)" sparkle:version="\(build)"
          sparkle:shortVersionString="\(version)" sparkle:edSignature="\(signature)"/></item>
    """
}

@Test func selectsStableWithoutDependingOnOrder() throws {
    let data = try feed(entry(19, "1.9", "<sparkle:channel>beta</sparkle:channel>") +
                        entry(15, "1.5") + entry(20, "1.7", "<sparkle:minimumSystemVersion>99</sparkle:minimumSystemVersion>") +
                        entry(12) + entry(13))
    let app = sample()
    let item = Finding(app: app, status: try Sparkle.check(data, app: app))
    #expect(item.release?.version == "1.5")
    #expect(item.permitsAuto)
    #expect(item.release?.key != "1.4:14")
}

@Test func allowsEmbeddedHTMLReleaseNotesButRejectsXMLDeclarations() throws {
    let notes = "<description><![CDATA[<!DOCTYPE html><html>Notes</html>]]></description>"
    let data = try feed(entry(12, "1.2", notes))
    #expect(try Sparkle.check(data, app: sample()) == .current)
    for header in ["<!DOCTYPE html>", "<!DOCTYPE rss>"] {
        #expect(throws: (any Error).self) { try Sparkle.check(Data(header.utf8) + data, app: sample()) }
    }
}

@Test func noDowngradeOrMisreportedFailure() throws {
    #expect(try Sparkle.check(feed(entry(12)), app: sample()) == .current)
    #expect(try Sparkle.check(feed(entry(13, "1.1")), app: sample()) == .current)
    #expect(throws: (any Error).self) { try Sparkle.check(Data(), app: sample()) }
    #expect(throws: (any Error).self) { try Sparkle.check(feed(""), app: sample()) }
}

@Test func acceptsOnlyValidFeedSignatures() throws {
    let signer = Curve25519.Signing.PrivateKey()
    let app = sample(key: signer.publicKey.rawRepresentation, bind: true)
    var data = try feed(entry(13), key: signer)
    #expect(try Sparkle.check(data, app: app) != .current)
    data[2] ^= 1
    #expect(throws: Issue.self) { try Sparkle.check(data, app: app) }
    #expect(throws: Issue.self) { try Sparkle.check(feed(entry(13)), app: app) }
}

@Test func signedBuildNumberIsNotAnApprovedMarketingVersion() throws {
    let signer = Curve25519.Signing.PrivateKey()
    let app = sample(key: signer.publicKey.rawRepresentation, bind: true)
    let item = entry(13).replacingOccurrences(of: #"sparkle:shortVersionString="1.3""#, with: "")
    let status = try Sparkle.check(feed(item, key: signer), app: app)
    let result = Finding(app: app, status: status)
    #expect(result.release?.version == "Build 13")
    #expect(result.release?.usesBuildAsVersion == true)
    #expect(result.checked && !result.canInstall && !result.permitsAuto)
}

@Test func respectsReviewBoundaries() throws {
    let app = sample()
    for data in try [feed(entry(21, "2.1")), feed(entry(14, "1.4", "<sparkle:phasedRolloutInterval>10</sparkle:phasedRolloutInterval>"))] {
        let result = Finding(app: app, status: try Sparkle.check(data, app: app))
        #expect(result.canInstall && !result.permitsAuto)
    }
    let missing = sample(key: nil)
    #expect(try !Finding(app: missing, status: Sparkle.check(feed(entry(13)), app: missing)).canInstall)
    #expect(try !Finding(app: app, status: Sparkle.check(feed(entry(13, file: "x.pkg")), app: app)).canInstall)
}

@Test func storeMatchesExactBundle() {
    let result = Store.Result(bundleId: "test.other", version: "3.0", trackId: 7, minimumOsVersion: nil)
    #expect(!Finding(app: sample(), status: Store.check([result], app: sample())).checked)
    let available = Store.Result(bundleId: "test.sample", version: "1.3", trackId: 8, minimumOsVersion: nil)
    let item = Finding(app: sample(), status: Store.check([available], app: sample()))
    #expect(item.release?.version == "1.3")
    #expect(!item.canInstall)
}

@Test func onlySecureURLs() {
    for s in ["http://example.com/file", "file:///tmp/test", "https://login@example.com/file", "https://host.local/a"] {
        #expect(URL.web(s) == nil)
    }
}

@Test func archiveTampering() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let key = Curve25519.Signing.PrivateKey()
    let data = Data("release".utf8)
    let signed = Proof.ed25519(key: key.publicKey.rawRepresentation, signature: try key.signature(for: data))
    let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    for proof in [signed, .sha256(sha)] {
        let file = PackageFile(url: url, proof: proof, kind: .zip, size: nil)
        try data.write(to: url)
        try Installer.verifyArchive(url, file)
        try Data("changed".utf8).write(to: url)
        #expect(throws: Issue.self) { try Installer.verifyArchive(url, file) }
    }
}

@Test func atomicExchangeOnlyOnSuccess() throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let a = parent.appendingPathComponent("App.app"), b = parent.appendingPathComponent("New.app")
    defer { try? FileManager.default.removeItem(at: parent) }
    try FileManager.default.createDirectory(at: a, withIntermediateDirectories: true)
    try Data("old".utf8).write(to: a.appendingPathComponent("v"))
    #expect(throws: Issue.self) { try Installer.swap(a, b) }
    #expect(try Data(contentsOf: a.appendingPathComponent("v")) == Data("old".utf8))
    try FileManager.default.createDirectory(at: b, withIntermediateDirectories: true)
    try Data("new".utf8).write(to: b.appendingPathComponent("v"))
    try Installer.swap(a, b)
    #expect(try Data(contentsOf: a.appendingPathComponent("v")) == Data("new".utf8))
    #expect(try Data(contentsOf: b.appendingPathComponent("v")) == Data("old".utf8))
}

@Test func onlyAccessFailuresOfferThePermissionsGuide() {
    #expect(Installer.swapError(EPERM) is ReplacementDenied)
    #expect(Installer.swapError(EACCES) is ReplacementDenied)
    #expect(Installer.swapError(EXDEV) is HootUpKit.Issue)
    #expect(Installer.swapError(ENOENT) is HootUpKit.Issue)
    #expect(Installer.swapError(EBUSY) is HootUpKit.Issue)
}

@Test func schedulerHonorsConsentAndSkips() throws {
    let app = sample()
    let item = Finding(app: app, status: try Sparkle.check(feed(entry(13)), app: app))
    func eligible(auto: Bool = true, skip: String? = nil, excluded: Bool = false,
                  error: Bool = false, open: Bool = false, queue: Bool = false) -> Bool {
        item.shouldInstall(automatic: auto, excluded: excluded, explicitlyQueued: queue,
                           hasError: error, running: open, skipped: skip)
    }
    #expect(eligible())
    #expect(!eligible(auto: false))
    #expect(!eligible(skip: item.release?.key))
    #expect(eligible(skip: "1.2:12"))
    #expect(!eligible(excluded: true))
    #expect(!eligible(error: true))
    #expect(!eligible(open: true, queue: true))
    #expect(eligible(auto: false, queue: true))
}

@Test func catalogRequiresExactIdentityAndChecksum() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let bundle = dir.appendingPathComponent("Figma.app")
    let contents = bundle.appendingPathComponent("Contents")
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let info = ["CFBundleIdentifier": "com.figma.Desktop", "CFBundleShortVersionString": "1.2.3"]
    try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
    let app = try #require(Inventory.inspect(bundle))
    #expect(app.source == .catalog)
    func check(_ name: String, digest: String, version: String = "1.3.4") throws -> Finding {
        let data = Data("""
        {"token":"figma","tap":"homebrew/cask","version":"\(version)","url":"https://example.com/release.zip",
        "sha256":"\(digest)","artifacts":[{"app":["\(name).app"]}]}
        """.utf8)
        return Finding(app: app, status: try Catalog.check(data, token: "figma", app: app))
    }
    let digest = String(repeating: "1", count: 64)
    #if arch(arm64)
    #expect(try check("Figma", digest: digest).canInstall)
    #endif
    #expect(try !check("Figma", digest: "no_check").canInstall)
    for version in ["1.3_beta1", "1.3,rc1", "1.3_1_preview", "1.3-alpha.1", "1.3,..", "1.3,1."] {
        #expect(try check("Figma", digest: digest, version: version).release == nil)
    }
    for version in ["1.3_1", "1.3,45.1"] {
        #expect(try check("Figma", digest: digest, version: version).release?.version == "1.3")
    }
    #expect(try !check("Other", digest: digest).canInstall)
}

@Test func receiptAndSetappOverrideEmbeddedUpdater() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    for path in ["Example.app","Setapp/Example.app"] {
        let bundle = dir.appendingPathComponent(path)
        let contents = bundle.appendingPathComponent("Contents")
        let receipts = contents.appendingPathComponent("_MASReceipt")
        try FileManager.default.createDirectory(at: receipts, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "sample.app", "SUFeedURL": "https://example.com/appcast.xml"]
        try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
        if path == "Example.app" { try Data().write(to: receipts.appendingPathComponent("receipt")) }
        #expect(Inventory.inspect(bundle)?.source == (path == "Example.app" ? .store : .setapp))
    }
}
