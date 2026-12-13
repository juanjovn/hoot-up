import Foundation
import Testing
@testable import HootUpKit

private func batchItem(_ number: Int) -> Finding {
    let name = "Test\(number)"
    let app = LocalApp(url: URL(fileURLWithPath: "/Applications/\(name).app"),
                       bundleID: "example.batch.\(number)", name: name, version: "1.0", build: "1",
                       source: .catalog, cask: nil, feed: nil, key: nil, allowsAuto: true, signedFeed: false,
                       bindFeed: false, wrapped: false, minimumOS: nil, executable: name)
    let file = PackageFile(url: URL(string: "https://example.org/\(number).zip")!,
                           proof: .sha256("test"), kind: .zip, size: 100)
    return Finding(app: app, status: .update(Release(version: "1.1", build: "2", notes: nil, file: file)))
}

private let success = Installation(previous: .trashed, reopenWarning: nil)
private let plans = (0..<8).map { InstallPlan(batchItem($0)) }

private actor Probe {
    var preparing = 0
    var replacing = 0
    var peak = 0
    var commitPeak = 0
    var starts = 0
    var commits = 0

    func prepare(minimum: Int = 3) async throws {
        starts += 1
        preparing += 1
        defer { preparing -= 1 }
        peak = max(peak, preparing)
        let deadline = ContinuousClock.now + .seconds(3)
        while peak < minimum && .now < deadline { try await Task.sleep(for: .milliseconds(1)) }
    }

    func commit() async throws -> Installation {
        replacing += 1
        defer { replacing -= 1 }
        commitPeak = max(commitPeak, replacing)
        commits += 1
        try await Task.sleep(for: .milliseconds(4))
        return success
    }
}

@Test @MainActor func batchOverlapsPreparationButNeverCommitsTwiceAtOnce() async {
    let probe = Probe()
    var started = Set<String>()
    var finished = Set<String>()
    var maxActive = 0
    await UpdateBatch.schedule(plans + plans, jobs: 9, approve: { _ in true }, progress: { item, _ in
        started.insert(item.id)
        maxActive = max(maxActive, started.count - finished.count)
    }, completed: { item, result in
        guard case .installed = result else { Testing.Issue.record("Unexpected result"); return }
        finished.insert(item.id)
    }, operation: { _, gate in
        try await probe.prepare()
        return try await gate.serial { try await probe.commit() }
    })
    #expect(await probe.peak == 3)
    #expect(await probe.commitPeak == 1)
    #expect(await probe.starts == plans.count)
    #expect(await probe.commits == plans.count)
    #expect(maxActive == 3 && finished == started)
}

@Test @MainActor func batchContinuesAfterAnOrdinaryFailureAndSkipsRevokedApprovals() async {
    var installed = 0, failures = 0, omitted = 0
    await UpdateBatch.schedule(plans, jobs: 2, approve: { $0.item != batchItem(2) }, progress: { _, _ in },
        completed: { _, result in
            switch result {
            case .installed: installed += 1
            case .failed: failures += 1
            case .omitted: omitted += 1
            case .cancelled: Testing.Issue.record("Unexpected cancellation")
            }
        }, operation: { plan, gate in
            try await gate.serial {
                if plan.item == batchItem(0) { throw HootUpKit.Issue("Download failed") }
                return success
            }
        })
    #expect(installed == 6 && failures == 1 && omitted == 1)
}

@Test @MainActor func recoveryStopsBothWaitersAndUnstartedWork() async {
    let probe = Probe()
    var failures = 0, cancelled = 0
    await UpdateBatch.schedule(plans, jobs: 3, approve: { _ in true }, progress: { _, _ in },
        completed: { _, result in
            switch result {
            case .failed(let error) where error is RecoveryRequired: failures += 1
            case .cancelled: cancelled += 1
            default: Testing.Issue.record("Unexpected installation")
            }
        }, operation: { _, gate in
            try await probe.prepare()
            return try await gate.serial {
                _ = try await probe.commit()
                throw RecoveryRequired(folder: "fixture")
            }
        })
    #expect(failures == 1 && cancelled == 7)
    #expect(await probe.starts == 3)
    #expect(await probe.commits == 1)
}

@Test @MainActor func cancellationDrainsQueuedWorkAndDoesNotInterruptACompletedSwap() async {
    let stream = AsyncStream<Void>.makeStream()
    var results = [InstallResult]()
    let task = Task {
        await UpdateBatch.schedule(plans, jobs: 3, approve: { _ in true }, progress: { _, _ in },
            completed: { _, result in results.append(result) }, operation: { _, gate in
                try await gate.serial {
                    stream.continuation.yield()
                    await Task.detached { try? await Task.sleep(for: .milliseconds(40)) }.value
                    return success
                }
            })
    }
    for await _ in stream.stream { task.cancel(); break }
    await task.value
    stream.continuation.finish()
    #expect(results.count == 8)
    #expect(results.filter { if case .installed = $0 { true } else { false } }.count == 1)
    #expect(results.filter { if case .cancelled = $0 { true } else { false } }.count == 7)
}

@Test func lowDiskSpaceReducesParallelismAndGrowthIsPerOutput() throws {
    #expect(UpdateBatch.parallelism(3, available: 500_000_000) == 1)
    #expect(UpdateBatch.parallelism(3, available: 8_000_000_000) == 2)
    #expect(UpdateBatch.parallelism(5, available: 20_000_000_000) == 3)
    #expect(UpdateBatch.parallelism(1, available: 20_000_000_000) == 1)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try Data(repeating: 5, count: 400).write(to: folder.appendingPathComponent("example"))
    try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link"), withDestinationURL: folder)
    #expect(Installer.withinOutputLimit(folder, limit: 400))
    #expect(!Installer.withinOutputLimit(folder, limit: 399))
    try Installer.checkSpace(available: 2_000_000_000, initial: 11_000_000_000, output: folder)
    #expect(throws: HootUpKit.Issue.self) {
        try Installer.checkSpace(available: 2, initial: 11_000_000_000, output: folder)
    }
}

@Test func updateLockIsExclusiveAndAutomaticallyReleased() throws {
    let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let store = VersionStore(base: base)
    _ = try withExtendedLifetime(UpdateLock(store: store)) {
        #expect(throws: HootUpKit.Issue.self) { _ = try UpdateLock(store: store) }
    }
    _ = try UpdateLock(store: store)
}

@Test func cliTargetedResultsPreserveOrderAndDetectRemovalOrIdentityChange() {
    let items = plans.map(\.item)
    let picked = [items[4].app, items[1].app]
    let filtered = Scanner.selectedResults(picked, findings: items, current: items.map(\.app))
    #expect(filtered == [items[4], items[1]])
    let missing = Scanner.selectedResults(picked, findings: items, current: [picked[0]])
    #expect(missing[0] == items[4] && missing[1].release == nil)
    #expect(!missing[1].checked)
    let replaced = LocalApp(url: picked[0].url, bundleID: "org.example.different", name: "Changed",
                            version: "1.1", build: "2", source: .catalog, cask: nil, feed: nil, key: nil,
                            allowsAuto: true, signedFeed: false, bindFeed: false, wrapped: false, minimumOS: nil,
                            executable: "Changed")
    let changed = Scanner.selectedResults(picked, findings: items, current: [replaced, picked[1]])
    #expect(changed.count == 2 && changed[0].release == nil && changed[1] == items[1])
}

@Test @MainActor func absentOrChangedProcessHasNoReopenPermission() async {
    let item = batchItem(0)
    #expect(ReopenRequest.capture(item) == nil)
    #expect(!LocalApp.exited(getpid()))
    #expect(!LocalApp.exited(0))
    let request = ReopenRequest(path: item.id, identifier: item.app.bundleID, pid: getpid(), started: Date())
    await #expect(throws: HootUpKit.Issue.self) { try await request.quit(batchItem(1)) }
    await #expect(throws: HootUpKit.Issue.self) { try await request.reopen(batchItem(1).app) }
}
