import AppKit
import SwiftUI
import HootUpKit

struct Event: Identifiable, Codable {
    let id: UUID
    let time: Date
    let path: String
    let name: String
    let note: String
    let success: Bool
}

enum Page: String, CaseIterable {
    case updates = "Updates", library = "All Apps", history = "History"
}

@MainActor @Observable final class Library {
    private let prefs = UserDefaults.standard
    var items = [Finding]()
    var page: Page = .updates
    var query = ""
    var scanning = false
    var scanned = 0
    var total = 0
    var lastScan: Date?
    var active: String?
    var step = ""
    var queue = Set<String>()
    var errors = [String: String]()
    var blocked = Set<String>()
    var openApps = Set<String>()
    var welcome = false
    var settings = false
    var confirmAuto = false
    var review = [Finding]()
    var history = [Event]()
    var skipped = [String: String]() { didSet { prefs.set(skipped, forKey: "skipped") } }
    var excluded = Set<String>() { didSet { prefs.set(Array(excluded), forKey: "excluded") } }
    var pending = Set<String>()
    var automatic = false { didSet { prefs.set(automatic, forKey: "automatic") } }
    var hours = 6 { didSet { prefs.set(hours, forKey: "hours") } }
    private(set) var starting = true
    private var started = false
    private var allowed = false
    private var lastXcodePreviews = false
    private var quitting = false
    private var worker: Task<Void, Never>?
    private var autoInProgress = false
    private var retryOnScan = Set<String>()
    private var scheduler: Timer?
    var busy: Bool { scanning || active != nil }
    var canCheck: Bool { allowed && !quitting && !welcome && !busy && review.isEmpty && !confirmAuto && !settings }
    var updates: [Finding] {
        items.filter { $0.release != nil && !isSkipped($0) }
    }
    var ready: [Finding] { updates.filter { $0.canInstall && !isOpen($0) } }
    var inUse: [Finding] { updates.filter { $0.canInstall && isOpen($0) } }
    var elsewhere: [Finding] { updates.filter { !$0.canInstall } }
    var checked: Int { items.filter(\.checked).count }
    var failed: [Finding] { items.filter { if case .failed = $0.status { true } else { false } } }
    var title: String {
        if !allowed { return "Welcome to Hoot-Up" }
        if scanning { return "Checking apps…" }
        if active != nil { return "Updating apps…" }
        if items.isEmpty { return "No apps found" }
        if updates.isEmpty { return failed.isEmpty ? "No new updates" : "Check incomplete" }
        return updates.count == 1 ? "1 update" : "\(updates.count) updates"
    }
    var subtitle: String {
        if scanning { return total == 0 ? "Looking for apps on this Mac" : "\(scanned) of \(total) apps scanned" }
        if let active, let app = items.first(where: { $0.id == active }) { return "\(step) · \(app.app.name)" }
        if updates.isEmpty { return "\(checked) checked · \(items.count - checked) unchecked" }
        return [ready.isEmpty ? nil : "\(ready.count) ready", inUse.isEmpty ? nil : "\(inUse.count) in use",
                elsewhere.isEmpty ? nil : "\(elsewhere.count) to finish elsewhere"].compactMap { $0 }.joined(separator: "  ·  ")
    }

    init() {
        prefs.register(defaults: ["hours": 6])
        hours = prefs.integer(forKey: "hours")
        automatic = prefs.bool(forKey: "allowedChecks") && prefs.bool(forKey: "automatic")
        excluded = Set(prefs.stringArray(forKey: "excluded") ?? [])
        skipped = prefs.dictionary(forKey: "skipped") as? [String: String] ?? [:]
        history = (try? JSONDecoder().decode([Event].self, from: prefs.data(forKey: "events") ?? Data())) ?? []
    }

    func start() {
        guard !started else { return }
        started = true
        Task {
            await InstallerPrompt.offerIfNeeded()
            guard !quitting else { return }
            finishStarting()
        }
    }

    private func finishStarting() {
        starting = false
        allowed = !AppLocation.isTransient && prefs.bool(forKey: "allowedChecks")
        welcome = !allowed
        refreshOpen()
        if allowed { scan() }
        scheduler = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        scheduler?.tolerance = 10
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                      NSWorkspace.didWakeNotification] {
            center.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    self?.refreshOpen()
                    self?.tick()
                }
            }
        }
    }

    func allowChecks() {
        guard !AppLocation.isTransient else { return }
        prefs.set(true, forKey: "allowedChecks")
        allowed = true
    }

    func dismissWelcome() {
        // A system dismissal or Quit cannot opt the user into network checks.
        // Terminate after the sheet has closed so it cannot block the quit.
        if allowed { scan() }
        else if !quitting { NSApp.terminate(nil) }
    }

    func prepareToQuit() -> Task<Void, Never>? {
        quitting = true
        worker?.cancel()
        return worker
    }

    func refreshOpen() {
        openApps = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }
    func isOpen(_ item: Finding) -> Bool { openApps.contains(item.app.bundleID) }
    func isSkipped(_ item: Finding) -> Bool { item.isSkipped(version: skipped[item.id]) }
    func skip(_ item: Finding) {
        skipped[item.id] = isSkipped(item) ? nil : item.release?.key
        pending.remove(item.id)
    }
    func whenClosed(_ item: Finding) {
        if pending.contains(item.id) { pending.remove(item.id) }
        else { pending.insert(item.id) }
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
            item.shouldInstall(automatic: automatic, excluded: excluded.contains(item.id),
                               explicitlyQueued: pending.contains(item.id), hasError: errors[item.id] != nil,
                               running: isOpen(item), skipped: skipped[item.id])
        }
        guard !targets.isEmpty else { return }
        guard Finding.isFreshForScheduling(lastScan) else {
            if hours > 0 { scan() }
            else {
                for item in targets {
                    pending.remove(item.id)
                    errors[item.id] = "This check expired. Check for updates again."
                    retryOnScan.insert(item.id)
                }
            }
            return
        }
        begin(targets, scheduled: true)
    }

    // A channel change refreshes only the catalog, without starting an update batch.
    func refreshXcodeChannel() {
        let previews = prefs.bool(forKey: "includeXcodePreviews")
        guard allowed, !quitting, !scanning, lastXcodePreviews != previews else { return }
        let xcodes = items.filter { $0.app.source == .xcode }.map(\.app)
        guard !xcodes.isEmpty else { return }
        lastXcodePreviews = previews
        Task {
            let findings = await XcodeCatalog.findings(xcodes, previews: previews)
            guard !quitting, !scanning, lastXcodePreviews == previews else { return }
            for finding in findings {
                if let index = items.firstIndex(where: { $0.app == finding.app }) { items[index] = finding }
            }
        }
    }

    func scan() {
        guard canCheck else { return }
        lastXcodePreviews = prefs.bool(forKey: "includeXcodePreviews")
        scanning = true
        scanned = 0
        total = 0
        Task {
            let findings = await Scanner.scan(includeXcodePreviews: lastXcodePreviews) { [weak self] count, total in
                await self?.report(count, total)
            }
            refreshOpen()
            let old = items
            items = findings
            errors = errors.filter { key, _ in
                guard !retryOnScan.contains(key), let target = findings.first(where: { $0.id == key })?.release else { return false }
                return old.first(where: { $0.id == key })?.release?.key == target.key
            }
            retryOnScan.removeAll()
            blocked.formIntersection(errors.keys)
            // An On Quit approval covers only the exact app, download and review policy shown.
            pending = pending.filter { key in
                guard let next = findings.first(where: { $0.id == key }), next.permitsAuto else { return false }
                return old.first(where: { $0.id == key }) == next
            }
            lastScan = Date()
            scanning = false
            refreshXcodeChannel()
            runScheduled()
        }
    }
    private func report(_ count: Int, _ total: Int) { self.scanned = count; self.total = total }

    func request(_ targets: [Finding], alwaysReview: Bool = false) {
        guard canCheck, !targets.isEmpty else { return }
        if alwaysReview || targets.count > 1 || targets.contains(where: { !$0.permitsAuto }) || history.isEmpty { review = targets }
        else { begin(targets) }
    }

    func stop() {
        worker?.cancel()
        if automatic { automatic = false }
        pending.removeAll()
    }

    func begin(_ targets: [Finding], scheduled: Bool = false) {
        guard canCheck, let first = targets.first else { return }
        queue = Set(targets.map(\.id))
        active = first.id
        step = "Preparing"
        worker = Task {
            defer { active = nil; queue = []; worker = nil; autoInProgress = false; refreshOpen() }
            for item in targets {
                if Task.isCancelled || (scheduled && !Finding.isFreshForScheduling(lastScan)) { break }
                if scheduled && (!item.permitsAuto || (!pending.contains(item.id) && (!automatic || excluded.contains(item.id)))) { continue }
                if isSkipped(item) || !item.canInstall { continue }
                autoInProgress = scheduled && !pending.contains(item.id)
                active = item.id
                pending.remove(item.id)
                errors[item.id] = nil
                blocked.remove(item.id)
                step = "Preparing"
                do {
                    try await Installer.install(item) { [weak self] status in await self?.progress(status) }
                    let result = item.afterUpdate()
                    if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = result }
                    if result.status == .current {
                        let sameVersion = item.app.version == result.app.version
                        let from = sameVersion ? "Build " + item.app.build : item.app.version
                        let to = sameVersion ? "Build " + result.app.build : result.app.version
                        record(item, "\(from) → \(to)", success: true)
                    } else {
                        record(item, result.detail, success: false)
                    }
                } catch let recovery as RecoveryRequired {
                    automatic = false
                    pending.removeAll()
                    let message = recovery.localizedDescription
                    record(item, message, success: false)
                    if let index = items.firstIndex(where: { $0.id == item.id }) {
                        items[index].status = .failed("Check the recovery copy")
                    }
                    errors[item.id] = message
                    break
                } catch {
                    if error is CancellationError || (Task.isCancelled && error is URLError) { break }
                    if error is URLError { retryOnScan.insert(item.id) }
                    if error is ReplacementDenied { blocked.insert(item.id) }
                    // A system error can contain a signed URL or a temporary path.
                    let message = (error as? HootUpKit.Issue)?.errorDescription
                        ?? (error as? ReplacementDenied)?.errorDescription
                        ?? (error is URLError ? "Download failed. Check your connection." : "Update failed. Check again or use the app’s updater.")
                    errors[item.id] = message
                    record(item, message, success: false)
                }
                queue.remove(item.id)
            }
        }
    }
    private func progress(_ text: String) { step = text }
    private func record(_ item: Finding, _ message: String, success: Bool) {
        history.insert(Event(id: UUID(), time: Date(), path: item.id, name: item.app.name, note: message, success: success), at: 0)
        history = Array(history.prefix(100))
        prefs.set(try? JSONEncoder().encode(history), forKey: "events")
    }

    func clearHistory() { history = []; prefs.removeObject(forKey: "events") }

    func matches(_ item: Finding) -> Bool {
        query.isEmpty || item.app.name.localizedCaseInsensitiveContains(query) ||
        item.app.source.rawValue.localizedCaseInsensitiveContains(query)
    }
    func open(_ item: Finding) {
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
