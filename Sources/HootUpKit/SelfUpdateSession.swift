import Darwin
import Foundation

public enum SelfUpdateStep: String, Sendable {
    case preparing, downloading, verifying, unpacking, ready, relaunching

    public var label: String {
        switch self {
        case .preparing: "Checking Hoot-Up"
        case .downloading: "Downloading Hoot-Up"
        case .verifying: "Verifying update"
        case .unpacking: "Preparing update"
        case .ready, .relaunching: "Relaunching Hoot-Up"
        }
    }
}

extension HootRelease {
    /// The helper accepts a signed public release, never paths or shell commands.
    /// Closing the anonymous input pipe before approval cancels preparation.
    public func prepare(beforeRelaunch: @MainActor @Sendable (UUID) throws -> Void,
                        progress: @Sendable (SelfUpdateStep) async -> Void) async throws {
        guard Self.installed else { throw SelfUpdateBundle.location }
        guard try await Self.check() == self else {
            throw Issue("The available release changed. Check Hoot-Up again.")
        }
        let app = Bundle.main.bundleURL
        let helper = app.appendingPathComponent(SelfUpdateBundle.helperPath.joined(separator: "/"))
        let host = try SelfUpdateBundle.executable(of: getpid())
        guard try SelfUpdateBundle.authorize(host: host, helper: helper).path == app.path else {
            throw SelfUpdateBundle.unsafe
        }
        let verified = try SelfUpdateBundle(app)
        try verified.confirmDestination()
        try verified.confirmRunningHost(getpid())
        guard try isNewer(than: verified.app.version, build: verified.app.build) else { throw Self.invalid }
        try Task.checkCancellation()
        let approval = Pipe()
        let status = Pipe()
        let child = Process()
        child.executableURL = helper
        child.arguments = [signedFeed.base64EncodedString()]
        child.standardInput = approval
        child.standardOutput = status
        child.standardError = FileHandle.nullDevice
        let input = approval.fileHandleForWriting
        let output = status.fileHandleForReading
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        defer { try? input.close(); try? output.close() }
        try child.run()

        try await withTaskCancellationHandler {
            for try await line in output.bytes.lines {
                try Task.checkCancellation()
                if let id = RestartReceipt.readyID(line) {
                    await progress(.ready)
                    try Task.checkCancellation()
                    try await beforeRelaunch(id)
                    try Task.checkCancellation()
                    try input.write(contentsOf: Data("install\n".utf8))
                    // The helper still requires the actual parent process to exit.
                    return
                }
                guard let step = SelfUpdateStep(rawValue: line), step != .ready, step != .relaunching else {
                    switch line {
                    case "network": throw Issue("Couldn’t download Hoot-Up. Check your connection and try again.")
                    case "space": throw Issue("Free up space on this Mac to install Hoot-Up.")
                    case "location": throw SelfUpdateBundle.location
                    default: throw Self.invalid
                    }
                }
                await progress(step)
            }
            try Task.checkCancellation()
            throw Issue("The relaunch helper stopped. Check Hoot-Up again.")
        } onCancel: {
            try? input.close()
        }
    }
}
