import CryptoKit
import Darwin
import Foundation

/// A ticket for exactly one Hoot-Up exchange. It never contains an archive
/// location or a command. Archive paths are derived from a UUID in a fixed store.
public struct SavedVersion: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let savedAt: Date
    public let path: String
    public let bundleID: String
    public let version: String
    let build: String
    let installedVersion: String
    let installedBuild: String
    let installedInode: UInt64
    let team: String
    let previousHash: Data
    let installedHash: Data
    let releaseVersion: String
    let releaseBuild: String?
    public let size: Int64
    let digest: Data

    public var name: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }
    public var expires: Date { savedAt.addingTimeInterval(7 * 86400) }
    public var label: String { version == installedVersion ? "Build " + build : version }
    public var installedLabel: String { version == installedVersion ? "Build " + installedBuild : installedVersion }
    public var releaseKey: String { release.key }
    var release: Release { Release(version: releaseVersion, build: releaseBuild, notes: nil, file: nil) }

    public func matches(_ app: LocalApp) -> Bool {
        app.id == path && app.bundleID == bundleID && app.version == installedVersion &&
            app.build == installedBuild && !app.wrapped && app.installationID == installedInode &&
            (app.source == .catalog || app.source == .sparkle || app.source == .other)
    }

    func verifyPair(_ previous: LocalApp, current: LocalApp) throws {
        guard matches(current), previous.bundleID == bundleID, previous.version == version,
              previous.build == build, !previous.wrapped, previous.source != .store else {
            throw Issue("The saved version no longer matches this installation.")
        }
        // Verify the exact original *forward* transition, including build-only updates.
        try Installer.verifyVersions(current, app: previous, release: release)
    }
}

/// Routine archives and emergency copies deliberately live in separate trees.
/// Cleanup only touches known files in private, UUID-named version directories.
struct VersionStore: Sendable {
    let base: URL
    private var fm: FileManager { .default }
    private var versions: URL { base.appendingPathComponent("Versions.noindex", isDirectory: true) }
    private static let record = "Version.json"
    private static let payload = "Previous.zip"
    static let invalid = Issue("The saved version changed or expired. No app was replaced.")

    static var standard: VersionStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return VersionStore(base: support.appendingPathComponent("Hoot-Up", isDirectory: true))
    }

    private func directory(_ url: URL, create: Bool, privateOnly: Bool = true) throws {
        guard url.resolvingSymlinksInPath().path == url.path else { throw Self.invalid }
        if create, mkdir(url.path, 0o700) != 0, errno != EEXIST { throw Self.invalid }
        var state = stat()
        guard lstat(url.path, &state) == 0, state.st_mode & S_IFMT == S_IFDIR,
              state.st_uid == getuid(), state.st_mode & (privateOnly ? 0o077 : 0o022) == 0 else {
            throw Self.invalid
        }
    }

    func backups() throws -> URL {
        try directory(base, create: true, privateOnly: false)
        let backups = base.appendingPathComponent("Backups", isDirectory: true)
        try directory(backups, create: true)
        return backups
    }

    func emergencyFolder(_ identifier: String) -> URL? {
        guard UUID(uuidString: identifier)?.uuidString == identifier else { return nil }
        let url = base.appendingPathComponent("Backups").appendingPathComponent(identifier)
        guard (try? directory(url, create: false)) != nil else { return nil }
        return url
    }

    private func root(create: Bool) throws {
        try directory(base, create: create, privateOnly: false)
        try directory(versions, create: create)
    }

    private func folder(_ id: UUID) -> URL { versions.appendingPathComponent(id.uuidString, isDirectory: true) }
    static func archive(in folder: URL) -> URL { folder.appendingPathComponent(payload) }

    private static func regularSize(_ url: URL, maximum: Int64) throws -> Int64 {
        var entry = stat()
        guard lstat(url.path, &entry) == 0, entry.st_mode & S_IFMT == S_IFREG,
              entry.st_uid == getuid(), entry.st_nlink == 1, (1...maximum).contains(entry.st_size) else {
            throw invalid
        }
        return entry.st_size
    }

    static func fingerprint(_ url: URL) throws -> (size: Int64, digest: Data) {
        let size = try regularSize(url, maximum: HTTPS.maxArchiveSize)
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hash = SHA256()
        var bytes: Int64 = 0
        while let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            bytes += Int64(chunk.count)
            guard bytes <= size else { throw invalid }
            hash.update(data: chunk)
        }
        guard bytes == size else { throw invalid }
        return (size, Data(hash.finalize()))
    }

    private func read(_ url: URL) throws -> SavedVersion {
        try directory(url, create: false)
        let manifest = url.appendingPathComponent(Self.record)
        _ = try Self.regularSize(manifest, maximum: 32_768)
        let saved = try JSONDecoder().decode(SavedVersion.self, from: Data(contentsOf: manifest))
        guard saved.id.uuidString == url.lastPathComponent, saved.digest.count == 32,
              !saved.team.isEmpty, !saved.previousHash.isEmpty, !saved.installedHash.isEmpty,
              saved.path.hasSuffix(".app"), !saved.path.utf8.contains(0),
              saved.size == (try Self.regularSize(Self.archive(in: url), maximum: HTTPS.maxArchiveSize)) else {
            throw Self.invalid
        }
        return saved
    }

    /// The caller has unpacked and verified this archive in a disposable directory.
    func publish(_ saved: SavedVersion, staged: URL) throws {
        try root(create: true)
        try directory(staged, create: false)
        try JSONEncoder().encode(saved).write(to: staged.appendingPathComponent(Self.record), options: .withoutOverwriting)
        guard try read(staged) == saved,
              try Self.fingerprint(Self.archive(in: staged)).digest == saved.digest,
              renamex_np(staged.path, folder(saved.id).path, UInt32(RENAME_EXCL)) == 0 else { throw Self.invalid }
        guard try read(folder(saved.id)) == saved else { throw Self.invalid }
    }

    private func records() -> [SavedVersion] {
        guard (try? root(create: false)) != nil else { return [] }
        return Inventory.contents(versions).compactMap { url -> SavedVersion? in
            guard let id = UUID(uuidString: url.lastPathComponent), id.uuidString == url.lastPathComponent else { return nil }
            // Enumerating can change /var to /private/var. Keep the trusted root's spelling.
            return try? read(folder(id))
        }.sorted { $0.savedAt == $1.savedAt ? $0.id.uuidString > $1.id.uuidString : $0.savedAt > $1.savedAt }
    }

    /// Do not prune an emergency copy, an incomplete transaction, an unrecognized
    /// directory, or any extra files the user placed alongside an archive.
    func remove(_ saved: SavedVersion) {
        let url = folder(saved.id)
        guard (try? root(create: false)) != nil, (try? read(url)) == saved else { return }
        guard unlink(Self.archive(in: url).path) == 0 else { return }
        _ = unlink(url.appendingPathComponent(Self.record).path)
        _ = rmdir(url.path)
    }

    func list(now: Date = Date(), prune: Bool = false) -> [SavedVersion] {
        var seen = Set<String>()
        return records().filter { item in
            guard item.savedAt <= now else { return false }
            let keep = item.expires > now && seen.insert(item.path).inserted
            if !keep && prune { remove(item) }
            return keep
        }
    }

    func validate(_ saved: SavedVersion, now: Date = Date()) throws {
        guard saved.savedAt <= now, saved.expires > now, list(now: now).contains(saved) else { throw Self.invalid }
    }

    /// Extract only a verified private copy. A modification to the live archive
    /// after hashing cannot change the bytes passed to ditto.
    func snapshot(_ saved: SavedVersion, to destination: URL, now: Date = Date()) throws {
        try validate(saved, now: now)
        try fm.copyItem(at: Self.archive(in: folder(saved.id)), to: destination)
        let copy = try Self.fingerprint(destination)
        guard copy.size == saved.size, copy.digest == saved.digest else { throw Self.invalid }
    }
}
