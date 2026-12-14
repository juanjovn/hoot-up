import AppKit
import SwiftUI
import HootUpKit

enum Page: String, CaseIterable {
    case updates = "Updates", library = "All Apps", history = "History"
}

struct Notice: Equatable {
    let message: String
    var warning = false
    var history = false
    var command: String?
}

struct BatchResult {
    let updated: Int
    let failed: Int
    let omitted: Int
    let stopped: Bool
    let backupIssue: Bool

    var notice: Notice? {
        var parts = [String]()
        if stopped { parts.append("Stopped") }
        if updated > 0 { parts.append(updated == 1 ? "1 app updated" : "\(updated) apps updated") }
        if failed > 0 { parts.append("\(failed) failed") }
        if omitted > 0 { parts.append("\(omitted) skipped") }
        if backupIssue { parts.append("Check History for details") }
        guard !parts.isEmpty else { return nil }
        return Notice(message: parts.joined(separator: " · "), warning: failed > 0 || backupIssue, history: updated + failed > 0)
    }
}

@MainActor @Observable final class Library {
    private let prefs: UserDefaults
    let loginItem: LoginItem
    var reviewAfterUpdate = false
    private(set) var reviewLogin = false
    var items = [Finding]()
    var page: Page = .updates
    var query = ""
    var scanning = false
    var scanned = 0
    var total = 0
    var lastScan: Date?
    var stages = [String: String]()
    var batchSize = 0
    var stopping = false
    var updatingApps: Bool { batchSize > 0 || restoring }
    var batchDone: Int { max(0, batchSize - queue.count) }
    var step = ""
    var queue = Set<String>()
    var errors = [String: String]()
    var blocked = Set<String>()
    var openApps = Set<String>()
    var welcome = false
    private var welcomeNotice: Notice?
    private var showSetupAfterWelcome = false
    var settings = false
    var confirmAuto = false
    var review = [Finding]() {
        didSet {
            if review.isEmpty { reviewReopen = [:]; reviewUnchecked = [] }
        }
    }
    private(set) var reviewReopen = [String: ReopenRequest]()
    private(set) var reviewUnchecked = Set<String>()
    func mustQuitManually(_ item: Finding) -> Bool {
        reviewUnchecked.contains(item.id) && reviewReopen[item.id] == nil
    }
    var history = [UpdateEvent]()
    var versions = [SavedVersion]()
    private(set) var cleaningVersions = false
    var cleanupNotice: Notice?
    private(set) var lastReplacement: ReplacementResult?
    var restoreChoice: SavedVersion?
    var notice: Notice?
    var hootRelease: HootRelease?
    var hootError: String?
    var checkingHootUp = false
    var hootInterrupted = false
    var updateNavigation = 0
    var checkedHootUp = false
    var updatingHootUp: SelfUpdateStep?
    var confirmHootUp = false
    private var hootCheck: Task<Void, Never>?
    private(set) var retention: PreviousVersionPolicy = .archive
    @ObservationIgnored private var loadingPreferences = false
    private(set) var recovery = [String: String]() {
        didSet { if !loadingPreferences { prefs.set(recovery, forKey: "recovery") } }
    }
    private(set) var checking: String?
    private(set) var restoring = false
    var skipped = [String: Set<String>]() {
        didSet { if !loadingPreferences { prefs.set(skipped.mapValues { $0.sorted() }, forKey: "skipped") } }
    }
    var excluded = Set<String>() {
        didSet { if !loadingPreferences { prefs.set(Array(excluded), forKey: "excluded") } }
    }
    var pending = Set<String>()
    private var choices: AppChoices
    var automatic: Bool {
        get { choices.automatic }
        set {
            choices.automatic = newValue && recovery.isEmpty
            prefs.set(choices.automatic, forKey: "automatic")
        }
    }
    var showMenu: Bool {
        get { choices.showMenu }
        set { choices.showMenu = newValue; prefs.set(newValue, forKey: "showMenu") }
    }
    var hideDockWhenClosed: Bool {
        get { choices.hideDockWhenClosed }
        set { choices.hideDockWhenClosed = newValue; prefs.set(newValue, forKey: "hideDockWhenClosed") }
    }

    // SwiftUI can remove the menu extra when the process is going away.
    // Only a change in an active session represents a user's preference.
    func menuExtraChanged(_ inserted: Bool) {
        guard !starting, !quitting, updatingHootUp == nil, inserted != showMenu else { return }
        showMenu = inserted
    }
    var hours = 6 { didSet { if !loadingPreferences { prefs.set(hours, forKey: "hours") } } }
    private(set) var starting = true
    private var started = false
    private var allowed = false
    private var lastXcodePreviews = false
    private var quitting = false
    private var restartWait: Task<Void, Never>?
    var confirmingRestart: Bool { restartWait != nil }
    private var worker: Task<Void, Never>?
    private var autoInProgress = false
    private var retryOnScan = Set<String>()
    private var checkedAt = [String: Date]()
    private var scheduler: Timer?
    private var localRefresh: Task<Void, Never>?
    private var archiveRefresh: Task<Void, Never>?
    private var lastPrune: Date?
    var busy: Bool { confirmingRestart || scanning || checking != nil || updatingApps || updatingHootUp != nil || cleaningVersions }
    var canCleanVersions: Bool {
        allowed && !quitting && !busy && restoreChoice == nil && review.isEmpty && !confirmAuto && !confirmHootUp
    }
    var canCheck: Bool {
        allowed && !quitting && !welcome && !busy && review.isEmpty && !confirmAuto && !settings &&
            restoreChoice == nil && !confirmHootUp
    }
    var updateCount: Int { updates.count + (hootRelease == nil ? 0 : 1) }
    var updates: [Finding] {
        items.filter { $0.release != nil && !isSkipped($0) }
    }
    var ready: [Finding] { updates.filter { $0.canInstall && !isOpen($0) } }
    var inUse: [Finding] { updates.filter { $0.canInstall && isOpen($0) } }
    var elsewhere: [Finding] { updates.filter { !$0.canInstall } }
    var checked: Int { items.filter(\.checked).count }
    var failed: [Finding] { items.filter { if case .failed = $0.status { true } else { false } } }
    var needsCheck: [Finding] { items.filter(\.needsCheck) }
    var incomplete: Bool { !failed.isEmpty || !needsCheck.isEmpty || !recovery.isEmpty || hootError != nil }
    var title: String {
        if confirmingRestart { return "Finishing update…" }
        if !allowed { return "Welcome to Hoot-Up" }
        if updatingHootUp != nil { return "Updating Hoot-Up…" }
        if cleaningVersions { return "Removing copies…" }
        if scanning { return "Checking apps…" }
        if checking != nil { return "Checking again…" }
        if restoring { return "Restoring app…" }
        if stopping { return "Stopping…" }
        if updatingApps { return batchSize == 1 ? "Updating app…" : "Updating \(batchSize) apps…" }
        if !recovery.isEmpty { return "Review needed" }
        if checkingHootUp && updateCount == 0 { return "Checking Hoot-Up…" }
        if items.isEmpty && updateCount == 0 && !incomplete { return "No apps found" }
        if updateCount == 0 { return incomplete ? "Check incomplete" : "No new updates" }
        return updateCount == 1 ? "1 update" : "\(updateCount) updates"
    }
    var subtitle: String {
        if confirmingRestart { return "Checking the new copy of Hoot-Up" }
        if let updatingHootUp { return updatingHootUp.label }
        if cleaningVersions { return "Verifying the selected archives" }
        if scanning { return total == 0 ? "Looking for apps on this Mac" : "\(scanned) of \(total) apps scanned" }
        if let checking { return items.first(where: { $0.id == checking })?.app.name ?? "Looking for changes" }
        if stopping { return "Finishing any changes already made" }
        if batchSize > 1 { return "\(batchDone) of \(batchSize) done · \(stages.count) in progress" }
        if let path = queue.first, let app = items.first(where: { $0.id == path }) {
            return "\(stages[path] ?? step) · \(app.app.name)"
        }
        if !recovery.isEmpty { return "Check recovery copies in History" }
        if checkingHootUp && updateCount == 0 { return "Looking for a signed release" }
        if updateCount == 0 { return "\(checked) checked · \(items.count - checked) unchecked" }
        if updates.isEmpty { return "A new Hoot-Up is ready" }
        return [hootRelease == nil ? nil : "Hoot-Up", ready.isEmpty ? nil : "\(ready.count) ready", inUse.isEmpty ? nil : "\(inUse.count) in use",
                elsewhere.isEmpty ? nil : "\(elsewhere.count) to finish elsewhere"].compactMap { $0 }.joined(separator: "  ·  ")
    }

    init(prefs: UserDefaults = .standard, loginItem: LoginItem = LoginItem()) {
        self.prefs = prefs
        self.loginItem = loginItem
        choices = AppChoices(prefs)
        prefs.register(defaults: ["hours": 6])
        loadUpdatePreferences()
    }

    // The scanner must see the exclusions and recovery holds from the same
    // launch as the Auto-update switch. Reading should never seed empty lists.
    private func loadUpdatePreferences() {
        loadingPreferences = true
        defer { loadingPreferences = false }
        let updates = UpdatePreferences(prefs)
        hours = prefs.integer(forKey: "hours")
        retention = updates.previousVersions
        recovery = updates.recovery
        excluded = updates.excluded
        skipped = updates.skipped
        history = UpdateEvent.recent(prefs)
        lastReplacement = ReplacementResult.load(prefs)
    }

    // Terminal can finish a batch while this window is in the background.
    func refreshJournal() {
        if !updatingApps && review.isEmpty { retention = PreviousVersionPolicy(prefs) }
        let latest = UpdateEvent.recent(prefs)
        if latest != history {
            history = latest
            if allowed { refreshVersions() }
        }
        let holds = UpdatePreferences(prefs).recovery
        guard holds != recovery else { return }
        recovery = holds
        if !holds.isEmpty {
            automatic = false
            pending.removeAll()
            apply(items)
        }
    }

    func start() {
        guard !started else { return }
        started = true
        guard HootRelease.restarting else {
            Task {
                await InstallerPrompt.offerIfNeeded()
                guard !quitting else { return }
                finishStarting()
            }
            return
        }
        restartWait = Task {
            let restart = await HootRelease.acknowledgeRestart()
            restartWait = nil
            guard !quitting else { return }
            finishStarting(after: restart)
            if case .interrupted = restart {
                hootInterrupted = true
                notice = Notice(message: "Hoot-Up couldn’t finish updating. Your previous version is open.", warning: true)
            } else if case .unconfirmed = restart {
                notice = Notice(message: "Hoot-Up \(HootRelease.installedLabel) opened, but the restart couldn’t be confirmed.", warning: true)
            }
        }
    }

    func restoreSettings(after restart: HootRelease.Restart?, build: Int?, installed: Bool) {
        guard installed else { return }
        guard case .updated(let id) = restart else {
            prefs.removeObject(forKey: RelaunchSettings.key)
            return
        }
        // The helper has confirmed the new process. Read again before the
        // first scan, including when upgrading from a pre-checkpoint build.
        prefs.synchronize()
        let saved = RelaunchSettings.consume(in: prefs, id: id, build: build)
        choices = AppChoices(prefs)
        loadUpdatePreferences()
        guard prefs.bool(forKey: "allowedChecks") else { return }
        if saved?.automaticPaused == true && recovery.isEmpty {
            notice = Notice(message: "Your update rules changed. Review exclusions, skipped versions and storage before turning Auto-update back on.", warning: true)
        }
        reviewLogin = loginItem.afterUpdate(wasEnabled: saved?.loginEnabled)
        reviewAfterUpdate = true
    }

    private func finishStarting(after restart: HootRelease.Restart? = nil) {
        let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init)
        restoreSettings(after: restart, build: build, installed: HootRelease.installed && !AppLocation.isTransient)
        allowed = !AppLocation.isTransient && prefs.bool(forKey: "allowedChecks")
        starting = false
        welcome = !allowed
        refreshOpen()
        if allowed { refreshVersions(); scan(preservingNotice: true) }
        scheduler = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshVersionsIfDue()
                self?.refreshDisk(schedule: true)
            }
        }
        scheduler?.tolerance = 10
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                      NSWorkspace.didWakeNotification] {
            center.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshOpen()
                    self?.refreshDisk(delay: .seconds(2), schedule: true)
                }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshDisk(delay: .milliseconds(300)) }
        }
    }

    func allowChecks(welcomeNotice: Notice? = nil, setUpInstalls: Bool = false) {
        guard !AppLocation.isTransient else { return }
        if !prefs.bool(forKey: "allowedChecks") { automatic = false }
        self.welcomeNotice = welcomeNotice
        showSetupAfterWelcome = setUpInstalls
        prefs.set(true, forKey: "allowedChecks")
        allowed = true
    }

    func dismissWelcome() {
        // A system dismissal or Quit cannot opt the user into network checks.
        // Terminate after the sheet has closed so it cannot block the quit.
        guard !quitting else { return }
        if allowed {
            refreshVersions()
            scan()
            if let welcomeNotice { notice = welcomeNotice }
            welcomeNotice = nil
            // Opening Settings while the sheet is closing can bring Hoot-Up back to the front.
            if showSetupAfterWelcome {
                showSetupAfterWelcome = false
                AccessGuide.show()
            }
        } else { NSApp.terminate(nil) }
    }

    func prepareToQuit() -> Task<Void, Never>? {
        quitting = true
        hootCheck?.cancel()
        localRefresh?.cancel()
        archiveRefresh?.cancel()
        if !cleaningVersions { worker?.cancel() }
        // A deliberate Quit must not be mistaken for a startup crash.
        return restartWait ?? worker
    }

    func refreshOpen() {
        openApps = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }
    func isOpen(_ item: Finding) -> Bool { openApps.contains(item.app.bundleID) }
    func isSkipped(_ item: Finding) -> Bool {
        guard let key = item.release?.key else { return false }
        return skipped[item.id]?.contains(key) == true
    }

    func skipRestoredRelease(_ saved: SavedVersion) {
        skipped[saved.path, default: []].insert(saved.releaseKey)
        pending.remove(saved.path)
    }

    func skip(_ item: Finding) {
        guard items.contains(item), !queue.contains(item.id), recovery[item.id] == nil, let key = item.release?.key else { return }
        if isSkipped(item) {
            skipped[item.id]?.remove(key)
            if skipped[item.id]?.isEmpty == true { skipped[item.id] = nil }
        } else {
            skipped[item.id, default: []].insert(key)
        }
        pending.remove(item.id)
    }
    func whenClosed(_ item: Finding) {
        if pending.contains(item.id) { pending.remove(item.id) }
        else if canCheck && items.contains(item) && item.permitsAuto && !isSkipped(item) { pending.insert(item.id) }
        tick()
    }
    func tick() {
        guard canCheck else { return }
        if lastScan == nil { scan(); return }
        if hours > 0, let lastScan, Date().timeIntervalSince(lastScan) >= Double(hours) * 3600 {
            scan()
        } else {
            runScheduled()
        }
    }
    func setAuto(_ on: Bool) {
        if on { confirmAuto = true }
        else {
            automatic = false
            if autoInProgress { worker?.cancel() }
        }
    }
    func runScheduled() {
        guard canCheck else { return }
        let targets = items.filter { item in
            recovery[item.id] == nil && item.shouldInstall(automatic: automatic, excluded: excluded.contains(item.id),
                               explicitlyQueued: pending.contains(item.id), hasError: errors[item.id] != nil,
                               running: isOpen(item), skipped: isSkipped(item) ? item.release?.key : nil)
        }
        guard !targets.isEmpty else { return }
        let fresh = targets.filter { isFresh($0) }
        if fresh.count != targets.count {
            if hours > 0 { scan(); return }
            for item in targets where !isFresh(item) {
                pending.remove(item.id)
                errors[item.id] = "This check expired. Choose Check Again from the ••• menu."
                retryOnScan.insert(item.id)
            }
        }
        let queued = fresh.filter { pending.contains($0.id) }
        // An explicit On Quit approval survives turning Auto-update off. Keep
        // these separate so switching it off cancels all automatic work.
        if !queued.isEmpty {
            begin(queued, scheduled: true, continueAutomatic: fresh.count > queued.count)
        } else {
            begin(fresh, scheduled: true)
        }
    }

    func isFresh(_ item: Finding) -> Bool {
        Finding.isFreshForScheduling(checkedAt[item.id] ?? lastScan)
    }

    // Returning from another updater should be cheap and must not reset
    // the network schedule. Coalesce relaunch, wake and activation events.
    func refreshDisk(delay: Duration = .zero, schedule: Bool = false) {
        guard canCheck else { return }
        let shouldSchedule = wasScheduled || schedule
        wasScheduled = shouldSchedule
        localRefresh?.cancel()
        localRefresh = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, canCheck else { return }
            refreshJournal()
            let before = items
            let snapshot = await Task.detached(priority: .utility) { Inventory.apps() }.value
            guard !Task.isCancelled, canCheck, items == before else { return }
            refreshOpen()
            let next = Scanner.reconcile(before, with: snapshot)
            if next != before { apply(next) }
            wasScheduled = false
            if shouldSchedule { tick() }
        }
    }

    private var wasScheduled = false

    func refreshVersionsIfDue() {
        guard allowed, !quitting, !updatingApps, !cleaningVersions else { return }
        if let lastPrune, Date().timeIntervalSince(lastPrune) < 3600,
           !versions.contains(where: { $0.expires <= Date() }) { return }
        refreshVersions()
    }

    private func refreshVersions() {
        guard !cleaningVersions else { return }
        archiveRefresh?.cancel()
        archiveRefresh = Task {
            let recent = await Installer.previousVersions()
            guard !Task.isCancelled else { return }
            versions = recent
            lastPrune = Date()
        }
    }

    func setRetention(_ policy: PreviousVersionPolicy) {
        guard !updatingApps, !cleaningVersions, !quitting else {
            cleanupNotice = Notice(message: "Wait for the current operation to finish before changing this setting.", warning: true)
            return
        }
        do {
            // The CLI and another running copy cannot change the disposition
            // of an in-flight update while it holds this same lock.
            let lock = prefs === UserDefaults.standard ? try UpdateLock.acquire() : nil
            defer { withExtendedLifetime(lock) {} }
            policy.save(in: prefs)
            prefs.synchronize()
            retention = policy
            cleanupNotice = nil
        } catch {
            cleanupNotice = Notice(message: Self.message(error, fallback: "Couldn’t change how previous versions are kept."), warning: true)
        }
    }

    func matchesRetention(_ approved: PreviousVersionPolicy) -> Bool {
        let current = PreviousVersionPolicy(prefs)
        if retention != current { retention = current }
        return current == approved
    }

    func deleteVersions(_ selection: [SavedVersion]) {
        guard !selection.isEmpty else { return }
        guard canCleanVersions, selection.allSatisfy(versions.contains) else {
            cleanupNotice = Notice(message: "The list changed or an update is running. Review the copies and try again.", warning: true)
            return
        }
        archiveRefresh?.cancel()
        cleanupNotice = nil
        cleaningVersions = true
        worker = Task {
            defer {
                worker = nil
                cleaningVersions = false
                if !quitting {
                    if page == .history { updateNavigation += 1 }
                    refreshXcodeChannel()
                    refreshDisk(schedule: true)
                }
            }
            do {
                let result = try await Installer.deletePreviousVersions(selection)
                versions = result.remaining
                let count = result.removed.count
                let summary = count == 1 ? "Deleted 1 copy" : "Deleted \(count) copies"
                let size = count > 0 ? " · \(result.removed.storageSize)" : ""
                let failure = count < selection.count
                let detail = failure ? ". Some copies changed or couldn’t be deleted." : ""
                cleanupNotice = Notice(message: summary + size + detail, warning: failure)
            } catch {
                cleanupNotice = Notice(message: Self.message(error, fallback: "Couldn’t delete the selected copies."), warning: true)
            }
        }
    }

    private func recordReplacement(allowed: Bool) {
        let result = ReplacementResult(allowed: allowed)
        lastReplacement = result
        result.save(in: prefs)
    }

    func apply(_ findings: [Finding], checkedPaths: Set<String> = [], lookupStarted: Date = Date()) {
        let old = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let next = findings.map { original in
            var item = original
            if recovery[item.id] != nil { item.status = .failed("Check the recovery copy before continuing.") }
            return item
        }
        let retained = Set(next.filter { old[$0.id] == $0 }.map(\.id))
        checkedAt = checkedAt.filter { retained.contains($0.key) }
        for item in next where checkedPaths.contains(item.id) && item.checked { checkedAt[item.id] = lookupStarted }
        errors = errors.filter { key, _ in
            retained.contains(key) && !(checkedPaths.contains(key) && retryOnScan.contains(key))
        }
        retryOnScan.formIntersection(errors.keys)
        blocked.formIntersection(errors.keys)
        // Approval applies only to the same installed bundle, download and review policy.
        pending.formIntersection(next.filter { $0.permitsAuto && retained.contains($0.id) }.map(\.id))
        items = next
    }

    // Recheck the whole Xcode group if the channel changed while a check was in flight.
    func refreshXcodeChannel() {
        guard lastXcodePreviews != prefs.bool(forKey: "includeXcodePreviews"), canCheck,
              let item = items.first(where: { $0.app.source == .xcode }) else { return }
        recheck(item, silent: true)
    }

    func recheck(_ item: Finding, silent: Bool = false) {
        guard canCheck, items.contains(item), recovery[item.id] == nil else { return }
        let previews = prefs.bool(forKey: "includeXcodePreviews")
        if item.app.source == .xcode { lastXcodePreviews = previews }
        let before = items
        checking = item.id
        if !silent { notice = nil }
        let startedAt = Date()
        Task {
            let findings = await Scanner.recheck(item, in: before, includeXcodePreviews: previews)
            checking = nil
            guard !quitting else { return }
            refreshOpen()
            apply(findings, checkedPaths: [item.id], lookupStarted: startedAt)
            if !silent {
                if let result = items.first(where: { $0.id == item.id && $0.app.bundleID == item.app.bundleID }) {
                    let message = result.release.map { "Update listed · \($0.version)" } ?? result.detail
                    notice = Notice(message: "\(result.app.name) · \(message)", warning: failed.contains(result))
                } else {
                    notice = Notice(message: "\(item.app.name) is no longer installed here.")
                }
            }
            refreshXcodeChannel()
            if silent { refreshDisk(schedule: true) }
        }
    }

    func scan(preservingNotice: Bool = false) {
        guard canCheck else { return }
        refreshJournal()
        checkHootUp()
        lastXcodePreviews = prefs.bool(forKey: "includeXcodePreviews")
        scanning = true
        if !preservingNotice { notice = nil }
        scanned = 0
        total = 0
        let startedAt = Date()
        Task {
            let findings = await Scanner.scan(includeXcodePreviews: lastXcodePreviews) { [weak self] count, total in
                await self?.report(count, total)
            }
            guard !quitting else { return }
            refreshOpen()
            apply(findings, checkedPaths: Set(findings.map(\.id)), lookupStarted: startedAt)
            lastScan = Date()
            scanning = false
            refreshXcodeChannel()
            runScheduled()
        }
    }

    private func report(_ count: Int, _ total: Int) { self.scanned = count; self.total = total }

    /// Scheduled scans only look for a release. Self-installation always
    /// requires a separate user action, even when Auto-update is on.
    func checkHootUp(manual: Bool = false) {
        guard HootRelease.enabled, allowed, !quitting, !welcome, !checkingHootUp,
              updatingHootUp == nil, !confirmHootUp else { return }
        checkingHootUp = true
        hootError = nil
        if manual { hootInterrupted = false }
        if manual && !settings { notice = nil }
        hootCheck = Task {
            defer { checkingHootUp = false; hootCheck = nil }
            do {
                let result = try await HootRelease.check()
                guard !quitting else { return }
                checkedHootUp = true
                hootRelease = result
                if manual && !settings && result == nil {
                    notice = Notice(message: "Hoot-Up \(HootRelease.installedLabel) is up to date.")
                }
            } catch {
                guard !quitting else { return }
                hootRelease = nil
                hootError = Self.message(error, fallback: "Couldn’t verify Hoot-Up’s latest release.")
            }
        }
    }

    func showHootUpUpdate() {
        page = .updates
        query = ""
        updateNavigation += 1
    }

    func selfUpdateFailed(_ message: String) {
        hootRelease = nil
        hootError = message
    }

    func installHootUp() {
        guard canCheck, !checkingHootUp, let release = hootRelease, HootRelease.installed else { return }
        notice = nil
        hootError = nil
        updatingHootUp = .preparing
        worker = Task {
            do {
                try await release.prepare(beforeRelaunch: { [self] id in
                    guard !quitting, allowed else { throw CancellationError() }
                    try RelaunchSettings.save(in: prefs, id: id, build: release.build, choices: choices,
                                              loginEnabled: loginItem.enabledBeforeUpdate())
                }) { [weak self] step in await self?.reportSelfUpdate(step) }
                // The child has authenticated the entire replacement. Only now
                // can we leave the current process and let it perform the swap.
                updatingHootUp = .relaunching
                worker = nil
                if !quitting { NSApp.terminate(nil) }
            } catch {
                prefs.removeObject(forKey: RelaunchSettings.key)
                updatingHootUp = nil
                worker = nil
                if Task.isCancelled { return }
                selfUpdateFailed(Self.message(error, fallback: "Hoot-Up couldn’t prepare its update. Try again or download the DMG."))
            }
        }
    }

    private func reportSelfUpdate(_ step: SelfUpdateStep) { updatingHootUp = step }

    func cancelSelfUpdate() {
        guard let updatingHootUp, updatingHootUp != .ready, updatingHootUp != .relaunching else { return }
        worker?.cancel()
    }

    func request(_ targets: [Finding], alwaysReview: Bool = false, optionalOpen: [Finding] = []) {
        guard canCheck, targets.allSatisfy({ items.contains($0) && $0.canInstall && !isSkipped($0) }) else { return }
        let choices = optionalOpen.filter { items.contains($0) && $0.canInstall && !isSkipped($0) && !targets.contains($0) }
        var requests = [String: ReopenRequest]()
        for item in choices { requests[item.id] = ReopenRequest.capture(item) }
        guard !targets.isEmpty || !choices.isEmpty else { return }
        if alwaysReview || !choices.isEmpty || targets.count > 1 || targets.contains(where: { !$0.permitsAuto }) || history.isEmpty {
            reviewReopen = requests
            reviewUnchecked = Set(choices.map(\.id))
            review = targets + choices.filter { requests[$0.id] != nil } + choices.filter { requests[$0.id] == nil }
        } else { begin(targets) }
    }

    func requestReopen(_ item: Finding) {
        guard canCheck, items.contains(item), item.canInstall, !isSkipped(item), recovery[item.id] == nil else { return }
        guard let request = ReopenRequest.capture(item) else {
            notice = Notice(message: "Couldn’t identify a single open copy of \(item.app.name). Quit it yourself, then check again.", warning: true)
            return
        }
        reviewReopen = [item.id: request]
        reviewUnchecked = []
        review = [item]
    }

    var finishingSwap: Bool { stopping || (restoring && step == "Restoring") }
    func stop() {
        guard !finishingSwap else { return }
        stopping = true
        worker?.cancel()
        if !restoring {
            automatic = false
            pending.removeAll()
        }
    }

    private func finishWorker(schedule: Bool = false) {
        stages = [:]
        batchSize = 0
        stopping = false
        queue = []
        worker = nil
        autoInProgress = false
        restoring = false
        step = ""
        refreshOpen()
        guard !quitting else { return }
        refreshVersions()
        refreshXcodeChannel()
        refreshDisk(schedule: schedule)
    }

    private func hold(_ item: Finding, _ error: RecoveryRequired) {
        automatic = false
        pending.removeAll()
        recovery[item.id] = error.folder
        record(item, error.localizedDescription, success: false)
        apply(items)
    }

    func acknowledgeRecovery(_ path: String) {
        guard canCheck, recovery[path] != nil else { return }
        guard let lock = acquireLock() else { return }
        defer { withExtendedLifetime(lock) {} }
        refreshJournal()
        recovery[path] = nil
        errors[path] = nil
        if let index = items.firstIndex(where: { $0.id == path }) {
            items[index].status = .recheck("Check this app again before updating.")
        }
    }

    private func acquireLock(scheduled: Bool = false) -> UpdateLock? {
        do { return try UpdateLock.acquire() }
        catch {
            if !scheduled {
                notice = Notice(message: Self.message(error, fallback: "Couldn’t start the update. Try again."), warning: true)
            }
            return nil
        }
    }

    func begin(_ targets: [Finding], scheduled: Bool = false, reopen: [String: ReopenRequest] = [:],
               continueAutomatic: Bool = false) {
        guard canCheck, !targets.isEmpty, !scheduled || reopen.isEmpty,
              let lock = acquireLock(scheduled: scheduled) else { return }
        let policy = retention
        guard matchesRetention(policy) else {
            notice = Notice(message: "The setting for previous versions changed. Review the updates again.", warning: true)
            return
        }
        refreshJournal()
        let requested = pending
        let plans = targets.map { item in
            InstallPlan(item, checked: scheduled ? (checkedAt[item.id] ?? lastScan) : nil, reopen: reopen[item.id])
        }
        notice = nil
        queue = Set(targets.map(\.id))
        batchSize = queue.count
        step = "Preparing"
        autoInProgress = scheduled && queue.isDisjoint(with: requested)
        worker = Task {
            var completed = 0, failed = 0, omitted = 0
            var backupIssue = false
            defer {
                let report = BatchResult(updated: completed, failed: failed, omitted: omitted,
                                         stopped: Task.isCancelled, backupIssue: backupIssue)
                notice = report.notice
                finishWorker(schedule: continueAutomatic && automatic && !Task.isCancelled && recovery.isEmpty)
            }
            await UpdateBatch.run(plans, lock: lock, policy: policy, access: { [self] allowed in
                recordReplacement(allowed: allowed)
            }, approve: { [self] plan in
                let item = plan.item
                guard !quitting, !stopping, matchesRetention(policy), items.contains(item), recovery[item.id] == nil,
                      !isSkipped(item), item.canInstall, plan.reopen != nil || !item.app.isRunning else { return false }
                return !scheduled || (isFresh(item) && item.permitsAuto &&
                    (requested.contains(item.id) || (automatic && !excluded.contains(item.id))))
            }, progress: { [self] item, stage in
                if stage == "Preparing" {
                    pending.remove(item.id)
                    errors[item.id] = nil
                    retryOnScan.remove(item.id)
                    blocked.remove(item.id)
                }
                stages[item.id] = stage
            }, completed: { [self] item, outcome in
                queue.remove(item.id)
                stages[item.id] = nil
                switch outcome {
                case .installed(let installation):
                    let next = item.afterUpdate()
                    if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = next }
                    if next.status == .current || next.needsCheck {
                        let detail = UpdateEvent.detail(item, after: next, installation: installation)
                        record(item, detail, success: true)
                        if installation.needsAttention { backupIssue = true }
                        completed += 1
                    } else {
                        record(item, next.detail, success: false)
                        failed += 1
                    }
                case .failed(let error):
                    failed += 1
                    if let recovery = error as? RecoveryRequired { hold(item, recovery); return }
                    if error is URLError { retryOnScan.insert(item.id) }
                    if error is ReplacementDenied { blocked.insert(item.id) }
                    let message = Self.message(error, fallback: "Update failed. Check again or use the app’s updater.")
                    errors[item.id] = message
                    record(item, message, success: false)
                case .omitted: omitted += 1
                case .cancelled: break
                }
            })
        }
    }

    func restore(_ saved: SavedVersion) {
        guard canCheck, versions.contains(saved), saved.expires > Date(), recovery[saved.path] == nil,
              let item = items.first(where: { saved.matches($0.app) }), !item.app.isRunning else {
            notice = Notice(message: "Close the app and check its installed version again.", warning: true)
            return
        }
        guard let lock = acquireLock() else { return }
        refreshJournal()
        guard recovery[saved.path] == nil else { return }
        let previousSkip = skipped[saved.path]
        // Persist before the exchange so a relaunch cannot silently undo a restore.
        skipRestoredRelease(saved)
        notice = nil
        restoring = true
        step = "Checking installed app"
        queue = [saved.path]
        worker = Task {
            defer { withExtendedLifetime(lock) {}; finishWorker() }
            do {
                let copy = try await Installer.restore(saved) { [weak self] status in await self?.progress(status) }
                recordReplacement(allowed: true)
                let message = "Restored \(saved.name) \(saved.label)"
                record(item, [message, copy.note].compactMap { $0 }.joined(separator: " · "), success: true)
                versions.removeAll { $0.id == saved.id }
                let snapshot = await Task.detached { Inventory.apps() }.value
                apply(Scanner.reconcile(items, with: snapshot))
                notice = Notice(message: "\(message). Skipping \(saved.installedLabel).", warning: copy != .trashed, history: true)
            } catch let error as RecoveryRequired {
                hold(item, error)
                notice = Notice(message: "Review \(saved.name)’s recovery copy.", warning: true, history: true)
            } catch {
                skipped[saved.path] = previousSkip
                if error is ReplacementDenied { recordReplacement(allowed: false) }
                if error is CancellationError {
                    notice = Notice(message: "Restore cancelled.")
                } else {
                    let detail = Self.message(error, fallback: "Couldn’t restore this version. Check the installed app.")
                    record(item, detail, success: false)
                    notice = Notice(message: detail, warning: true, history: true)
                }
            }
        }
    }

    private static func message(_ error: Error, fallback: String) -> String {
        // A system error can contain a signed URL or a temporary path.
        (error as? HootUpKit.Issue)?.errorDescription ?? (error as? ReplacementDenied)?.errorDescription
            ?? (error is URLError ? "Download failed. Check your connection." : fallback)
    }

    private func progress(_ text: String) { step = text }
    private func record(_ item: Finding, _ message: String, success: Bool) {
        history = UpdateEvent.record(item, message, success: success, in: prefs)
    }

    func clearHistory() {
        guard !updatingApps else { return }
        // Avoid losing a CLI event between reading and deleting the journal.
        let lock = prefs === UserDefaults.standard ? acquireLock() : nil
        guard prefs !== UserDefaults.standard || lock != nil else { return }
        defer { withExtendedLifetime(lock) {} }
        history = []
        lastReplacement = nil
        ReplacementResult.clear(in: prefs)
        prefs.removeObject(forKey: "events")
    }

    func matches(_ item: Finding) -> Bool {
        query.isEmpty || item.app.name.localizedCaseInsensitiveContains(query) ||
        item.app.source.rawValue.localizedCaseInsensitiveContains(query)
    }
    func open(_ item: Finding) {
        guard recovery[item.id] == nil, items.contains(item) else { return }
        let target: URL
        switch item.app.source {
        case .store: target = URL(string: "macappstore://showUpdatesPage")!
        case .setapp: target = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.setapp.DesktopClient") ?? item.app.url
        case .system: target = URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")!
        default: target = item.app.url
        }
        NSWorkspace.shared.open(target)
    }
}
