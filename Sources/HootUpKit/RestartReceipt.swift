import Darwin
import Foundation

/// Keep the old bundle until the new process reaches its first window.
/// A UUID is the only value passed through Launch Services. It cannot name an
/// arbitrary file, and a response is bound to both a build and a process ID.
struct RestartReceipt {
    private let directory: URL
    private let build: String
    let id: UUID
    private var request: URL { directory.appendingPathComponent("restart-request") }
    private var response: URL { directory.appendingPathComponent("restart-ready") }
    private var confirmation: URL { directory.appendingPathComponent("restart-confirmed") }
    private var consumed: URL { directory.appendingPathComponent("restart-finished") }
    private var quit: URL { directory.appendingPathComponent("restart-quit") }
    var arguments: [String] { ["--hoot-relaunched", id.uuidString] }

    private init(directory: URL, build: String, id: UUID) throws {
        let expected = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("Hoot-Up-" + id.uuidString)
        var entry = stat()
        guard directory.path == expected.path, directory.resolvingSymlinksInPath().path == directory.path,
              lstat(directory.path, &entry) == 0, entry.st_mode & S_IFMT == S_IFDIR,
              entry.st_uid == getuid(), entry.st_mode & 0o077 == 0 else { throw HootRelease.invalid }
        self.directory = directory
        self.build = build
        self.id = id
    }

    // The existing private scratch UUID links the old app's preference
    // checkpoint to one confirmed launch. No settings travel on the wire.
    static func identifier(in directory: URL) throws -> UUID {
        guard let id = UUID(uuidString: String(directory.lastPathComponent.dropFirst("Hoot-Up-".count))),
              directory.lastPathComponent == "Hoot-Up-" + id.uuidString else {
            throw HootRelease.invalid
        }
        return id
    }

    static func readyMessage(in directory: URL) throws -> String {
        "ready " + (try identifier(in: directory)).uuidString
    }

    static func readyID(_ message: String) -> UUID? {
        let prefix = "ready "
        guard message.hasPrefix(prefix), let id = UUID(uuidString: String(message.dropFirst(prefix.count))),
              message == prefix + id.uuidString else { return nil }
        return id
    }

    init(directory: URL, build: String) throws {
        let id = try Self.identifier(in: directory)
        try self.init(directory: directory, build: build, id: id)
        try Data(build.utf8).write(to: request, options: .withoutOverwriting)
    }

    private func matches(_ file: URL, _ text: String) -> Bool {
        var entry = stat()
        return lstat(file.path, &entry) == 0 && entry.st_mode & S_IFMT == S_IFREG &&
            entry.st_uid == getuid() && entry.st_nlink == 1 && entry.st_size == text.utf8.count &&
            (try? Data(contentsOf: file)) == Data(text.utf8)
    }

    func received(from pid: pid_t) -> Bool { matches(response, "\(build)-\(pid)") }

    func confirm(_ pid: pid_t) throws {
        guard received(from: pid) else { throw HootRelease.invalid }
        try Data("\(build)-\(pid)".utf8).write(to: confirmation, options: .withoutOverwriting)
    }

    func consume(_ pid: pid_t) -> Bool {
        guard matches(confirmation, "\(build)-\(pid)") else { return false }
        try? Data("\(build)-\(pid)".utf8).write(to: consumed, options: .withoutOverwriting)
        return true
    }

    func finished(_ pid: pid_t) -> Bool { matches(consumed, "\(build)-\(pid)") }

    // The helper removes the old app after seeing restart-finished. Give it
    // a chance to finish before asking macOS about the new login item.
    func waitForCleanup() async {
        for _ in 0..<15 {
            guard matches(request, build) else { return }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
    }

    func quitNormally(_ pid: pid_t) -> Bool {
        received(from: pid) && matches(quit, "\(build)-\(pid)")
    }

    // A slow system assessment can outlast the app's bounded startup wait.
    // Only applicationWillTerminate records a deliberate exit after launch.
    static func recordQuit(_ arguments: [String], build: String, pid: pid_t) {
        guard let receipt = requested(arguments, build: build), receipt.received(from: pid) else { return }
        try? Data("\(build)-\(pid)".utf8).write(to: receipt.quit, options: .withoutOverwriting)
    }

    private static func requested(_ arguments: [String], build: String) -> Self? {
        guard arguments.count == 2, arguments[0] == "--hoot-relaunched", let id = UUID(uuidString: arguments[1]) else {
            return nil
        }
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("Hoot-Up-" + id.uuidString)
        guard let receipt = try? Self(directory: directory, build: build, id: id),
              receipt.matches(receipt.request, build) else { return nil }
        return receipt
    }

    static func acknowledge(_ arguments: [String], build: String, pid: pid_t) -> Self? {
        guard let receipt = requested(arguments, build: build) else { return nil }
        do {
            try Data("\(build)-\(pid)".utf8).write(to: receipt.response, options: .withoutOverwriting)
            return receipt
        } catch { return nil }
    }
}

extension HootRelease {
    public enum Restart: Sendable { case updated(UUID), interrupted, unconfirmed }

    public static var restarting: Bool {
        enabled && ["--hoot-relaunched", "--hoot-update-interrupted"].contains(CommandLine.arguments.dropFirst().first ?? "")
    }

    public static func recordNormalQuit() {
        guard restarting, let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { return }
        RestartReceipt.recordQuit(Array(CommandLine.arguments.dropFirst()), build: build, pid: getpid())
    }

    public static func acknowledgeRestart() async -> Restart? {
        guard enabled, let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { return nil }
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--hoot-update-interrupted"] { return .interrupted }
        let pid = getpid()
        guard let receipt = RestartReceipt.acknowledge(arguments, build: build, pid: pid) else { return nil }
        // Don't announce success or complete a normal Quit while the helper
        // could still interpret that exit as a failed launch and roll back.
        for _ in 0..<150 {
            if receipt.consume(pid) {
                await receipt.waitForCleanup()
                return .updated(receipt.id)
            }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
        }
        return .unconfirmed
    }
}
