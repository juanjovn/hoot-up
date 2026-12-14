import SwiftUI
import HootUpKit

struct MainView: View {
    @Bindable var model: Library
    @State private var filter: Source?
    @State private var coverage = false
    @State private var confirmClear = false

    private func visible(_ findings: [Finding]) -> [Finding] {
        findings.filter {
            model.page != .history && model.matches($0) &&
                (model.page != .library || filter == nil || $0.app.source == filter)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Summary(model: model, targets: visible(model.ready), inUse: visible(model.inUse))
            AppNavigation(model: model, filter: $filter)
            if !model.recovery.isEmpty && model.page != .history {
                HStack {
                    Label("An app needs a recovery check.", systemImage: "exclamationmark.triangle.fill")
                    Spacer()
                    Button("Review in History") { model.query = ""; model.page = .history }.buttonStyle(.link)
                }
                .padding(10).background(.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 22).padding(.bottom, 4)
            } else if let notice = model.notice {
                HStack(spacing: 9) {
                    Image(systemName: notice.warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(notice.warning ? Color.orange : Color.green)
                    Text(notice.message).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let command = notice.command {
                        Button("Copy Command") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(command, forType: .string)
                            model.notice = Notice(message: "Command copied. Paste it into Terminal to check for updates.")
                        }.help(command)
                    }
                    if notice.history && model.page != .history {
                        Button("View History") { model.page = .history; model.notice = nil }.buttonStyle(.link)
                    }
                    Button { model.notice = nil } label: {
                        Image(systemName: "xmark").frame(width: 20, height: 20)
                    }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss")
                }
                .font(.callout.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 7)
                .background(.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 22).padding(.bottom, 4)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !model.confirmingRestart {
                        switch model.page {
                        case .updates: updates
                        case .library: library
                        case .history: history
                        }
                    }
                }.padding(.horizontal, 25).padding(.bottom, 16)
            }
            .id(model.page.rawValue + (filter?.rawValue ?? "") + model.query + "-\(model.updateNavigation)")
            .scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack(spacing: 8) {
                Button { coverage.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: model.incomplete ? "exclamationmark.triangle" : "clock")
                        if let date = model.lastScan {
                            Text("Checked \(model.checked) of \(model.items.count) apps")
                            Text("·")
                            Text(date, style: .time)
                        } else { Text(model.scanning ? "First check in progress" : "No checks yet") }
                        Image(systemName: "chevron.up").font(.caption.bold())
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).font(.callout)
                .popover(isPresented: $coverage) { Coverage(model: model) }
                Spacer()
                Toggle("Auto-update", isOn: Binding(get: { model.automatic }, set: { model.setAuto($0) }))
                    .toggleStyle(.switch).controlSize(.small).font(.callout.weight(.medium))
                    .disabled(AppLocation.isTransient || model.restoring || model.updatingHootUp != nil)
                    .help("Automatically update eligible apps after they close")
            }.padding(.horizontal, 25).frame(height: 44).background(.bar)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 565, minHeight: 535)
        .onChange(of: model.page) { _, _ in model.query = ""; filter = nil }
        .disabled(model.starting)
        .sheet(isPresented: $model.welcome, onDismiss: { model.dismissWelcome() }) {
            Welcome { choice, notice in
                model.allowChecks(welcomeNotice: notice, setUpInstalls: choice == .setUpInstalls)
            }
        }
        .sheet(isPresented: $model.settings, onDismiss: {
            model.refreshXcodeChannel()
            model.refreshDisk(schedule: true)
        }) { Preferences(model: model) }
        .alert("Restore \(model.restoreChoice?.name ?? "app")?", isPresented: Binding(
            get: { model.restoreChoice != nil }, set: { if !$0 { model.restoreChoice = nil } }
        ), presenting: model.restoreChoice) { saved in
            Button("Restore", role: .destructive) {
                model.restoreChoice = nil
                model.restore(saved)
            }
            Button("Cancel", role: .cancel) {}
        } message: { saved in
            Text("Replace \(saved.installedLabel) with \(saved.label) at \((saved.path as NSString).abbreviatingWithTildeInPath)? Hoot-Up will move the newer copy to Trash and skip that release. Older versions can lack security fixes or be unable to read newer data. Your app data won’t be restored.")
        }
        .alert("Relaunch Hoot-Up?", isPresented: $model.confirmHootUp) {
            Button("Install & Relaunch") { model.confirmHootUp = false; model.installHootUp() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Relaunching clears this session’s On Quit queue. Other apps will stay open.")
        }
        .alert("Turn on automatic updates?", isPresented: $model.confirmAuto) {
            Button("Turn On") { model.confirmAuto = false; model.automatic = true; model.runScheduled() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Hoot-Up will start now and update eligible apps when they’re closed. Major releases and updates requiring review stay manual. You can exclude individual apps from their ••• menu.")
        }
        .sheet(isPresented: Binding(get: { !model.review.isEmpty }, set: { if !$0 { model.review = [] } })) {
            Review(model: model)
        }
    }

    @ViewBuilder private var updates: some View {
        if model.reviewAfterUpdate && model.query.isEmpty {
            HootUpdateReview(model: model).padding(.vertical, 8)
        }
        let failures = model.failed.filter(model.matches)
        let changed = model.needsCheck.filter(model.matches)
        let showSelf = (model.hootRelease != nil || model.hootError != nil || model.checkingHootUp || model.hootInterrupted || model.updatingHootUp != nil) &&
            (model.query.isEmpty || "Hoot-Up".localizedCaseInsensitiveContains(model.query))
        if showSelf { HootUpdateView(model: model) }
        let any = model.updates.contains(where: model.matches)
        if any {
            rows("Ready to update", model.ready.filter(model.matches))
            rows("In use", model.inUse.filter(model.matches))
            let elsewhere = model.elsewhere.filter(model.matches)
            rows("Finish elsewhere", elsewhere, explanation: "Update these apps at the source. Hoot-Up checks the installed version when you return.")
        } else if !showSelf && model.query.isEmpty && changed.isEmpty && failures.isEmpty && model.recovery.isEmpty {
            if model.scanning {
                empty("Looking for updates", icon: "magnifyingglass", detail: "Checking each app’s update source.")
            } else {
                empty("Nothing waiting", icon: "checkmark.circle",
                      detail: "Open All Apps to see what was checked, skipped, or managed elsewhere.")
            }
        } else if !showSelf && failures.isEmpty && changed.isEmpty && !model.query.isEmpty { noResults }
        rows("Check again", changed)
        rows("Couldn’t check", failures)
    }

    @ViewBuilder private var library: some View {
        let all = model.items.filter { model.matches($0) && (filter == nil || $0.app.source == filter) }
        if all.isEmpty { noResults }
        rows(filter?.rawValue ?? "Applications", all)
    }

    @ViewBuilder private var history: some View {
        let events = model.history.filter { model.query.isEmpty || $0.name.localizedCaseInsensitiveContains(model.query) }
        let backups = model.versions.filter { model.query.isEmpty || $0.name.localizedCaseInsensitiveContains(model.query) }
        let holds = model.recovery.keys.sorted().filter { model.query.isEmpty || URL(fileURLWithPath: $0).lastPathComponent.localizedCaseInsensitiveContains(model.query) }
        if !holds.isEmpty {
            section("Recovery needed", count: holds.count)
            ForEach(holds, id: \.self) { path in
                RecoveryRow(model: model, path: path)
            }
        }
        if model.query.isEmpty || !backups.isEmpty || model.cleanupNotice != nil {
            SavedCopies(model: model, copies: backups)
        }
        if events.isEmpty && backups.isEmpty && holds.isEmpty {
            if model.query.isEmpty {
                empty("No updates yet", icon: "clock.arrow.circlepath", detail: "Apps you update with Hoot-Up will appear here.")
            } else { noResults }
        } else if !events.isEmpty {
            HStack {
                section("Recent attempts", count: events.count)
                Spacer()
                Button("Clear All Attempts…") { confirmClear = true }.buttonStyle(.link)
                    .help("Clear the log and keep saved versions").disabled(model.busy)
                    .alert("Clear all attempts?", isPresented: $confirmClear) {
                        Button("Clear All", role: .destructive) { model.clearHistory() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This clears the log for all apps, including hidden results. Saved versions and recovery copies stay on this Mac.")
                    }
            }
            ForEach(events) { event in
                HStack(spacing: 11) {
                    Icon(path: event.path)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(event.name).font(.headline)
                        Text(event.note).foregroundStyle(.secondary).font(.callout).textSelection(.enabled)
                    }
                    Spacer()
                    Text(event.time.formatted(date: .abbreviated, time: .shortened)).font(.callout).foregroundStyle(.secondary)
                    Image(systemName: event.success ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(event.success ? Color.green : Color.orange)
                        .accessibilityLabel(event.success ? "Updated" : "Failed")
                }.padding(.vertical, 9)
            }
        }
    }

    private var noResults: some View {
        empty("No matches", icon: "magnifyingglass", detail: "Try a different app or source.")
    }

    private func empty(_ title: String, icon: String, detail: String) -> some View {
        ContentUnavailableView(title, systemImage: icon, description: Text(detail)).frame(maxWidth: .infinity, minHeight: 192)
    }

    private func section(_ title: String, count: Int) -> some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: 15, weight: .bold, design: .rounded))
            Text("\(count)").monospacedDigit().font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 6).padding(.vertical, 2).background(.secondary.opacity(0.12), in: Capsule())
                .foregroundStyle(.secondary)
        }.padding(.top, 14).padding(.bottom, 5)
    }

    @ViewBuilder private func rows(_ title: String, _ items: [Finding], explanation: String? = nil) -> some View {
        if !items.isEmpty {
            section(title, count: items.count)
            if let explanation {
                Text(explanation).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
            }
            ForEach(items) { item in
                AppRow(item: item, model: model)
                if item.id != items.last?.id { Divider().padding(.leading, 59).opacity(0.63) }
            }
        }
    }
}

struct Icon: View {
    let path: String
    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().interpolation(.high)
            .frame(width: 46, height: 46).accessibilityHidden(true)
    }
}

struct AppRow: View {
    let item: Finding
    var model: Library
    @State private var hovered = false
    @State private var copied = false
    @State private var showingXcode = false
    private var app: LocalApp { item.app }
    private var excluded: Bool { model.excluded.contains(item.id) }
    private var open: Bool { model.isOpen(item) }
    private var canReopen: Bool { open && item.canInstall && ReopenRequest.capture(item) != nil }
    private var queued: Bool { model.pending.contains(item.id) }
    private var auto: Bool { model.automatic && item.permitsAuto && !excluded }
    private var error: String? { model.errors[item.id] }
    private var hasOtherCopy: Bool {
        model.items.contains { $0.app.name == app.name && $0.id != item.id }
    }
    private var actionTitle: String {
        if error != nil { return "Retry" }
        return item.permitsAuto ? "Update" : "Review…"
    }

    var body: some View {
        HStack(spacing: 12) {
            Icon(path: item.id)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(app.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    if excluded {
                        Image(systemName: "pause.circle").foregroundStyle(.secondary).help("Automatic updates off for this app")
                    }
                }
                HStack(spacing: 6) {
                    Text(app.source == .xcode && !app.build.isEmpty ? "\(app.version) (\(app.build))" : app.version)
                        .foregroundStyle(.secondary)
                    if let release = item.release {
                        Image(systemName: "arrow.forward").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                        Text(app.source != .xcode && release.version == app.version ? "Build " + (release.build ?? release.version) : release.version)
                            .foregroundStyle(Color.accentColor).fontWeight(.medium)
                    }
                }.font(.callout).monospacedDigit().lineLimit(1).minimumScaleFactor(0.84).help(item.detail)
                if hasOtherCopy {
                    Text((item.id as NSString).abbreviatingWithTildeInPath)
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if item.status != .current && !item.canInstall {
                    Text(item.detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if item.release?.intermediate == true {
                    Text("Required before the next release").font(.callout).foregroundStyle(.secondary)
                }
                if let error {
                    Text(error).font(.callout).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    if model.blocked.contains(item.id) {
                        Button("Open App Management…") { AccessGuide.show() }.buttonStyle(.link)
                    }
                }
            }
            Spacer(minLength: 0)
            if model.stages[item.id] == nil && (!open || !item.canInstall) &&
                (item.release != nil || item.status == .current || app.source == .chrome) {
                Text(app.source == .catalog ? "Catalog" : app.source.rawValue)
                    .font(.callout).lineLimit(1).foregroundStyle(.secondary).help(app.source.rawValue)
            }
            actions.frame(minWidth: 88, alignment: .trailing)
            Menu { options } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).frame(width: 24, height: 26)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
             .accessibilityLabel("Options for \(app.name)")
        }
        .padding(.vertical, 9).frame(minHeight: 66)
        .background(RoundedRectangle(cornerRadius: 12).fill(.secondary.opacity(hovered ? 0.075 : 0)).padding(.horizontal, -9))
        .contentShape(Rectangle()).onHover { hovered = $0 }
        .contextMenu { options }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var actions: some View {
        if let stage = model.stages[item.id] {
            HStack(spacing: 7) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(stage).font(.callout).lineLimit(1).foregroundStyle(.secondary)
            }.accessibilityElement(children: .combine)
        } else if item.id == model.checking || (model.restoring && model.queue.contains(item.id)) {
            ProgressView().controlSize(.small).accessibilityLabel(model.checking != nil ? "Checking" : model.step)
        } else if model.recovery[item.id] != nil {
            Button("Review…") { model.query = ""; model.page = .history }
        } else if item.needsCheck || model.failed.contains(item) {
            Button("Check Again") { model.recheck(item) }.disabled(!model.canCheck)
        } else if model.queue.contains(item.id) {
            Text("Queued").foregroundStyle(.secondary)
        } else if model.isSkipped(item) {
            Button("Unskip") { model.skip(item) }
        } else if item.canInstall && open {
            HStack(spacing: 8) {
                if auto && error == nil {
                    Text("On quit").font(.callout).foregroundStyle(.secondary)
                } else if queued {
                    Button("Cancel") { model.whenClosed(item) }
                        .accessibilityLabel("Cancel update for \(app.name)")
                } else if item.permitsAuto {
                    Button("On Quit") { model.whenClosed(item) }
                        .disabled(!model.canCheck)
                        .help("Update when you quit \(app.name) in this session")
                        .accessibilityLabel("Update \(app.name) on quit")
                }
                if canReopen {
                    Button("Update & Reopen…") { model.requestReopen(item) }
                        .disabled(!model.canCheck)
                        .help("Quit, update and reopen \(app.name)")
                        .accessibilityLabel("Quit, update and reopen \(app.name)")
                } else if !item.permitsAuto {
                    Text("Quit first").foregroundStyle(.secondary)
                }
            }
        } else if queued {
            if auto {
                Button("Skip Version") { model.skip(item) }
                    .help("Cancel the queued update and prevent this version from installing automatically")
            } else {
                Button("Cancel") { model.whenClosed(item) }
                    .accessibilityLabel("Cancel update for \(app.name)")
            }
        } else if item.canInstall {
            Button { model.request([item], alwaysReview: hasOtherCopy) } label: {
                Text(actionTitle)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.accentColor)
                    .frame(minWidth: 70, minHeight: 27)
                    .padding(.horizontal, 6).background(Color.accentColor.opacity(0.11), in: Capsule())
            }.buttonStyle(.plain).disabled(model.busy).opacity(model.busy ? 0.55 : 1)
                .accessibilityLabel("\(actionTitle) \(app.name)")
        } else if item.status == .current {
            Label("Current", systemImage: "checkmark").font(.callout).foregroundStyle(.secondary)
        } else if app.source == .xcode, let choices = item.release?.xcodeOptions, let primary = choices.first {
            Button("Get Xcode…") { showingXcode = true }
                .help("Get Xcode \(primary.label) from Apple or use Xcodes")
                .popover(isPresented: $showingXcode) {
                    XcodeActions(primary: primary, stable: choices.dropFirst().first)
                }
        } else if app.source == .xcode {
            Link("Apple ↗", destination: XcodeCatalog.downloads)
                .help("Find Xcode on Apple Developer Downloads")
        } else if let token = app.cask, item.release != nil {
            Button(copied ? "Copied" : "Copy Command") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("brew upgrade --cask --greedy-auto-updates \(token)", forType: .string)
                copied = true
            }
        } else {
            Button(app.source == .store ? "App Store ↗" : app.source == .setapp ? "Setapp ↗" : app.source == .chrome ? "Chrome ↗" : "Open ↗") { model.open(item) }
                .help(app.source == .chrome ? "In Chrome, choose Chrome → About Google Chrome." : item.detail)
        }
    }

    @ViewBuilder private var options: some View {
        if canReopen && !model.isSkipped(item) {
            Button("Quit, Update & Reopen…") { model.requestReopen(item) }.disabled(!model.canCheck)
        }
        if model.recovery[item.id] == nil {
            Button("Check Again") { model.recheck(item) }.disabled(!model.canCheck)
        }
        if let release = item.release {
            if let url = release.notes {
                Button(app.source == .store ? "View in App Store" : "Release Notes") { NSWorkspace.shared.open(url) }
            }
            Button(model.isSkipped(item) ? "Unskip This Version" : "Skip This Version") { model.skip(item) }
                .disabled(model.queue.contains(item.id))
            Divider()
        }
        if (app.source == .catalog || app.source == .sparkle) && (item.release == nil || item.canInstall) && model.recovery[item.id] == nil {
            Button(excluded ? "Allow Automatic Updates" : "Exclude from Automatic Updates") {
                if excluded { model.excluded.remove(item.id) } else { model.excluded.insert(item.id) }
            }.disabled(model.queue.contains(item.id))
        }
        if model.recovery[item.id] == nil {
            Button("Open \(app.name)") { NSWorkspace.shared.open(app.url) }
                .disabled(model.queue.contains(item.id))
        }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
    }
}
