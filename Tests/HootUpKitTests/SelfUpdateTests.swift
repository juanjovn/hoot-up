import CryptoKit
import Foundation
import Testing
@testable import HootUpKit

private struct SignedFixture {
    let key = Curve25519.Signing.PrivateKey()
    let archive = Data("fixture".utf8)
    var verifier: Data { key.publicKey.rawRepresentation }

    func feed(_ change: (String) -> String = { $0 }) throws -> Data {
        let signature = try key.signature(for: archive).base64EncodedString()
        let item = """
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
        <channel><sparkle:bundleIdentifier>com.juanjovn.HootUp</sparkle:bundleIdentifier>
        <item><sparkle:shortVersionString>1.0</sparkle:shortVersionString>
        <sparkle:version>8</sparkle:version><sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
        <enclosure url="https://github.com/juanjovn/hoot-up/releases/download/v1.0-build.8/Hoot-Up-1.0-build.8.dmg"
        length="\(archive.count)" sparkle:edSignature="\(signature)" type="application/octet-stream"/>
        </item></channel></rss>
        """
        let body = Data(change(item).utf8)
        let proof = try key.signature(for: body).base64EncodedString()
        return body + Data("<!-- sparkle-signatures:\nedSignature: \(proof)\nlength: \(body.count)\n-->\n".utf8)
    }
}

@Test func selfUpdatesAuthenticateTheFeedAndTheExactArchiveIndependently() throws {
    let fixture = SignedFixture()
    let feed = try fixture.feed()
    let offer = try HootRelease.decode(feed, key: fixture.verifier)
    #expect(offer.label == "1.0 (build 8)")
    #expect(offer.notes.absoluteString == "https://github.com/juanjovn/hoot-up/releases/tag/v1.0-build.8")
    #expect(offer.size == Int64(fixture.archive.count))
    #expect(offer.signedFeed == feed)
    #expect(throws: HootUpKit.Issue.self) { try HootRelease.decode(feed) }
    #expect(throws: HootUpKit.Issue.self) { try HootRelease.decode(feed, key: Data()) }
    var altered = feed
    altered[10] ^= 1
    #expect(throws: HootUpKit.Issue.self) { try HootRelease.decode(altered, key: fixture.verifier) }
    #expect(throws: HootUpKit.Issue.self) { try HootRelease.decode(feed + Data("extra".utf8), key: fixture.verifier) }

    let directory = try Installer.temporaryFolder()
    defer { Installer.cleanup(directory) }
    let archive = directory.appendingPathComponent("release.dmg")
    try fixture.archive.write(to: archive)
    try Installer.verifyArchive(archive, offer.package)
    var wrong = fixture.archive
    wrong[0] ^= 1
    try wrong.write(to: archive)
    #expect(throws: HootUpKit.Issue.self) { try Installer.verifyArchive(archive, offer.package) }
    try fixture.archive.dropLast().write(to: archive)
    #expect(throws: HootUpKit.Issue.self) { try Installer.verifyArchive(archive, offer.package) }
}

@Test func rejectSignedButInapplicableOrAmbiguousReleases() throws {
    let fixture = SignedFixture()
    for (a, b) in [
        ("com.juanjovn.HootUp", "org.example.Other"),
        ("github.com", "github.com.example.org"),
        ("github.com", "github.com:443"),
        ("juanjovn/hoot-up", "another/hoot-up"),
        ("https://", "http://"),
        ("build.8.dmg", "build.8.dmg?alternate=1"),
        ("build.8.dmg", "build.8.zip"),
        ("build.8.dmg", "build.9.dmg"),
        ("<item>", "<item/><item>"),
        ("<enclosure ", "<enclosure/><enclosure "),
        ("<sparkle:version>", "<sparkle:version>8</sparkle:version><sparkle:version>"),
        (">8</", ">08</"), (">8</", ">0</"), (">1.0</", ">1.0beta</"),
        ("15.0", "15.x"), ("edSignature=", "other="),
        ("length=\"7\"", "length=\"0\""), ("length=\"7\"", "length=\"64000001\""),
        ("<rss ", "<!DOCTYPE rss><rss "),
        ("</channel>", String(repeating: " ", count: HootRelease.feedLimit) + "</channel>")
    ] {
        let bytes = try fixture.feed { $0.replacingOccurrences(of: a, with: b) }
        #expect(throws: HootUpKit.Issue.self) { try HootRelease.decode(bytes, key: fixture.verifier) }
    }
}

@Test func selfUpdateRequiresIncreasingBuildAndCompatibleVersion() throws {
    let fixture = SignedFixture()
    let offer = try HootRelease.decode(fixture.feed(), key: fixture.verifier)
    #expect(try offer.isNewer(than: "1.0", build: "7"))
    #expect(try !offer.isNewer(than: "1.0", build: "8"))
    #expect(try !offer.isNewer(than: "1.0", build: "9"))
    #expect(try !offer.isNewer(than: "0.9", build: "9"))
    #expect(throws: HootUpKit.Issue.self) { try offer.isNewer(than: "2.0", build: "7") }
    for build in ["0", "07", "7.0", "", "preview"] {
        #expect(throws: HootUpKit.Issue.self) { try offer.isNewer(than: "1.0", build: build) }
    }
    let future = try fixture.feed { $0.replacingOccurrences(of: "15.0", with: "999.0") }
    let incompatible = try HootRelease.decode(future, key: fixture.verifier)
    #expect(throws: HootUpKit.Issue.self) { try incompatible.isNewer(than: "1.0", build: "7") }
}

@Test func selfUpdateRequestsStayOnTheReleaseChannel() {
    #expect(!HootRelease.enabled)
    #expect(HTTPS.permits(HootRelease.feedURL, lookup: .hootFeed))
    #expect(!HTTPS.permits(HootRelease.feedURL.appendingPathComponent("other"), lookup: .hootFeed))
    #expect(!HTTPS.permits(HootRelease.feedURL, lookup: .hootArchive))
    #expect(!HTTPS.permits(HootRelease.releases, lookup: .hootFeed))
    #expect(HTTPS.permits(HootRelease.releases, lookup: .hootArchive))
    #expect(HTTPS.permits(URL(string: "https://release-assets.githubusercontent.com/file?signature=1"), lookup: .hootArchive))
    for address in ["http://github.com", "https://github.com:444", "https://github.com.example.org",
                    "https://example.org@github.com", "https://release-assets.githubusercontent.com.example.org",
                    "https://github.com/" + String(repeating: "a", count: 8192)] {
        #expect(!HTTPS.permits(URL(string: address), lookup: .hootArchive))
    }
}

@Test func relaunchAcknowledgementIsBoundToTheRequestBuildAndProcess() throws {
    let directory = try Installer.temporaryFolder()
    defer { Installer.cleanup(directory) }
    let receipt = try RestartReceipt(directory: directory, build: "8")
    let message = try RestartReceipt.readyMessage(in: directory)
    #expect(RestartReceipt.readyID(message) == receipt.id)
    #expect(receipt.arguments == ["--hoot-relaunched", receipt.id.uuidString])
    for invalid in ["ready", "ready ", "ready " + directory.path, message + " extra",
                    "ready 00000000-0000-0000-0000-00000000000a",
                    "other " + receipt.id.uuidString] {
        #expect(RestartReceipt.readyID(invalid) == nil)
    }
    #expect(!receipt.received(from: 123))
    #expect(RestartReceipt.acknowledge(["--hoot-relaunched", directory.path], build: "8", pid: 123) == nil)
    #expect(RestartReceipt.acknowledge(receipt.arguments + ["extra"], build: "8", pid: 123) == nil)
    #expect(RestartReceipt.acknowledge(receipt.arguments, build: "7", pid: 123) == nil)
    let response = try #require(RestartReceipt.acknowledge(receipt.arguments, build: "8", pid: 123))
    #expect(RestartReceipt.acknowledge(receipt.arguments, build: "8", pid: 124) == nil)
    #expect(!receipt.received(from: 124))
    #expect(receipt.received(from: 123))
    #expect(!response.consume(123))
    #expect(throws: HootUpKit.Issue.self) { try receipt.confirm(124) }
    try receipt.confirm(123)
    #expect(!response.consume(124))
    #expect(!receipt.finished(123))
    #expect(response.consume(123))
    #expect(receipt.finished(123))
    let nested = directory.appendingPathComponent(directory.lastPathComponent)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
    #expect(throws: HootUpKit.Issue.self) { try RestartReceipt(directory: nested, build: "8") }
}

@Test func slowVerificationHonorsAnExplicitQuitOnlyFromTheAcknowledgedLaunch() throws {
    let directory = try Installer.temporaryFolder()
    defer { Installer.cleanup(directory) }
    let receipt = try RestartReceipt(directory: directory, build: "8")
    RestartReceipt.recordQuit(receipt.arguments, build: "8", pid: 123)
    _ = try #require(RestartReceipt.acknowledge(receipt.arguments, build: "8", pid: 123))
    #expect(!receipt.quitNormally(123))
    RestartReceipt.recordQuit(receipt.arguments, build: "7", pid: 123)
    RestartReceipt.recordQuit(receipt.arguments, build: "8", pid: 124)
    #expect(!receipt.quitNormally(124))
    #expect(!receipt.quitNormally(123))
    RestartReceipt.recordQuit(receipt.arguments, build: "8", pid: 123)
    #expect(receipt.quitNormally(123))
    #expect(!receipt.quitNormally(124))
}

@Test func missingAppKitSnapshotCannotAuthorizeRestoringOverALiveProcess() {
    #expect(!SelfUpdateHelper.canRestore(launchedPID: getpid(), running: false))
    #expect(!SelfUpdateHelper.canRestore(launchedPID: nil, running: true))
    #expect(!SelfUpdateHelper.canRestore(launchedPID: -1, running: false))
    #expect(SelfUpdateHelper.canRestore(launchedPID: nil, running: false))
}

@Test func relaunchHelperOnlyAcceptsItsOwnInstalledHost() throws {
    let root = URL(fileURLWithPath: "/Applications/Trial-\(UUID().uuidString).app")
    let host = root.appendingPathComponent("Contents/MacOS/Hoot-Up")
    let helper = root.appendingPathComponent("Contents/Helpers/HootUpRelaunch")
    #expect(try SelfUpdateBundle.authorize(host: host, helper: helper).path == root.path)
    #expect(throws: HootUpKit.Issue.self) { try SelfUpdateBundle.authorize(host: helper, helper: host) }
    #expect(throws: HootUpKit.Issue.self) {
        try SelfUpdateBundle.authorize(host: host, helper: URL(fileURLWithPath: "/Applications/Other.app/Contents/Helpers/HootUpRelaunch"))
    }
    #expect(throws: HootUpKit.Issue.self) { try SelfUpdateBundle.executable(of: 1) }
}

@Test func checkedInAppcastVerifiesWithTheShippingKey() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let feed = root.appendingPathComponent("Updates/appcast.xml")
    // Source archives and forks can omit the public channel.
    guard FileManager.default.fileExists(atPath: feed.path) else { return }
    let published = try HootRelease.decode(Data(contentsOf: feed))
    #expect(try !published.isNewer(than: published.version, build: String(published.build)))
    #expect(HTTPS.permits(published.package.url, lookup: .hootArchive))
}
