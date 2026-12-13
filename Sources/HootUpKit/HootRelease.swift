import Foundation

/// Self-updates are separate from normal app discovery. A signed appcast
/// describes exactly one release and pins its independently signed DMG.
public struct HootRelease: Equatable, Sendable {
    static let identifier = "com.juanjovn.HootUp"
    static let helper = "HootUpRelaunch"
    static let feedLimit = 16_384
    static let archiveLimit: Int64 = 64_000_000
    static let feedURL = URL(string: "https://raw.githubusercontent.com/juanjovn/hoot-up/main/Updates/appcast.xml")!
    public static let releases = URL(string: "https://github.com/juanjovn/hoot-up/releases")!
    // Ed25519 public verification key only. The private key lives in the release maintainer’s Keychain.
    static let publicKey = Data(base64Encoded: "1b4+VtudmIJz+Gu6kQDaY1f/GFm1LCCTbqdIT3yFr7c=")!
    static let invalid = Issue("Hoot-Up couldn’t verify the release. No changes were made.")
    public let version: String
    public let build: Int
    public let minimumOS: String
    let package: PackageFile
    let signedFeed: Data

    public var label: String { "\(version) (build \(build))" }
    public var notes: URL { Self.releases.appendingPathComponent("tag/v\(version)-build.\(build)") }
    public var size: Int64 { package.size ?? 0 }

    public static var installedLabel: String {
        let info = Bundle.main.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String,
              let number = info?["CFBundleVersion"] as? String else { return "Local build" }
        return "\(version) (build \(number))"
    }

    // Local builds and forks do not initiate release checks by default.
    public static var enabled: Bool {
        Bundle.main.bundleIdentifier == identifier &&
            Bundle.main.object(forInfoDictionaryKey: "HootUpOfficialRelease") as? Bool == true
    }

    public static var installed: Bool {
        enabled && InstallerDisk.isInstalled(Bundle.main.bundleURL)
    }

    public static func check() async throws -> HootRelease? {
        guard enabled, let installed = Bundle.main.infoDictionary,
              let version = installed["CFBundleShortVersionString"] as? String,
              let build = installed["CFBundleVersion"] as? String else { throw invalid }
        let feed = try await HTTPS.metadata(feedURL, lookup: .hootFeed)
        let result = try decode(feed)
        return try result.isNewer(than: version, build: build) ? result : nil
    }

    func isNewer(than current: String, build number: String) throws -> Bool {
        guard let currentBuild = Int(number), currentBuild > 0, number == String(currentBuild),
              let from = Version(current), let to = Version(version), let minimum = Version(minimumOS) else {
            throw Self.invalid
        }
        guard build > currentBuild else { return false }
        guard to >= from else { throw Self.invalid }
        guard minimum <= .system else { throw Issue("Hoot-Up \(version) needs macOS \(minimumOS) or later.") }
        return true
    }

    /// Authenticate the bytes *before* parsing any XML or trusting a URL.
    static func decode(_ data: Data, key: Data = publicKey) throws -> HootRelease {
        guard data.count <= feedLimit, key.count == 32,
              let payload = try? Sparkle.verifyFeed(data, key: key),
              let xml = String(data: payload, encoding: .utf8),
              !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY"),
              let document = try? XMLDocument(xmlString: xml, options: [.nodeLoadExternalEntitiesNever]),
              document.dtd == nil, let rss = document.rootElement(), rss.name == "rss" else { throw invalid }
        func single(_ name: String, in parent: XMLElement) throws -> XMLElement {
            let matches = parent.elements(forName: name)
            guard matches.count == 1, let only = matches.first else { throw invalid }
            return only
        }
        let channel = try single("channel", in: rss)
        guard try single("sparkle:bundleIdentifier", in: channel).stringValue == identifier else { throw invalid }
        let item = try single("item", in: channel)
        let enclosure = try single("enclosure", in: item)
        func field(_ name: String) throws -> String {
            guard let value = try single("sparkle:" + name, in: item).stringValue else { throw invalid }
            return value
        }
        let version = try field("shortVersionString")
        let number = try field("version")
        let minimum = try field("minimumSystemVersion")
        guard version.wholeMatch(of: /[0-9]+(?:\.[0-9]+){1,3}/) != nil, Version(version) != nil,
              minimum.wholeMatch(of: /[0-9]+(?:\.[0-9]+){1,2}/) != nil, Version(minimum) != nil,
              let build = Int(number), build > 0, String(build) == number,
              let bytes = enclosure.attribute(forName: "length")?.stringValue,
              let size = Int64(bytes), String(size) == bytes, (1...archiveLimit).contains(size),
              let encoded = enclosure.attribute(forName: "sparkle:edSignature")?.stringValue,
              let signature = Data(base64Encoded: encoded), signature.count == 64 else { throw invalid }
        let stem = "\(version)-build.\(number)"
        let url = releases.appendingPathComponent("download/v\(stem)/Hoot-Up-\(stem).dmg")
        guard enclosure.attribute(forName: "url")?.stringValue == url.absoluteString else { throw invalid }
        let package = PackageFile(url: url, proof: .ed25519(key: key, signature: signature), kind: .dmg, size: size)
        return HootRelease(version: version, build: build, minimumOS: minimum, package: package, signedFeed: data)
    }
}
