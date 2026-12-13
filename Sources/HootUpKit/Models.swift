import AppKit
import Darwin
import Foundation

public struct Issue: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

/// Only compare dotted decimal releases. Never silently turn a beta into a stable build.
struct Version: Comparable, Sendable {
    let parts: [Int]
    init?(_ value: String) {
        guard value.utf8.count <= 128 else { return nil }
        let cleaned = value.hasPrefix("Build ") ? String(value.dropFirst(6)) : value
        guard cleaned.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }) else { return nil }
        let fields = cleaned.split(separator: ".", maxSplits: 12, omittingEmptySubsequences: false)
        guard (1...12).contains(fields.count), fields.allSatisfy({ (1...19).contains($0.utf8.count) }) else { return nil }
        var numbers = fields.compactMap { Int($0) }
        guard numbers.count == fields.count else { return nil }
        while numbers.count > 1 && numbers.last == 0 { numbers.removeLast() }
        parts = numbers
    }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
    static var system: Self {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return Version("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")!
    }
}

public enum Source: String, Sendable, CaseIterable {
    case sparkle = "Sparkle", store = "App Store", catalog = "Cask catalog", brew = "Homebrew"
    case chrome = "Google"
    case xcode = "Xcode", setapp = "Setapp", system = "macOS", other = "In app"
}

public struct LocalApp: Identifiable, Sendable, Equatable {
    public var id: String { url.path }
    public let url: URL
    public let bundleID: String
    public let name: String
    public let version: String
    public let build: String
    public let source: Source
    public let cask: String?
    let feed: URL?
    let key: Data?
    let allowsAuto: Bool
    let signedFeed: Bool
    let bindFeed: Bool
    let wrapped: Bool
    let minimumOS: String?
    let executable: String?
    // Replacement can leave every version string intact. Include the
    // directory identity when comparing an offer to an On Quit approval.
    var installationID: UInt64? = nil
    static func exited(_ pid: pid_t) -> Bool {
        pid > 1 && Darwin.kill(pid, 0) != 0 && errno == ESRCH
    }

    var instances: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { !Self.exited($0.processIdentifier) }
    }
    public var isRunning: Bool {
        !instances.isEmpty
    }
}

enum Proof: Sendable, Equatable {
    case ed25519(key: Data, signature: Data)
    case sha256(String)
}
struct PackageFile: Sendable, Equatable {
    enum Kind: String, Sendable { case zip, dmg }
    let url: URL
    let proof: Proof
    let kind: Kind
    let size: Int64?
}

public struct Release: Sendable, Equatable {
    public let version: String
    public let build: String?
    public let notes: URL?
    let file: PackageFile?
    var manualReason: String? = nil
    var manualOnly = false
    var usesBuildAsVersion = false
    public internal(set) var intermediate = false
    public internal(set) var xcodeOptions: [XcodeCatalog.Option] = []
    public var size: Int64? { file?.size }
    public var key: String { version + ":" + (build ?? "") }
}

public enum Status: Equatable, Sendable {
    case update(Release), current, managed(String), failed(String)
    case advisory(String), recheck(String)
}

public struct Finding: Identifiable, Sendable, Equatable {
    public let app: LocalApp
    public var status: Status
    public var id: String { app.id }
    public var release: Release? {
        guard case let .update(item) = status else { return nil }
        return item
    }
    public var canInstall: Bool { release?.file != nil && release?.usesBuildAsVersion == false }
    public func isSkipped(version: String?) -> Bool {
        guard let release else { return false }
        return release.key == version
    }
    public func shouldInstall(automatic: Bool, excluded: Bool, explicitlyQueued: Bool,
                              hasError: Bool, running: Bool, skipped: String?) -> Bool {
        guard permitsAuto, !running, !isSkipped(version: skipped) else { return false }
        return explicitlyQueued || (automatic && !excluded && !hasError)
    }
    /// Never reuse a previous day's approval for an unattended installation.
    public static func isFreshForScheduling(_ checked: Date?, now: Date = Date()) -> Bool {
        guard let checked else { return false }
        return (0..<(24 * 60 * 60.0)).contains(now.timeIntervalSince(checked))
    }

    public func afterUpdate() -> Finding {
        guard let release, let next = Inventory.inspect(app.url), next.bundleID == app.bundleID,
              (try? Installer.verifyVersions(next, app: app, release: release)) != nil else {
            return Finding(app: app, status: .failed("Check again to refresh the installed version"))
        }
        return Finding(app: next, status: release.intermediate
                       ? .recheck("Installed a required update. Check for the next version.") : .current)
    }
    public var checked: Bool {
        if case .advisory = status { return true }
        return status == .current || release != nil
    }
    public var needsCheck: Bool { if case .recheck = status { true } else { false } }
    public var permitsAuto: Bool {
        guard let r = release, r.file != nil, app.allowsAuto, !r.manualOnly, !r.usesBuildAsVersion,
              let old = Version(app.version), let new = Version(r.version) else { return false }
        return old.parts.first == new.parts.first
    }
    public var detail: String {
        switch status {
        case .current: "Up to date"
        case .update(let r): r.manualReason ?? (permitsAuto ? "Ready to install" : "Requires review")
        case .managed(let message), .failed(let message), .advisory(let message), .recheck(let message): message
        }
    }
}

extension URL {
    static func web(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), host.utf8.count <= 253,
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return nil }
        // Only accept DNS names here and on redirects. This checks syntax, not DNS resolution.
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count > 1, let suffix = labels.last, suffix.first?.isLetter == true,
              !["local", "localhost", "internal", "lan", "arpa"].contains(String(suffix)),
              labels.allSatisfy({ label in
                  (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
                  label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }) else { return nil }
        return url
    }
}
