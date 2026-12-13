import Darwin
import Foundation

/// All installers use the same user-owned directory. An advisory lock on the
/// directory survives a rename of any app and is released on process exit.
public final class UpdateLock: Sendable {
    private let descriptor: Int32

    public static func acquire() throws -> UpdateLock {
        try UpdateLock(store: .standard)
    }

    init(store: VersionStore) throws {
        guard getuid() != 0, geteuid() == getuid() else { throw Issue("Run Hoot-Up as your regular user.") }
        try store.directory(store.base, create: true, privateOnly: false)
        let fd = open(store.base.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw Issue("Couldn’t open Hoot-Up’s support folder.") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw Issue("Another Hoot-Up update is in progress. Try again when it finishes.")
        }
        descriptor = fd
    }

    deinit { close(descriptor) }
}

/// The per-batch gate covers normal Quit, the final preflight, replacement,
/// backup and reopen. Preparation runs concurrently outside this gate.
actor CommitGate {
    private var busy = false
    private(set) var stopped = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func enter() async throws {
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        if busy {
            await withCheckedContinuation { waiters.append($0) }
            guard !stopped else { throw CancellationError() }
        } else {
            busy = true
        }
    }

    func leave(stop: Bool = false) {
        if stop {
            stopped = true
            for waiter in waiters { waiter.resume() }
            waiters.removeAll()
        } else if !waiters.isEmpty {
            waiters.removeFirst().resume()
        } else {
            busy = false
        }
    }

    func serial<T: Sendable>(_ work: @Sendable () async throws -> T) async throws -> T {
        try await enter()
        do {
            try Task.checkCancellation()
            let value = try await work()
            leave()
            return value
        } catch {
            leave(stop: error is RecoveryRequired)
            throw error
        }
    }
}

public struct InstallPlan: Sendable {
    public let item: Finding
    public let checked: Date?
    public let reopen: ReopenRequest?

    public init(_ item: Finding, checked: Date? = nil, reopen: ReopenRequest? = nil) {
        self.item = item
        self.checked = checked
        self.reopen = reopen
    }
}

public struct Installation: Sendable {
    public let previous: PreviousCopy
    public let reopenWarning: String?
    public var note: String? {
        let parts = [previous.note, reopenWarning].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    public var needsAttention: Bool {
        if reopenWarning != nil { return true }
        switch previous {
        case .archiveUnavailable, .retained, .cleanupIncomplete: return true
        default: return false
        }
    }
}

public enum InstallResult: Sendable {
    case installed(Installation)
    case failed(any Error)
    case omitted
    case cancelled
}

public enum UpdateBatch {
    public static let maximum = 3
    public typealias Approval = @MainActor @Sendable (InstallPlan) -> Bool
    public typealias Access = @MainActor @Sendable (_ allowed: Bool) -> Void
    public typealias Progress = @MainActor @Sendable (Finding, String) -> Void
    public typealias Completion = @MainActor @Sendable (Finding, InstallResult) -> Void
    typealias Operation = @Sendable (InstallPlan, CommitGate) async throws -> Installation

    static func parallelism(_ requested: Int, available: Int64) -> Int {
        // Leave space for each in-flight download and its unpacked copy.
        let capacity = available >= 12_512_000_000 ? 3 : available >= 6_512_000_000 ? 2 : 1
        return min(capacity, max(1, requested))
    }

    @MainActor public static func run(_ plans: [InstallPlan], lock: UpdateLock, policy: PreviousVersionPolicy,
                                      jobs: Int = maximum, access: @escaping Access = { _ in }, approve: @escaping Approval,
                                      progress: @escaping Progress, completed: @escaping Completion) async {
        defer { withExtendedLifetime(lock) {} }
        let free = (try? Installer.availableBytes(FileManager.default.temporaryDirectory)) ?? 0
        await schedule(plans, jobs: parallelism(jobs, available: free), approve: approve,
                       progress: progress, completed: completed) { plan, gate in
            try await Installer.install(plan, policy: policy, gate: gate,
                                        approved: { await approve(plan) }, access: access) { stage in
                await progress(plan.item, stage)
            }
        }
    }

    /// Keep at most 'jobs' prepared bundles alive, including any awaiting
    /// replacement. Never let one ordinary failure strand unrelated apps.
    @MainActor static func schedule(_ plans: [InstallPlan], jobs: Int, approve: @escaping Approval,
                                     progress: @escaping Progress, completed: @escaping Completion,
                                     operation: @escaping Operation) async {
        let gate = CommitGate()
        var seen = Set<String>()
        let unique = plans.filter { seen.insert($0.item.id).inserted }
        var next = 0
        var stopped = false
        await withTaskGroup(of: (Finding, InstallResult).self) { group in
            @MainActor func enqueue() {
                while next < unique.count, !Task.isCancelled, !stopped {
                    let plan = unique[next]
                    next += 1
                    guard approve(plan) else { completed(plan.item, .omitted); continue }
                    progress(plan.item, "Preparing")
                    group.addTask {
                        do {
                            try Task.checkCancellation()
                            let result = try await operation(plan, gate)
                            return (plan.item, .installed(result))
                        } catch let problem as RecoveryRequired {
                            return (plan.item, .failed(problem))
                        } catch {
                            if error is CancellationError || (Task.isCancelled && error is URLError) {
                                return (plan.item, .cancelled)
                            }
                            return (plan.item, .failed(error))
                        }
                    }
                    return
                }
            }
            for _ in 0..<max(1, min(maximum, jobs)) { enqueue() }
            while let (item, result) = await group.next() {
                if case .failed(let error) = result, error is RecoveryRequired {
                    stopped = true
                    group.cancelAll()
                } else if await gate.stopped {
                    // A waiting task can report cancellation before the task
                    // that failed to verify the exchange reports its error.
                    stopped = true
                    group.cancelAll()
                }
                completed(item, result)
                enqueue()
            }
            for plan in unique.dropFirst(next) { completed(plan.item, .cancelled) }
        }
    }
}
