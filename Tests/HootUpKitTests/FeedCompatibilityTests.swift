import Foundation
import Testing
@testable import HootUpKit

private func checkFeed(_ items: String, installed: String = "1.8") throws -> Finding {
    let app = LocalApp(url: URL(fileURLWithPath: "/Applications/Sample.app"), bundleID: "test.sample",
                       name: "Sample", version: installed, build: installed, source: .sparkle, cask: nil,
                       feed: nil, key: Data(repeating: 3, count: 32), allowsAuto: true, signedFeed: false,
                       bindFeed: false, wrapped: false, minimumOS: nil, executable: "Sample")
    let data = Data("""
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
        <channel>\(items)</channel></rss>
        """.utf8)
    return Finding(app: app, status: try Sparkle.check(data, app: app))
}

private func fullRelease(_ version: String, rules: String = "") -> String {
    let signature = Data(repeating: 0, count: 64).base64EncodedString()
    return """
        <item>
          <sparkle:version>\(version)</sparkle:version>
          <sparkle:shortVersionString>\(version)</sparkle:shortVersionString>
          \(rules)
          <enclosure url="https://example.org/update.zip" sparkle:edSignature="\(signature)"/>
        </item>
        """
}

@Test func iTermStyleDottedBuildIsVisibleButNeverInstalledWithoutAMarketingVersion() throws {
    let signature = Data(repeating: 0, count: 64).base64EncodedString()
    let versions = ["3.6.11", "3.7.10"].map { version in
        """
        <item><title>Version \(version)</title>
        <sparkle:minimumSystemVersion>13</sparkle:minimumSystemVersion>
        <enclosure url="https://example.org/app.zip" sparkle:version="\(version)"
                   sparkle:edSignature="\(signature)" length="16384" type="application/octet-stream"/>
        </item>
        """
    }.joined()
    let next = try checkFeed(versions, installed: "3.7.9")
    #expect(next.release?.version == "Build 3.7.10")
    #expect(!next.canInstall && !next.permitsAuto)
    #expect(try checkFeed(versions, installed: "3.7.10").status == .current)
}

@Test func offersRequiredIntermediateBuildFirst() throws {
    let patch = fullRelease("1.9")
    let upgrade = fullRelease("2.0", rules: "<sparkle:minimumUpdateVersion>1.9</sparkle:minimumUpdateVersion>")
    for items in [patch + upgrade, upgrade + patch] {
        let next = try checkFeed(items)
        #expect(next.release?.version == "1.9")
        #expect(next.release?.intermediate == true)
        #expect(next.permitsAuto)
        let afterPatch = try checkFeed(items, installed: "1.9")
        #expect(afterPatch.release?.version == "2.0")
        #expect(afterPatch.release?.intermediate == false)
        #expect(afterPatch.canInstall && !afterPatch.permitsAuto)
    }
    let unavailable = try checkFeed(upgrade)
    #expect(unavailable.release?.version == "2.0")
    #expect(!unavailable.canInstall)
}

@Test func websiteAndInformationalReleasesPreventFalseCurrentResults() throws {
    let website = """
        <item><sparkle:version>1.9</sparkle:version><link>https://example.org/upgrade</link></item>
        """
    let information = fullRelease("1.9", rules: "<sparkle:informationalUpdate/>")
    for (item, expected) in [(website, "Build 1.9"), (information, "1.9")] {
        let result = try checkFeed(fullRelease("1.8") + item)
        #expect(result.release?.version == expected)
        #expect(!result.canInstall && !result.permitsAuto)
    }
    let unsafe = website.replacingOccurrences(of: "https://", with: "http://")
    #expect(throws: HootUpKit.Issue.self) { _ = try checkFeed(unsafe) }
}

@Test func missingMarketingVersionsAlwaysHandOffToPublisher() throws {
    let short = "<sparkle:shortVersionString>42</sparkle:shortVersionString>"
    for replacement in ["", "<sparkle:shortVersionString/>"] {
        let feed = fullRelease("42").replacingOccurrences(of: short, with: replacement)
        let result = try checkFeed(feed)
        let release = try #require(result.release)
        #expect(release.build == "42")
        #expect(release.version == "Build 42")
        #expect(release.usesBuildAsVersion && release.manualOnly)
        #expect(result.detail.contains("own updater"))
        #expect(!result.canInstall && !result.permitsAuto)
    }
}

@Test func publisherCanLimitInformationalHandoffToSpecificBuilds() throws {
    let conditional = fullRelease("1.9", rules: """
        <sparkle:informationalUpdate>
            <sparkle:version>1.8</sparkle:version>
            <sparkle:belowVersion>1.7</sparkle:belowVersion>
        </sparkle:informationalUpdate>
        """)
    #expect(try !checkFeed(conditional, installed: "1.6").canInstall)
    #expect(try checkFeed(conditional, installed: "1.7").canInstall)
    #expect(try !checkFeed(conditional, installed: "1.8").canInstall)
    let unknown = fullRelease("1.9", rules: "<sparkle:informationalUpdate><custom>1</custom></sparkle:informationalUpdate>")
    #expect(try !checkFeed(unknown).canInstall)
}
