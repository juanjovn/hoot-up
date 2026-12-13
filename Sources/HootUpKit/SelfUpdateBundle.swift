import CryptoKit
import Darwin
import Foundation
import Security

/// The ad hoc preview trusts only a DMG authenticated by Hoot-Up's pinned
/// release key. Never use this exception for other apps or to replace an
/// existing Developer ID signature. macOS still evaluates the app at launch.
struct SelfUpdateBundle {
    let app: LocalApp
    let node: Installer.FileID
    let codeHash: Data
    private let developer: Installer.Signer?

    static let helperPath = ["Contents", "Helpers", HootRelease.helper]
    static let executablePath = ["Contents", "MacOS", "Hoot-Up"]
    static let unsafe = Issue("Couldn’t verify this copy of Hoot-Up. Use the official installer.")
    static let location = Issue("Run a writable copy of Hoot-Up from Applications to update it.")

    init(_ url: URL, replacing original: SelfUpdateBundle? = nil, expected: HootRelease? = nil) throws {
        guard url.resolvingSymlinksInPath().path == url.path,
              Installer.realFile(Self.executablePath, in: url), Installer.realFile(Self.helperPath, in: url),
              let found = Inventory.inspect(url), found.bundleID == HootRelease.identifier,
              found.executable == "Hoot-Up", !found.wrapped, found.source == .other,
              let info = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let properties = try? PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
              properties["HootUpOfficialRelease"] as? Bool == true,
              let digest = properties["HootUpRelaunchSHA256"] as? String else { throw Self.unsafe }
        let helper = url.appendingPathComponent(Self.helperPath.joined(separator: "/"))
        let values = try helper.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, (1...32_000_000).contains(values.fileSize ?? 0),
              try SHA256.hash(data: Data(contentsOf: helper)).map({ String(format: "%02x", $0) }).joined() == digest else {
            throw Self.unsafe
        }
        if let expected {
            guard found.build == String(expected.build), found.version == expected.version,
                  found.minimumOS == expected.minimumOS else { throw Self.unsafe }
        }
        for components in [Self.executablePath, Self.helperPath] {
            let file = url.appendingPathComponent(components.joined(separator: "/"))
            guard FileManager.default.isExecutableFile(atPath: file.path), Installer.supportsHost(file) else {
                throw Self.unsafe
            }
        }
        node = try Installer.FileID(url)
        app = found
        try Installer.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "--all-architectures", url.path],
                          "Hoot-Up’s code signature could not be verified.")
        let code = try Installer.signedCode(url)
        var metadata: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &metadata) == errSecSuccess,
              let info = metadata as? [String: Any], info[kSecCodeInfoIdentifier as String] as? String == HootRelease.identifier,
              let hash = info[kSecCodeInfoUnique as String] as? Data, !hash.isEmpty,
              let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value,
              flags & SecCodeSignatureFlags.runtime.rawValue != 0 else { throw Self.unsafe }
        codeHash = hash
        let adhoc = flags & SecCodeSignatureFlags.adhoc.rawValue != 0
        if adhoc {
            guard original?.developer == nil, info[kSecCodeInfoTeamIdentifier as String] == nil else { throw Self.unsafe }
            developer = nil
        } else {
            let signed = try Installer.validateSigner(at: url, matching: original?.developer?.requirement)
            if let old = original?.developer, old.team != signed.team { throw Self.unsafe }
            try Installer.run("/usr/sbin/spctl", ["--assess", "--type", "execute", url.path],
                              "macOS did not approve the signed Hoot-Up update.")
            developer = signed
        }
    }

    func confirm(at url: URL) throws {
        guard try Installer.FileID(url) == node else { throw Self.unsafe }
        let verified = try Self(url, replacing: self)
        guard verified.app.build == app.build, verified.app.version == app.version,
              verified.codeHash == codeHash, verified.node == node else { throw Self.unsafe }
    }

    func confirmDestination() throws {
        guard getuid() != 0, getuid() == geteuid(), InstallerDisk.isInstalled(app.url),
              Installer.canReplace(app), Inventory.caskLinks()[app.id] == nil else { throw Self.location }
        try confirm(at: app.url)
    }

    /// An open copy may have been replaced in Finder since launch. Its
    /// kernel-tracked code identity must still match our verified host.
    func confirmRunningHost(_ pid: pid_t) throws {
        var dynamic: SecCode?
        let status: OSStatus
        if pid == getpid() {
            status = SecCodeCopySelf([], &dynamic)
        } else {
            let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
            status = SecCodeCopyGuestWithAttributes(nil, attributes, [], &dynamic)
        }
        var metadata: CFDictionary?
        var running: SecStaticCode?
        guard status == errSecSuccess, let dynamic,
              SecCodeCheckValidity(dynamic, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(dynamic, [], &running) == errSecSuccess, let running,
              SecCodeCopySigningInformation(running, SecCSFlags(rawValue: kSecCSSigningInformation), &metadata) == errSecSuccess,
              let info = metadata as? [String: Any], info[kSecCodeInfoUnique as String] as? Data == codeHash else {
            throw Self.unsafe
        }
    }

    /// Neither IPC nor the feed supplies a destination. Both process paths
    /// must come from the same installed app, with no symlink aliases.
    static func authorize(host: URL, helper: URL) throws -> URL {
        let app = host.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard InstallerDisk.isInstalled(app),
              host.path == app.appendingPathComponent(executablePath.joined(separator: "/")).path,
              helper.path == app.appendingPathComponent(helperPath.joined(separator: "/")).path,
              host.resolvingSymlinksInPath().path == host.path, helper.resolvingSymlinksInPath().path == helper.path else {
            throw location
        }
        return app
    }

    static func executable(of pid: pid_t) throws -> URL {
        guard pid > 1 else { throw unsafe }
        var path = [UInt8](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &path, UInt32(path.count))
        guard length > 0, length < path.count,
              let text = String(bytes: path.prefix(Int(length)), encoding: .utf8), text.hasPrefix("/") else { throw unsafe }
        return URL(fileURLWithPath: text)
    }
}
