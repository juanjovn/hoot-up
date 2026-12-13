import Darwin
import Foundation

/// Only manage an exact link to this installed bundle. Never edit shell files,
/// overwrite a user's command, or follow redirected .local or bin directories.
public struct CommandLink: Sendable {
    public enum State: Equatable { case absent, installed, conflict, unavailable }
    public static let checkCommand = "~/.local/bin/hoot-up check"

    private let home: URL
    private let executable: URL
    private static let name = "hoot-up"
    private static let denied = Issue("Check the owner and permissions of ~/.local/bin. Linked folders aren’t supported.")
    private static let taken = Issue("Another command already uses ~/.local/bin/hoot-up. It was left untouched.")

    public static var current: Self? {
        let bundle = Bundle.main.bundleURL
        guard InstallerDisk.isInstalled(bundle) else { return nil }
        let executable = bundle.appendingPathComponent("Contents/Helpers/hoot-up")
        guard executable.resolvingSymlinksInPath().path == executable.path,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return Self(home: FileManager.default.homeDirectoryForCurrentUser, executable: executable)
    }

    init(home: URL, executable: URL) {
        self.home = home
        self.executable = executable
    }

    private func withBin(create: Bool, _ work: (Int32) throws -> State) throws -> State {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var fd = open(home.path, flags)
        guard fd >= 0 else { throw Self.denied }
        defer { close(fd) }
        func validate() throws {
            var state = stat()
            guard fstat(fd, &state) == 0, state.st_uid == getuid(), state.st_mode & 0o022 == 0 else { throw Self.denied }
        }
        try validate()
        for part in [".local", "bin"] {
            if create, mkdirat(fd, part, 0o755) != 0, errno != EEXIST { throw Self.denied }
            let next = openat(fd, part, flags)
            if !create && next < 0 && errno == ENOENT { return .absent }
            guard next >= 0 else { throw Self.denied }
            close(fd)
            fd = next
            try validate()
        }
        return try work(fd)
    }

    private func state(at fd: Int32) -> State {
        var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX) + 1)
        let length = buffer.withUnsafeMutableBufferPointer {
            readlinkat(fd, Self.name, $0.baseAddress!, $0.count)
        }
        if length < 0 { return errno == ENOENT ? .absent : .conflict }
        return buffer.prefix(length).elementsEqual(executable.path.utf8) ? .installed : .conflict
    }

    public var state: State { (try? withBin(create: false, state(at:))) ?? .unavailable }

    public func install() throws {
        _ = try withBin(create: true) { fd in
            guard symlinkat(executable.path, fd, Self.name) == 0 else {
                if errno == EEXIST { throw Self.taken }
                throw Self.denied
            }
            return .installed
        }
    }

    public func remove() throws {
        _ = try withBin(create: false) { fd in
            guard state(at: fd) == .installed else { throw Self.taken }
            guard unlinkat(fd, Self.name, 0) == 0 else { throw Self.denied }
            return .absent
        }
    }
}
