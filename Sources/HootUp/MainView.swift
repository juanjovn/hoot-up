import SwiftUI
import HootUpKit

struct MainView: View {
    @Bindable var model: Library
    @State private var filter: Source?
    @State private var coverage = false

    private var visibleReady: [Finding] {
        model.ready.filter {
            model.page != .history && model.matches($0) &&
                (model.page != .library || filter == nil || $0.app.source == filter)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Summary(model: model, targets: visibleReady)
            AppNavigation(model: model, filter: $filter)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    switch model.page {
                    case .updates: updates
                    case .library: library
                    case .history: history
                    }
                }.padding(.horizontal, 25).padding(.bottom, 16)
            }
            .id(model.page.rawValue + (filter?.rawValue ?? "") + model.query)
            .scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack(spacing: 8) {
                Button { coverage.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: model.failed.isEmpty ? "clock" : "exclamationmark.triangle")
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
                    .disabled(AppLocation.isTransient)
                    .help("Automatically update eligible apps after they close")
            }.padding(.horizontal, 25).frame(height: 44).background(.bar)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 565, minHeight: 535)
        .onChange(of: model.page) { _, _ in model.query = ""; filter = nil }
        .disabled(model.starting)
        .sheet(isPresented: $model.welcome, onDismiss: { model.dismissWelcome() }) {
            Welcome(onContinue: { model.allowChecks() })
        }
        .sheet(isPresented: $model.settings, onDismiss: { model.refreshXcodeChannel() }) { Preferences(model: model) }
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
        let failures = model.failed.filter(model.matches)
        let any = model.updates.contains(where: model.matches)
        if any {
            rows("Ready to update", model.ready.filter(model.matches))
            rows("In use", model.inUse.filter(model.matches))
            let elsewhere = model.elsewhere.filter(model.matches)
            rows("Finish elsewhere", elsewhere, explanation: "Use the linked store, developer or package manager. Hoot-Up leaves these updates out of batches.")
        } else if model.query.isEmpty {
            if model.scanning {
                empty("Looking for updates", icon: "magnifyingglass", detail: "Checking each app’s update source.")
            } else {
                empty(model.failed.isEmpty ? "Nothing waiting" : "Some checks failed",
                      icon: model.failed.isEmpty ? "checkmark.circle" : "wifi.exclamationmark",
                      detail: "Open All Apps to see what was checked, skipped, or managed elsewhere.")
            }
        } else if failures.isEmpty { noResults }
        rows("Couldn’t check", failures)
    }

    @ViewBuilder private var library: some View {
        let all = model.items.filter { model.matches($0) && (filter == nil || $0.app.source == filter) }
        if all.isEmpty { noResults }
        rows(filter?.rawValue ?? "Applications", all)
    }

    @ViewBuilder private var history: some View {
        let events = model.history.filter { model.query.isEmpty || $0.name.localizedCaseInsensitiveContains(model.query) }
        if events.isEmpty {
            if model.query.isEmpty {
                empty("No updates yet", icon: "clock.arrow.circlepath", detail: "Apps you update with Hoot-Up will appear here.")
            } else { noResults }
        } else {
            HStack {
                section("Recent attempts", count: events.count)
                Spacer()
                Button("Clear History") { model.clearHistory() }.buttonStyle(.link)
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
                    } else if item.status != .current {
                        Text("·").foregroundStyle(.secondary)
                        Text(item.detail).foregroundStyle(.secondary)
                    }
                }.font(.callout).monospacedDigit().lineLimit(1).help(item.detail)
                if hasOtherCopy {
                    Text((item.id as NSString).abbreviatingWithTildeInPath)
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if item.release != nil && !item.canInstall {
                    Text(item.detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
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
            if item.release != nil || item.status == .current {
                Text(app.source == .catalog ? "Catalog" : app.source.rawValue)
                    .font(.callout).foregroundStyle(.secondary).help(app.source.rawValue)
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
        if item.id == model.active {
            HStack { ProgressView().controlSize(.small); Text(model.step).font(.callout) }
        } else if model.queue.contains(item.id) {
            Text("Queued").foregroundStyle(.secondary)
        } else if model.isSkipped(item) {
            Button("Unskip") { model.skip(item) }
        } else if queued {
            if auto {
                Button("Skip Version") { model.skip(item) }
                    .help("Cancel the queued update and prevent this version from installing automatically")
            } else {
                Button("Cancel") { model.whenClosed(item) }
                    .accessibilityLabel("Cancel update for \(app.name)")
            }
        } else if item.canInstall {
            if open {
                if auto && error == nil {
                    Text("On quit").font(.callout).foregroundStyle(.secondary)
                } else if !item.permitsAuto {
                    Text("Quit to review").font(.callout).foregroundStyle(.secondary)
                } else {
                    Button("On Quit") { model.whenClosed(item) }
                        .help("Update when you quit \(app.name) in this session")
                        .accessibilityLabel("Update \(app.name) on quit")
                }
            } else {
                Button { model.request([item], alwaysReview: hasOtherCopy) } label: {
                    Text(actionTitle)
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.accentColor)
                        .frame(minWidth: 70, minHeight: 27)
                        .padding(.horizontal, 6).background(Color.accentColor.opacity(0.11), in: Capsule())
                }.buttonStyle(.plain).disabled(model.busy).opacity(model.busy ? 0.55 : 1)
                    .accessibilityLabel("\(actionTitle) \(app.name)")
            }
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
            Button(app.source == .store ? "App Store ↗" : app.source == .setapp ? "Setapp ↗" : "Open ↗") { model.open(item) }
                .help(item.detail)
        }
    }

    @ViewBuilder private var options: some View {
        if let release = item.release {
            if let url = release.notes {
                Button(app.source == .store ? "View in App Store" : "Release Notes") { NSWorkspace.shared.open(url) }
            }
            Button(model.isSkipped(item) ? "Restore This Version" : "Skip This Version") { model.skip(item) }
                .disabled(model.queue.contains(item.id))
            Divider()
        }
        if app.source == .catalog || app.source == .sparkle {
            Button(excluded ? "Allow Automatic Updates" : "Exclude from Automatic Updates") {
                if excluded { model.excluded.remove(item.id) } else { model.excluded.insert(item.id) }
            }.disabled(model.active == item.id)
        }
        Button("Open \(app.name)") { NSWorkspace.shared.open(app.url) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
    }
}
