import Foundation
import Testing
@testable import HootUpKit
@testable import HootUp

private func sample(_ name: String = "Sample", from: String = "1.0", to: String = "1.1",
                    digest: String = "original") -> Finding {
    let path = "/Applications/\(name).app"
    let app = LocalApp(url: URL(fileURLWithPath: path), bundleID: "test.sample", name: name,
                       version: from, build: from, source: .catalog, cask: nil, feed: nil, key: nil,
                       allowsAuto: true, signedFeed: false, bindFeed: false, wrapped: false,
                       minimumOS: nil, executable: name)
    let file = PackageFile(url: URL(string: "https://example.org/update.zip")!, proof: .sha256(digest), kind: .zip, size: nil)
    return Finding(app: app, status: .update(Release(version: to, build: nil, notes: nil, file: file)))
}

@MainActor private func preferences(_ test: (UserDefaults) -> Void) {
    let name = "HootUpTests-" + UUID().uuidString
    let prefs = UserDefaults(suiteName: name)!
    defer { prefs.removePersistentDomain(forName: name) }
    test(prefs)
}

@Test @MainActor func choosingInstallSetupNeverClaimsAccessOrEnablesAutomaticUpdates() {
    for setup in [false, true] {
        preferences { prefs in
            let model = Library(prefs: prefs)
            #expect(!prefs.bool(forKey: "allowedChecks"))
            model.allowChecks(setUpInstalls: setup)
            #expect(prefs.bool(forKey: "allowedChecks"))
            #expect(!model.automatic && !prefs.bool(forKey: "automatic"))
            #expect(!model.scanning && !model.updatingApps)
            #expect(model.lastReplacement == nil && ReplacementResult.load(prefs) == nil)
        }
    }
}

@Test @MainActor func changedOffersInvalidateApprovalsAndFailures() {
    preferences { prefs in
        let model = Library(prefs: prefs)
        let app = sample()
        let other = sample("Other")
        model.apply([app, other])
        model.pending = [app.id, other.id]
        model.blocked = [app.id]
        model.errors[app.id] = "App Management"
        model.apply([other, app])
        #expect(model.pending.count == 2 && model.errors.count == 1)
        model.apply([sample(digest: "changed"), other])
        #expect(model.pending == [other.id] && model.blocked.isEmpty && model.errors.isEmpty)
        model.apply([app])
        #expect(model.pending.isEmpty)
        var replaced = app.app
        replaced.installationID = 17
        model.pending = [app.id]
        model.apply([Finding(app: replaced, status: app.status)])
        #expect(model.pending.isEmpty)
    }
}

@Test @MainActor func aTargetedCheckRefreshesOnlyOneOffer() {
    preferences { prefs in
        let model = Library(prefs: prefs)
        let apps = [sample(), sample("Other")]
        let previous = Date().addingTimeInterval(-90_000)
        model.lastScan = previous
        model.apply(apps)
        #expect(!model.isFresh(apps[0]) && !model.isFresh(apps[1]))
        model.apply(apps, checkedPaths: [apps[0].id])
        #expect(model.isFresh(apps[0]) && !model.isFresh(apps[1]))
        #expect(model.lastScan == previous)
        model.apply([sample(digest: "different")])
        #expect(!model.isFresh(model.items[0]))
        model.lastScan = Date()
        model.apply(apps, checkedPaths: Set(apps.map(\.id)), lookupStarted: previous)
        #expect(!model.isFresh(apps[0]) && !model.isFresh(apps[1]))
        model.apply(apps, checkedPaths: [apps[0].id])
        #expect(model.isFresh(apps[0]) && !model.isFresh(apps[1]))
    }
}

@Test @MainActor func rollbackDoesNotOverrideAPreviouslySkippedRelease() {
    preferences { prefs in
        let a = sample()
        let b = sample(to: "1.2")
        prefs.set([a.id: "1.2:"], forKey: "skipped")
        let first = Library(prefs: prefs)
        #expect(first.isSkipped(b) && !first.isSkipped(a))
        let saved = SavedVersion(id: UUID(), savedAt: Date(), path: a.id, bundleID: a.app.bundleID,
                                 version: "1.0", build: "10", installedVersion: "1.1", installedBuild: "11",
                                 installedInode: 10, team: "example", previousHash: Data([1]), installedHash: Data([2]),
                                 releaseVersion: "1.1", releaseBuild: nil, size: 12, digest: Data())
        first.pending = [a.id]
        first.skipRestoredRelease(saved)
        #expect(first.pending.isEmpty)
        let restarted = Library(prefs: prefs)
        #expect(restarted.isSkipped(a) && restarted.isSkipped(b))
        restarted.apply([b])
        #expect(restarted.updates.isEmpty)
        restarted.skip(b)
        #expect(restarted.isSkipped(a) && !restarted.isSkipped(b))
        #expect(restarted.updates == [b])
        restarted.skipped.removeAll()
        #expect(!Library(prefs: prefs).isSkipped(a))
    }
}

@Test @MainActor func unresolvedRecoveryStaysBlockedOnNewScansAndRelaunch() {
    preferences { prefs in
        let before = sample()
        prefs.set([before.id: UUID().uuidString], forKey: "recovery")
        let model = Library(prefs: prefs)
        model.apply([before])
        #expect(model.failed.count == 1 && model.ready.isEmpty && model.incomplete)
        model.apply([])
        #expect(!model.recovery.isEmpty && model.incomplete)
        let restarted = Library(prefs: prefs)
        restarted.apply([sample(to: "1.3")])
        #expect(restarted.updates.isEmpty && restarted.failed.count == 1)
        restarted.clearHistory()
        #expect(!Library(prefs: prefs).recovery.isEmpty)
    }
}

@Test @MainActor func rolloutAdvisoryAndIntermediateStepsAreNeverCountedAsUpdates() {
    preferences { prefs in
        let model = Library(prefs: prefs)
        let live = Finding(app: sample("Browser").app, status: .advisory("Rolling out"))
        let intermediate = Finding(app: sample().app, status: .recheck("Check next version"))
        model.apply([live, intermediate])
        #expect(model.updates.isEmpty && model.ready.isEmpty && model.elsewhere.isEmpty)
        #expect(model.checked == 1 && model.needsCheck == [intermediate] && model.incomplete)
        #expect(model.retention == .archive)
        model.setRetention(.trash)
        #expect(Library(prefs: prefs).retention == .trash)
    }
}

@Test @MainActor func openAppsRequireSeparateConsentAndUnavailableCopiesStayVisible() {
    preferences { prefs in
        let model = Library(prefs: prefs)
        model.allowChecks()
        let first = sample()
        let second = sample("Also Open")
        model.apply([first, second])
        model.openApps = [first.app.bundleID]
        #expect(model.ready.isEmpty && model.inUse.count == 2)
        model.request([], alwaysReview: true, optionalOpen: model.inUse)
        #expect(model.review == [first, second])
        #expect(model.reviewUnchecked == [first.id, second.id])
        #expect(model.reviewReopen.isEmpty && model.mustQuitManually(first))
        model.review = []
        #expect(model.reviewUnchecked.isEmpty && model.reviewReopen.isEmpty && model.queue.isEmpty)
        model.requestReopen(first)
        #expect(model.notice?.warning == true && model.review.isEmpty && model.queue.isEmpty)
    }
}

@Test @MainActor func terminalChangesRefreshHistoryAndFreezeUnsafeApprovals() {
    preferences { prefs in
        let model = Library(prefs: prefs)
        let item = sample()
        model.apply([item])
        model.automatic = true
        model.pending = [item.id]
        UpdateEvent.record(item, "Earlier", success: true, in: prefs)
        let error = RecoveryRequired(folder: UUID().uuidString)
        UpdatePreferences.hold(item, error, in: prefs)
        UpdateEvent.record(item, "Check recovery copy", success: false, in: prefs)
        model.refreshJournal()
        #expect(!model.automatic && model.pending.isEmpty)
        #expect(model.history.map(\.note) == ["Check recovery copy", "Earlier"])
        #expect(model.ready.isEmpty && model.recovery[item.id] == error.folder)
    }
}

@Test @MainActor func batchProgressCountsOnlyFinishedRowsAndOnQuitCanBeCancelledDuringScan() {
    preferences { prefs in
        let model = Library(prefs: prefs)
        let a = sample(), b = sample("Other")
        model.apply([a, b])
        model.pending = [a.id]
        model.scanning = true
        model.whenClosed(a)
        #expect(model.pending.isEmpty)
        model.scanning = false
        model.batchSize = 3
        model.queue = [a.id, b.id]
        model.stages = [a.id: "Downloading", b.id: "Verifying app"]
        #expect(model.subtitle == "1 of 3 done · 2 in progress")
        #expect(model.updatingApps && !model.canCheck)
        model.stop()
        #expect(model.stopping && !model.automatic)
    }
}

@Test func batchSummaryCountsOnlyCompletedActions() {
    let mixed = BatchResult(updated: 1, failed: 1, omitted: 2, stopped: true, backupIssue: false)
    #expect(mixed.notice?.message == "Stopped · 1 app updated · 1 failed · 2 skipped")
    #expect(mixed.notice?.warning == true && mixed.notice?.history == true)
    #expect(BatchResult(updated: 0, failed: 0, omitted: 0, stopped: false, backupIssue: false).notice == nil)
    #expect(BatchResult(updated: 1, failed: 0, omitted: 0, stopped: false, backupIssue: true).notice?.warning == true)
}

@Test @MainActor func selfUpdatesAreCountedButNeverIncludedInOrdinaryBatches() {
    preferences { prefs in
        let model = Library(prefs: prefs)
        model.allowChecks()
        let other = sample()
        let file = PackageFile(url: HootRelease.releases, proof: .sha256("fixture"), kind: .dmg, size: 8)
        let offer = HootRelease(version: "1.0", build: 8, minimumOS: "15.0", package: file, signedFeed: Data())
        model.hootRelease = offer
        #expect(model.updateCount == 1 && model.title == "1 update")
        #expect(model.ready.isEmpty && model.updates.isEmpty && model.elsewhere.isEmpty)
        model.apply([other])
        #expect(model.updateCount == 2 && model.ready == [other] && model.updates == [other])
        model.query = "other"
        model.page = .history
        model.showHootUpUpdate()
        #expect(model.page == .updates && model.query.isEmpty && model.updateNavigation == 1)
        model.updatingHootUp = .verifying
        #expect(!model.canCheck && model.busy && model.subtitle == "Verifying update")
        model.updatingHootUp = nil
        model.selfUpdateFailed("Release changed")
        #expect(model.hootRelease == nil && model.updateCount == 1 && model.incomplete)
        #expect(model.hootError == "Release changed")
        #expect(model.ready == [other])
    }
}

@Test @MainActor func pendingSelfCheckDoesNotClaimThatEveryAppIsCurrent() {
    preferences { prefs in
        let model = Library(prefs: prefs)
        model.allowChecks()
        model.checkingHootUp = true
        #expect(model.title == "Checking Hoot-Up…")
        model.checkingHootUp = false
        model.selfUpdateFailed("Unavailable")
        #expect(model.title == "Check incomplete")
        model.checkHootUp(manual: true)
        #expect(!model.checkingHootUp && model.hootError == "Unavailable")
    }
}

@Test @MainActor func appManagementReflectsOnlyGuiExchangeEvidence() {
    preferences { prefs in
        let item = sample()
        _ = UpdateEvent.record(item, "Updated from Terminal", success: true, in: prefs)
        #expect(Library(prefs: prefs).lastReplacement == nil)
        let success = ReplacementResult(allowed: true)
        success.save(in: prefs)
        #expect(Library(prefs: prefs).lastReplacement == success)
        let denied = ReplacementResult(allowed: false)
        denied.save(in: prefs)
        let model = Library(prefs: prefs)
        #expect(model.lastReplacement == denied)
        model.clearHistory()
        #expect(model.lastReplacement == nil)
        #expect(ReplacementResult.load(prefs) == nil)
    }
}

@Test @MainActor func legacyChoicesNeverOptIntoDeletionAndNewChoicesAlsoApplyInTerminal() {
    preferences { prefs in
        _ = UpdateEvent.record(sample(), "Updated", success: true, in: prefs)
        prefs.set(false, forKey: "keepPrevious")
        #expect(UpdatePreferences(prefs).previousVersions == .trash)
        prefs.set(true, forKey: "keepPrevious")
        let model = Library(prefs: prefs)
        #expect(model.retention == .archive)
        model.setRetention(.discard)
        #expect(Library(prefs: prefs).retention == .discard)
        #expect(UpdatePreferences(prefs).previousVersions == .discard)
        model.setRetention(.archive)
        #expect(UpdatePreferences(prefs).previousVersions == .archive)
        prefs.set("unrecognized", forKey: "previousVersionPolicy")
        #expect(UpdatePreferences(prefs).previousVersions == .archive)
        #expect(UpdateEvent.recent(prefs).count == 1)
    }
}

@Test @MainActor func hidingTheDockAlwaysRequiresAnOptInAndMenuAccess() {
    preferences { prefs in
        #expect(!MainWindow.hideWhenClosed(prefs))
        prefs.set(true, forKey: "hideDockWhenClosed")
        #expect(MainWindow.hideWhenClosed(prefs))
        prefs.set(false, forKey: "showMenu")
        #expect(!MainWindow.hideWhenClosed(prefs))
        prefs.set(true, forKey: "showMenu")
        #expect(MainWindow.hideWhenClosed(prefs))
        prefs.set(false, forKey: "hideDockWhenClosed")
        #expect(!MainWindow.hideWhenClosed(prefs))
    }
}

@Test @MainActor func staleInstancesCannotApproveAnOldDiscardPolicy() {
    preferences { prefs in
        let first = Library(prefs: prefs)
        first.setRetention(.discard)
        let second = Library(prefs: prefs)
        #expect(second.retention == .discard)
        second.setRetention(.archive)
        #expect(!first.matchesRetention(.discard))
        #expect(first.retention == .archive)
        #expect(first.matchesRetention(.archive))
        second.setRetention(.trash)
        first.refreshJournal()
        #expect(first.retention == .trash)
        #expect(UpdatePreferences(prefs).previousVersions == .trash)
    }
}
