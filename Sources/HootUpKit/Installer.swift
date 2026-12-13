import AppKit
import CryptoKit
import Darwin
import Foundation
import Security

public struct RecoveryRequired: LocalizedError, Sendable {
    public let folder: String
    public var errorDescription: String? {
        "The exchange completed, but verification failed. Automatic updates are off. Check the app and recovery copy in ~/Library/Application Support/Hoot-Up/Backups/\(folder)."
    }
}

public enum PreviousCopy: Sendable, Equatable {
    case archived(SavedVersion)
    case trashed
    case discarded
    case archiveUnavailable
    case retained(String)
    case cleanupIncomplete(String)

    public var note: String? {
        switch self {
        case .archived: nil
        case .trashed: "Previous copy moved to Trash."
        case .discarded: "Previous copy deleted after verification."
        case .archiveUnavailable: "Couldn’t save an archive. Previous copy moved to Trash."
        case .retained(let id): "Previous copy kept in ~/Library/Application Support/Hoot-Up/Backups/\(id)."
        case .cleanupIncomplete(let id): "Cleanup failed. Files in ~/Library/Application Support/Hoot-Up/Backups/\(id) may be incomplete."
        }
    }
}

public struct ReplacementDenied: LocalizedError, Sendable {
    var failedToReopen = false
    public var errorDescription: String? {
        if failedToReopen {
            return "macOS denied access. Check App Management and the original copy in Applications before reopening it."
        }
        return "macOS denied access. Check App Management, then retry or use the app’s own updater."
    }
}

public enum Installer {
    public typealias Update = @Sendable (String) async -> Void
    private static var fm: FileManager { .default }

    /// Validate the download and exercise replacement on a disposable copy.
    public static func verify(_ item: Finding, progress: Update = { _ in }) async throws {
        _ = try await process(InstallPlan(item), gate: nil, policy: .trash, approved: { true },
                              access: { _ in }, progress: progress)
    }

    static func install(_ plan: InstallPlan, policy: PreviousVersionPolicy, gate: CommitGate,
                        approved: @Sendable () async -> Bool, access: UpdateBatch.Access,
                        progress: Update) async throws -> Installation {
        guard let result = try await process(plan, gate: gate, policy: policy, approved: approved,
                                             access: access, progress: progress) else {
            throw Issue("The app was not installed.")
        }
        return result
    }

    private static func process(_ plan: InstallPlan, gate: CommitGate?, policy: PreviousVersionPolicy,
                                approved: @Sendable () async -> Bool, access: UpdateBatch.Access,
                                progress: Update) async throws -> Installation? {
        let item = plan.item
        guard let release = item.release, !release.usesBuildAsVersion, let file = release.file,
              item.app.source == .sparkle || item.app.source == .catalog else {
            throw Issue("Use the app’s own updater.")
        }
        let app = item.app
        try preflight(app, installing: gate != nil, allowingOpen: plan.reopen != nil)
        let original = try validateSigner(at: app.url)
        let originalNode = try FileID(app.url)
        let scratch = try temporaryFolder()
        defer { cleanup(scratch) }

        let archive = scratch.appendingPathComponent("release." + file.kind.rawValue)
        await progress("Downloading")
        let budget = try downloadBudget(available: availableBytes(scratch), declaredSize: file.size)
        let (temp, response) = try await HTTPS.download(file, budget: budget)
        defer { try? fm.removeItem(at: temp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Issue("Download unavailable. Try again later.") }
        let actualSize = try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let actualSize, Int64(actualSize) <= budget else { throw Issue("Download exceeded the available space.") }
        try fm.moveItem(at: temp, to: archive)
        try Task.checkCancellation()
        await progress("Checking download")
        try verifyArchive(archive, file)
        try Task.checkCancellation()
        await progress("Unpacking")
        let candidate = try stage(file.kind, archive: archive, directory: scratch, app: app)
        await progress("Verifying app")
        let verified = try verifyCandidate(candidate, app: app, original: original) {
            try verifyVersions($0, app: app, release: release)
        }
        try Task.checkCancellation()
        guard let gate else {
            await progress("Testing replacement on a copy")
            let copy = scratch.appendingPathComponent("trial.app")
            try run("/usr/bin/ditto", [app.url.path, copy.path], "Couldn’t create a test copy.", writingTo: copy)
            try verified.confirm(at: candidate)
            try swap(copy, candidate)
            try verified.confirm(at: copy)
            guard Inventory.inspect(candidate)?.build == app.build else {
                throw Issue("The test exchange failed.")
            }
            return nil
        }
        let installed = VerifiedUpdate(node: originalNode, app: app, signer: original)
        await progress("Ready")
        return try await gate.serial {
            try Task.checkCancellation()
            try preflight(app, installing: true, allowingOpen: plan.reopen != nil)
            try installed.confirm(at: app.url)
            try verified.confirm(at: candidate)
            try checkSpace(available: availableBytes(scratch))
            guard await approved() else { throw Issue("Update choices changed. Review the update again.") }
            if let request = plan.reopen {
                await progress("Waiting for Quit")
                try await request.quit(item)
            }
            let previous: PreviousCopy
            do {
                try Task.checkCancellation()
                guard await approved() else { throw Issue("Update choices changed. Review the update again.") }
                await progress("Installing")
                previous = try await replace(installed, with: verified, store: .standard, scratch: scratch,
                                             saving: policy == .archive ? release : nil, discard: policy == .discard,
                                             progress: progress) {
                    if let checked = plan.checked, !Finding.isFreshForScheduling(checked) {
                        throw Issue("The update check expired. Check again before installing.")
                    }
                }
                // Commit order can differ from the order download tasks finish
                // cleaning up their staging directories.
                await access(true)
            } catch {
                if error is ReplacementDenied { await access(false) }
                if let request = plan.reopen, !(error is RecoveryRequired) {
                    await progress("Reopening original")
                    guard await reopen(request, verified: installed, at: app.url) else {
                        if error is ReplacementDenied { throw ReplacementDenied(failedToReopen: true) }
                        throw Issue("Update stopped. Check the original copy in Applications before reopening it.")
                    }
                }
                throw error
            }
            var warning: String?
            if let request = plan.reopen {
                await progress("Reopening")
                if !(await reopen(request, verified: verified, at: app.url)) {
                    warning = ReopenRequest.couldNotReopen.localizedDescription
                }
            }
            return Installation(previous: previous, reopenWarning: warning)
        }
    }

    private static func reopen(_ request: ReopenRequest, verified: VerifiedUpdate, at path: URL) async -> Bool {
        do {
            try verified.confirm(at: path)
            guard let app = Inventory.inspect(path) else { return false }
            try await Task { @MainActor in try await request.reopen(app) }.value
            return true
        } catch { return false }
    }

    static func temporaryFolder() throws -> URL {
        let url = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("Hoot-Up-" + UUID().uuidString)
        try fm.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return url
    }

    // Both rename operations preserve file IDs. Use lstat to reject a substituted link.
    struct FileID: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t

        init(_ url: URL) throws {
            var entry = stat()
            guard lstat(url.path, &entry) == 0, (entry.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
                throw Issue("Couldn’t confirm the app’s location.")
            }
            device = entry.st_dev
            inode = entry.st_ino
        }
    }

    /// Swap directly into a persistent recovery location. A failure before the swap
    /// leaves the original intact. A failure after it must never discard the old copy.
    static func commit(_ candidate: URL, to installed: URL, backups: URL,
                       recheck: () throws -> Void, confirm: (URL) throws -> Void) throws -> URL {
        let prior = try FileID(installed)
        let replacement = try FileID(candidate)
        let folder = backups.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let backup = folder.appendingPathComponent(installed.lastPathComponent)
        try fm.createDirectory(at: backups, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            // A rename keeps the verified bundle intact and refuses a cross-volume copy.
            guard renamex_np(candidate.path, backup.path, UInt32(RENAME_EXCL)) == 0 else {
                throw Issue("Couldn’t prepare a safe backup. Use the app’s own updater.")
            }
            try confirm(backup)
            try recheck()
            guard try FileID(backup) == replacement, try FileID(installed) == prior else {
                throw Issue("The app changed before installation. Check again.")
            }
            try Task.checkCancellation()
            try swap(installed, backup)
        } catch {
            // Only our candidate is disposable. A concurrent change to the
            // backup path must not make us delete a different app or files.
            if (try? FileID(backup)) == replacement { try? fm.removeItem(at: backup) }
            _ = rmdir(folder.path)
            throw error
        }
        // Never undo a concurrent update or discard the recovery copy on uncertainty.
        do {
            try confirm(installed)
            guard try FileID(installed) == replacement, try FileID(backup) == prior else {
                throw Issue("The app changed during installation.")
            }
        } catch {
            throw RecoveryRequired(folder: folder.lastPathComponent)
        }
        return backup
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

    static func preflight(_ app: LocalApp, installing: Bool, allowingOpen: Bool = false) throws {
        guard Inventory.roots.contains(where: { $0.path == app.url.deletingLastPathComponent().path }),
              app.url.resolvingSymlinksInPath().path == app.url.path,
              Inventory.inspect(app.url, cask: Inventory.caskLinks()[app.id]) == app else {
            throw Issue("The app changed since the last check. Check again.")
        }
        if installing {
            guard canReplace(app) else {
                throw Issue("Use the app’s updater. This copy requires administrator access.")
            }
            guard allowingOpen || !app.isRunning else { throw Issue("Quit \(app.name) before installing.") }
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

    private static let reserve: Int64 = 512_000_000

    static func downloadBudget(available: Int64, declaredSize: Int64?) throws -> Int64 {
        try checkSpace(available: available, required: declaredSize ?? 1)
        return min(available - reserve, HTTPS.maxArchiveSize)
    }

    // Check the volume reserve on every sample. When combined writes cross
    // the growth limit, count only this command's own fresh output.
    static func checkSpace(available: Int64, required: Int64 = 0, initial: Int64? = nil, output: URL? = nil) throws {
        guard available >= reserve, required >= 0, required <= available - reserve else {
            throw Issue("Free up space on this Mac before trying again.")
        }
        if let initial, initial - available > 8_000_000_000 {
            if let output, withinOutputLimit(output, limit: 8_000_000_000) { return }
            throw Issue("Unpacking used too much disk space. Use the app’s own updater.")
        }
    }

    static func withinOutputLimit(_ root: URL, limit: Int64) -> Bool {
        var remaining = limit
        var info = stat()
        guard lstat(root.path, &info) == 0 else { return errno == ENOENT }
        if info.st_mode & S_IFMT == S_IFREG { return info.st_size <= remaining }
        guard info.st_mode & S_IFMT == S_IFDIR else { return false }
        let volume = info.st_dev
        var readable = true
        guard let cursor = fm.enumerator(at: root, includingPropertiesForKeys: [],
                                         errorHandler: { _, _ in readable = false; return false }) else { return false }
        var count = 0
        for case let file as URL in cursor {
            count += 1
            guard count <= 500_000, lstat(file.path, &info) == 0, info.st_dev == volume else { return false }
            // The enumerator does not follow symbolic links.
            if info.st_mode & S_IFMT == S_IFREG {
                guard info.st_size >= 0, info.st_size <= remaining else { return false }
                remaining -= info.st_size
            }
        }
        return readable
    }

    static func availableBytes(_ directory: URL) throws -> Int64 {
        let info = try fm.attributesOfFileSystem(forPath: directory.path)
        guard let free = info[.systemFreeSize] as? NSNumber else { throw Issue("Couldn’t check free disk space.") }
        return free.int64Value
    }

    static func run(_ path: String, _ arguments: [String], _ failure: String,
                    writingTo output: URL? = nil, timeout: Int = 180, cancellable: Bool = true) throws {
        if cancellable { try Task.checkCancellation() }
        let directory = output?.deletingLastPathComponent()
        let initial = try directory.map(availableBytes)
        if let initial { try checkSpace(available: initial) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        let deadline = DispatchTime.now() + .seconds(timeout)
        try process.run()
        do {
            while finished.wait(timeout: .now() + .milliseconds(200)) == .timedOut {
                if cancellable { try Task.checkCancellation() }
                if let directory { try checkSpace(available: availableBytes(directory), initial: initial, output: output) }
                if DispatchTime.now() >= deadline { throw Issue(failure + " The operation timed out.") }
            }
        } catch {
            // Only signal the child we launched. Wait for it before cleaning up its files.
            if process.isRunning { process.terminate() }
            if finished.wait(timeout: .now() + .seconds(3)) == .timedOut, process.isRunning {
                let pid = process.processIdentifier
                if pid > 0 { _ = Darwin.kill(pid, SIGKILL) }
                _ = finished.wait(timeout: .now() + .seconds(3))
            }
            throw error
        }
        guard process.terminationStatus == 0 else { throw Issue(failure) }
        if let directory { try checkSpace(available: availableBytes(directory), initial: initial, output: output) }
    }

    private static func detach(_ folder: URL) throws {
        try run("/usr/bin/hdiutil", ["detach", folder.path], "Couldn’t eject the disk image.",
                timeout: 30, cancellable: false)
    }

    static func cleanup(_ directory: URL) {
        // Also cover an attach that mounted the image and then failed. Never walk
        // into a still-mounted volume when removing the disposable directory.
        let folder = directory.appendingPathComponent("contents")
        if let mount = try? FileID(folder), let root = try? FileID(directory), mount.device != root.device {
            do { try detach(folder) }
            catch { return }
        }
        try? fm.removeItem(at: directory)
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

    static func stage(_ kind: PackageFile.Kind, archive: URL, directory: URL, app: LocalApp) throws -> URL {
        let folder = directory.appendingPathComponent("contents")
        let staged = directory.appendingPathComponent(app.url.lastPathComponent)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try Task.checkCancellation()
        switch kind {
        case .zip:
            try run("/usr/bin/ditto", ["-x", "-k", archive.path, folder.path], "Couldn’t unpack this ZIP file.",
                    writingTo: folder)
        case .dmg:
            // Let the attach complete before honoring cancellation so cleanup can eject it.
            try run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen",
                                         "-mountpoint", folder.path, archive.path], "Couldn’t mount the disk image.",
                    timeout: 90, cancellable: false)
        }
        try Task.checkCancellation()
        let candidates = Inventory.contents(folder).filter { bundle in
            return bundle.pathExtension == "app" &&
                (try? bundle.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false &&
                realFile(["Contents", "Info.plist"], in: bundle) && Inventory.inspect(bundle)?.bundleID == app.bundleID
        }
        guard candidates.count == 1, let bundle = candidates.first else {
            throw Issue("No single matching app in the download. Use the app’s updater.")
        }
        if kind == .dmg {
            try run("/usr/bin/ditto", [bundle.path, staged.path], "Couldn’t copy the update.", writingTo: staged)
            try detach(folder)
        } else {
            try fm.moveItem(at: bundle, to: staged)
        }
        return staged
    }

    static func verifyVersions(_ next: LocalApp, app: LocalApp, release: Release) throws {
        guard !release.usesBuildAsVersion, let current = Version(app.version), let target = Version(next.version),
              target >= current, target == Version(release.version) else {
            throw Issue("Unexpected app version in the download.")
        }
        if let build = release.build {
            guard next.build == build, let before = Version(app.build), let after = Version(next.build), after > before else {
                throw Issue("Unexpected build in the download.")
            }
        } else if target <= current {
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

    private struct VerifiedUpdate: Sendable {
        let node: FileID
        let app: LocalApp
        let signer: Signer

        func confirm(at url: URL) throws {
            guard try FileID(url) == node, realFile(["Contents", "Info.plist"], in: url),
                  let current = Inventory.inspect(url), current.bundleID == app.bundleID,
                  current.version == app.version, current.build == app.build else {
                throw Issue("The verified update changed. Check again.")
            }
            let currentSigner = try validateSigner(at: url, matching: signer.requirement)
            guard currentSigner.hash == signer.hash, currentSigner.team == signer.team else {
                throw Issue("The verified signature changed. Check again.")
            }
        }
    }

    private static func verifyCandidate(_ url: URL, app: LocalApp, original: Signer,
                                        checkVersion: (LocalApp) throws -> Void) throws -> VerifiedUpdate {
        let node = try FileID(url)
        guard let next = Inventory.inspect(url), next.bundleID == app.bundleID, !next.wrapped,
              next.source != .store, let executable = next.executable, !executable.isEmpty, !executable.contains("/") else {
            throw Issue("The update doesn’t match the installed app.")
        }
        try checkVersion(next)
        if let min = next.minimumOS {
            guard let minimum = Version(min), minimum <= .system else {
                throw Issue("This version requires macOS \(min).")
            }
        }
        let path = url.appendingPathComponent("Contents/MacOS").appendingPathComponent(executable)
        guard realFile(["Contents", "MacOS", executable], in: url), fm.isExecutableFile(atPath: path.path),
              supportsHost(path) else {
            throw Issue("This build doesn’t match your Mac’s processor.")
        }
        let signer = try validateSigner(at: url, matching: original.requirement)
        guard signer.team == original.team else {
            throw Issue("The update is signed by a different team.")
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", url.path], "Code signature validation failed.")
        try run("/usr/sbin/spctl", ["--assess", "--type", "execute", url.path], "macOS didn’t approve this update.")
        return VerifiedUpdate(node: node, app: next, signer: signer)
    }

    static func signedCode(_ url: URL) throws -> SecStaticCode {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else {
            throw Issue("Couldn’t read this app’s signature.")
        }
        return code
    }

    struct Signer: Sendable {
        let team: String
        let hash: Data
        // Transfer the immutable designated requirement bytes between tasks.
        let requirement: Data
    }

    static func validateSigner(at url: URL, matching original: Data? = nil) throws -> Signer {
        let code = try signedCode(url)
        let developerID = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        var req: SecRequirement?
        var designated: SecRequirement?
        var bytes: CFData?
        var metadata: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures)
        guard SecRequirementCreateWithString(developerID as CFString, [], &req) == errSecSuccess, let req,
              SecStaticCodeCheckValidity(code, flags, req) == errSecSuccess,
              SecCodeCopyDesignatedRequirement(code, [], &designated) == errSecSuccess, let designated,
              SecRequirementCopyData(designated, [], &bytes) == errSecSuccess, let bytes,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &metadata) == errSecSuccess,
              let info = metadata as? [String: Any],
              let hash = info[kSecCodeInfoUnique as String] as? Data, !hash.isEmpty,
              let team = info[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty else {
            throw Issue("Couldn’t verify the developer’s signature. Use the app’s own updater.")
        }
        if let original {
            var previous: SecRequirement?
            guard SecRequirementCreateWithData(original as CFData, [], &previous) == errSecSuccess, let previous,
                  SecStaticCodeCheckValidity(code, flags, previous) == errSecSuccess else {
                throw Issue("The app no longer matches its original signing requirement.")
            }
        }
        return Signer(team: team, hash: hash, requirement: bytes as Data)
    }
}
extension Installer {
    public static func deletePreviousVersions(_ selection: [SavedVersion]) async throws -> VersionCleanup {
        try VersionStore.standard.delete(selection)
    }

    public static func previousVersions() async -> [SavedVersion] {
        // A CLI restore or install may be reading an archive at the expiry boundary.
        let store = VersionStore.standard
        guard FileManager.default.fileExists(atPath: store.base.path) else { return [] }
        let lock = try? UpdateLock.acquire()
        defer { withExtendedLifetime(lock) {} }
        return store.list(prune: lock != nil)
    }

    public static func recoveryFolder(_ id: String) -> URL? {
        VersionStore.standard.emergencyFolder(id)
    }

    /// The one downgrade path. A user must select a saved ticket in History.
    /// No remote feed can request restoration or supply a replacement archive.
    @discardableResult
    public static func restore(_ saved: SavedVersion, progress: Update = { _ in }) async throws -> PreviousCopy {
        let store = VersionStore.standard
        await progress("Checking installed app")
        try store.validate(saved)
        guard let app = Inventory.apps().first(where: saved.matches) else { throw VersionStore.invalid }
        try preflight(app, installing: true)
        let current = VerifiedUpdate(node: try FileID(app.url), app: app, signer: try validateSigner(at: app.url))
        guard current.node.inode == saved.installedInode, current.signer.team == saved.team,
              current.signer.hash == saved.installedHash else { throw VersionStore.invalid }

        let scratch = try temporaryFolder()
        defer { cleanup(scratch) }
        let archive = scratch.appendingPathComponent("restore.zip")
        await progress("Checking archive")
        try checkSpace(available: availableBytes(scratch), required: saved.size)
        try store.snapshot(saved, to: archive)
        await progress("Verifying previous version")
        let older = try unpackPrevious(archive, in: scratch, matching: app, signer: current.signer) {
            try saved.verifyPair($0, current: app)
        }
        guard older.signer.hash == saved.previousHash else { throw VersionStore.invalid }
        await progress("Restoring")
        let copy = try await replace(current, with: older, store: store, scratch: scratch, saving: nil,
                                     progress: progress, beforeSwap: { try store.validate(saved) })
        store.remove(saved)
        return copy
    }

    private static func unpackPrevious(_ archive: URL, in scratch: URL, matching app: LocalApp,
                                       signer: Signer, check: (LocalApp) throws -> Void) throws -> VerifiedUpdate {
        let folder = scratch.appendingPathComponent("previous", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try run("/usr/bin/ditto", ["-x", "-k", archive.path, folder.path],
                "Couldn’t open the previous version.", writingTo: folder)
        let candidate = folder.appendingPathComponent(app.url.lastPathComponent)
        guard candidate.resolvingSymlinksInPath().path == candidate.path else { throw VersionStore.invalid }
        return try verifyCandidate(candidate, app: app, original: signer, checkVersion: check)
    }

    private static func archive(_ backup: URL, old: VerifiedUpdate, new: VerifiedUpdate, release: Release,
                                scratch: URL, store: VersionStore) throws -> SavedVersion {
        let id = UUID()
        let folder = scratch.appendingPathComponent(id.uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let file = VersionStore.archive(in: folder)
        try run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", "--zlibCompressionLevel", "1",
                                   backup.path, file.path], "Couldn’t save the previous version.", writingTo: file)
        let fingerprint = try VersionStore.fingerprint(file)
        // Verify a round trip before discarding the original bundle.
        let restored = try unpackPrevious(file, in: scratch, matching: old.app, signer: new.signer) { prior in
            guard prior.version == old.app.version, prior.build == old.app.build else { throw VersionStore.invalid }
            try verifyVersions(new.app, app: prior, release: release)
        }
        guard restored.signer.hash == old.signer.hash else { throw VersionStore.invalid }
        try Task.checkCancellation()
        let record = SavedVersion(id: id, savedAt: Date(), path: old.app.id, bundleID: old.app.bundleID,
                                  version: old.app.version, build: old.app.build, installedVersion: new.app.version,
                                  installedBuild: new.app.build, installedInode: new.node.inode, team: new.signer.team,
                                  previousHash: old.signer.hash, installedHash: new.signer.hash,
                                  releaseVersion: release.version, releaseBuild: release.build,
                                  size: fingerprint.size, digest: fingerprint.digest)
        try store.publish(record, staged: folder)
        return record
    }

    private static func replace(_ installed: VerifiedUpdate, with candidate: VerifiedUpdate,
                                store: VersionStore, scratch: URL, saving release: Release?, discard: Bool = false,
                                progress: Update,
                                beforeSwap: () throws -> Void = {}) async throws -> PreviousCopy {
        let app = installed.app
        let backup = try commit(candidate.app.url, to: app.url, backups: store.backups(), recheck: {
            try installed.confirm(at: app.url)
            try preflight(app, installing: true)
            try beforeSwap()
        }, confirm: candidate.confirm)
        NSWorkspace.shared.noteFileSystemChanged(app.url.path)
        // Past this point the new app is installed and verified. Cancellation
        // or a full disk may change the backup outcome, never the install result.
        if release != nil { await progress("Saving previous version") }
        // A Stop on another row must not cancel archiving after this swap.
        // Await cleanup before freeing the scratch directory or commit gate.
        let outcome = try await Task.detached {
            try retire(backup, save: release.map { release in
                { try archive(backup, old: installed, new: candidate, release: release, scratch: scratch, store: store) }
            }, discard: discard, confirm: {
                try candidate.confirm(at: app.url)
                try installed.confirm(at: backup)
            }, trash: { try fm.trashItem(at: $0, resultingItemURL: nil) })
        }.value
        if case .archived = outcome { _ = store.list(prune: true) }
        return outcome
    }

    static func retire(_ backup: URL, save: (() throws -> SavedVersion)?, discard: Bool = false, confirm: () throws -> Void,
                       trash: (URL) throws -> Void) throws -> PreviousCopy {
        let folder = backup.deletingLastPathComponent()
        let archived: SavedVersion?
        do {
            try confirm()
            archived = try? save?()
            if save != nil { try confirm() }
        } catch {
            throw RecoveryRequired(folder: folder.lastPathComponent)
        }
        do {
            let result: PreviousCopy
            if let archived {
                try fm.removeItem(at: backup)
                result = .archived(archived)
            } else if discard && save == nil {
                // Only after confirming both the installed and displaced bundles.
                // A failed archive, restore or recovery never chooses this path.
                try fm.removeItem(at: backup)
                result = .discarded
            } else {
                try trash(backup)
                result = save == nil ? .trashed : .archiveUnavailable
            }
            _ = rmdir(folder.path)
            return result
        } catch {
            guard (try? confirm()) != nil else { return .cleanupIncomplete(folder.lastPathComponent) }
            return .retained(folder.lastPathComponent)
        }
    }
}
