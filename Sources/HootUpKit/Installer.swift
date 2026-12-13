import AppKit
import CryptoKit
import Darwin
import Foundation
import Security

public struct ReplacementDenied: LocalizedError, Sendable {
    public var errorDescription: String? {
        "macOS denied access. Check App Management, then retry or use the app’s own updater."
    }
}

public enum Installer {
    public typealias Update = @Sendable (String) async -> Void
    private static var fm: FileManager { .default }

    /// Validate the download and exercise replacement on a disposable copy.
    public static func verify(_ item: Finding, progress: Update = { _ in }) async throws {
        try await process(item, install: false, progress: progress)
    }

    public static func install(_ item: Finding, progress: Update = { _ in }) async throws {
        try await process(item, install: true, progress: progress)
    }

    private static func process(_ item: Finding, install: Bool, progress: Update) async throws {
        guard let release = item.release, let file = release.file,
              item.app.source == .sparkle || item.app.source == .catalog else {
            throw Issue("Use the app’s own updater.")
        }
        let app = item.app
        try preflight(app, installing: install)
        let original = try validateSigner(at: app.url)
        let originalNode = try fm.attributesOfItem(atPath: app.url.path)[.systemFileNumber] as? NSNumber
        let scratch = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("Hoot-Up-" + UUID().uuidString)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: scratch) }

        let archive = scratch.appendingPathComponent("release." + file.kind.rawValue)
        await progress("Downloading")
        let (temp, response) = try await HTTPS.download(file)
        defer { try? fm.removeItem(at: temp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Issue("Download unavailable. Try again later.") }
        try fm.moveItem(at: temp, to: archive)
        try Task.checkCancellation()
        await progress("Checking download")
        try verifyArchive(archive, file)
        try Task.checkCancellation()
        await progress("Unpacking")
        let candidate = try stage(file.kind, archive: archive, directory: scratch, app: app)
        await progress("Verifying app")
        try verifyCandidate(candidate, app: app, release: release, original: original)
        try Task.checkCancellation()
        guard install else {
            await progress("Testing replacement on a copy")
            let copy = scratch.appendingPathComponent("trial.app")
            try fm.copyItem(at: app.url, to: copy)
            let before = Inventory.inspect(candidate)?.build
            try swap(copy, candidate)
            guard Inventory.inspect(copy)?.build == before, Inventory.inspect(candidate)?.build == app.build else {
                throw Issue("The test exchange failed.")
            }
            return
        }
        await progress("Installing")
        let backups = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                 appropriateFor: nil, create: true).appendingPathComponent("Hoot-Up/Backups")
        try commit(candidate, to: app.url, backups: backups, recheck: {
            let current = try validateSigner(at: app.url)
            let currentNode = try fm.attributesOfItem(atPath: app.url.path)[.systemFileNumber] as? NSNumber
            guard originalNode != nil, originalNode == currentNode, original.hash == current.hash else {
                throw Issue("The app changed. Check again.")
            }
            try preflight(app, installing: true)
        }, trash: { try fm.trashItem(at: $0, resultingItemURL: nil) })
        NSWorkspace.shared.noteFileSystemChanged(app.url.path)
    }

    /// Swap directly into a persistent recovery location. A failure before the swap
    /// leaves the original intact. A failure after it must never discard the old copy.
    static func commit(_ candidate: URL, to installed: URL, backups: URL,
                       recheck: () throws -> Void, trash: (URL) throws -> Void) throws {
        let folder = backups.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let backup = folder.appendingPathComponent(installed.lastPathComponent)
        try fm.createDirectory(at: backups, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            // A rename keeps the verified bundle intact and refuses a cross-volume copy.
            guard renamex_np(candidate.path, backup.path, UInt32(RENAME_EXCL)) == 0 else {
                throw Issue("Couldn’t prepare a safe backup. Use the app’s own updater.")
            }
            try recheck()
            try Task.checkCancellation()
            try swap(installed, backup)
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
        do { try trash(backup) }
        catch { return } // The old app is already in Backups.
        _ = rmdir(folder.path)
    }

    static func swap(_ a: URL, _ b: URL) throws {
        guard renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 else {
            throw swapError(errno)
        }
    }

    static func swapError(_ code: Int32) -> any Error {
        if code == EACCES || code == EPERM { return ReplacementDenied() }
        return Issue("macOS couldn’t replace the app. Check again or use the app’s own updater.")
    }

    static func canReplace(_ app: LocalApp) -> Bool {
        let parent = app.url.deletingLastPathComponent().path
        let owner = try? fm.attributesOfItem(atPath: app.url.path)[.ownerAccountID] as? NSNumber
        return Inventory.roots.contains(where: { $0.path == parent }) &&
            owner?.uint32Value == getuid() && fm.isWritableFile(atPath: parent)
    }

    static func preflight(_ app: LocalApp, installing: Bool) throws {
        guard Inventory.roots.contains(where: { $0.path == app.url.deletingLastPathComponent().path }),
              app.url.resolvingSymlinksInPath().path == app.url.path,
              Inventory.inspect(app.url, cask: Inventory.caskLinks()[app.id]) == app else {
            throw Issue("The app changed since the last check. Check again.")
        }
        if installing {
            guard canReplace(app) else {
                throw Issue("Use the app’s updater. This copy requires administrator access.")
            }
            guard !app.isRunning else { throw Issue("Quit \(app.name) before installing.") }
        }
    }

    static func verifyArchive(_ url: URL, _ file: PackageFile) throws {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, Int64(size) <= HTTPS.maxArchiveSize, file.size == nil || file.size == Int64(size) else {
            throw Issue("Unexpected download size.")
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let valid: Bool
        switch file.proof {
        case .ed25519(let key, let signature):
            valid = try Curve25519.Signing.PublicKey(rawRepresentation: key).isValidSignature(signature, for: data)
        case .sha256(let digest):
            valid = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == digest
        }
        guard valid else { throw Issue("The download failed verification. Check for a newer release.") }
    }

    private static func run(_ path: String, _ arguments: [String], _ failure: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Issue(failure) }
    }

    // macOS may alias /private/var and /var outside our temporary folder.
    // Only the bundle and its internal path components must be real entries.
    static func realFile(_ components: [String], in root: URL) -> Bool {
        var current = root
        for component in components {
            current.appendPathComponent(component)
            guard (try? current.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { return false }
        }
        return true
    }

    private static func stage(_ kind: PackageFile.Kind, archive: URL, directory: URL, app: LocalApp) throws -> URL {
        let folder = directory.appendingPathComponent("contents")
        let staged = directory.appendingPathComponent(app.url.lastPathComponent)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        var mounted = false
        defer {
            if mounted {
                try? run("/usr/bin/hdiutil", ["detach", folder.path], "Couldn’t eject the disk image.")
            }
        }
        switch kind {
        case .zip:
            try run("/usr/bin/ditto", ["-x", "-k", archive.path, folder.path], "Couldn’t unpack this ZIP file.")
        case .dmg:
            try run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen",
                                         "-mountpoint", folder.path, archive.path], "Couldn’t mount the disk image.")
            mounted = true
        }
        let candidates = Inventory.contents(folder).filter { bundle in
            return bundle.pathExtension == "app" &&
                (try? bundle.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false &&
                realFile(["Contents", "Info.plist"], in: bundle) && Inventory.inspect(bundle)?.bundleID == app.bundleID
        }
        guard candidates.count == 1, let bundle = candidates.first else {
            throw Issue("No single matching app in the download. Use the app’s updater.")
        }
        if mounted {
            try fm.copyItem(at: bundle, to: staged)
            try run("/usr/bin/hdiutil", ["detach", folder.path], "Couldn’t eject the disk image.")
            mounted = false
        } else {
            try fm.moveItem(at: bundle, to: staged)
        }
        return staged
    }

    static func verifyVersions(_ next: LocalApp, app: LocalApp, release: Release) throws {
        guard let current = Version(app.version), let target = Version(next.version), target >= current else {
            throw Issue("Unexpected app version in the download.")
        }
        if let build = release.build {
            let buildOnly = release.usesBuildAsVersion && release.manualOnly && release.version == build
            guard next.build == build, let before = Version(app.build), let after = Version(next.build), after > before,
                  buildOnly || target == Version(release.version) else {
                throw Issue("Unexpected build in the download.")
            }
        } else if target != Version(release.version) || target <= current {
            throw Issue("The catalog version changed. Check again.")
        }
        if let min = next.minimumOS {
            guard let minimum = Version(min), minimum <= .system else {
                throw Issue("This version requires macOS \(min).")
            }
        }
    }

    static func supportsHost(_ executable: URL) -> Bool {
        #if arch(arm64)
        let architecture = CPU_TYPE_ARM64
        #else
        let architecture = CPU_TYPE_X86_64
        #endif
        let slices = CFBundleCopyExecutableArchitecturesForURL(executable as CFURL) as? [NSNumber]
        return slices?.contains(NSNumber(value: architecture)) == true
    }

    private static func verifyCandidate(_ url: URL, app: LocalApp, release: Release, original: Signer) throws {
        guard let next = Inventory.inspect(url), next.bundleID == app.bundleID, !next.wrapped,
              next.source != .store, let executable = next.executable, !executable.isEmpty, !executable.contains("/") else {
            throw Issue("The update doesn’t match the installed app.")
        }
        try verifyVersions(next, app: app, release: release)
        let path = url.appendingPathComponent("Contents/MacOS").appendingPathComponent(executable)
        guard realFile(["Contents", "MacOS", executable], in: url), fm.isExecutableFile(atPath: path.path),
              supportsHost(path) else {
            throw Issue("This build doesn’t match your Mac’s processor.")
        }
        guard try validateSigner(at: url, matching: original.requirement).team == original.team else {
            throw Issue("The update is signed by a different team.")
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", url.path], "Code signature validation failed.")
        try run("/usr/sbin/spctl", ["--assess", "--type", "execute", url.path], "macOS didn’t approve this update.")
    }

    private static func signedCode(_ url: URL) throws -> SecStaticCode {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else {
            throw Issue("Couldn’t read this app’s signature.")
        }
        return code
    }

    private struct Signer {
        let team: String
        let hash: Data
        let requirement: SecRequirement
    }

    private static func validateSigner(at url: URL, matching original: SecRequirement? = nil) throws -> Signer {
        let code = try signedCode(url)
        let developerID = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        var req: SecRequirement?
        var designated: SecRequirement?
        var metadata: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures)
        guard SecRequirementCreateWithString(developerID as CFString, [], &req) == errSecSuccess, let req,
              SecStaticCodeCheckValidity(code, flags, req) == errSecSuccess,
              SecCodeCopyDesignatedRequirement(code, [], &designated) == errSecSuccess, let designated,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &metadata) == errSecSuccess,
              let info = metadata as? [String: Any],
              let hash = info[kSecCodeInfoUnique as String] as? Data, !hash.isEmpty,
              let team = info[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty,
              original == nil || SecStaticCodeCheckValidity(code, flags, original) == errSecSuccess else {
            throw Issue("Couldn’t verify the developer’s signature. Use the app’s own updater.")
        }
        return Signer(team: team, hash: hash, requirement: designated)
    }
}
