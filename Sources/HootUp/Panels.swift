import SwiftUI
import ServiceManagement
import HootUpKit

struct Preferences: View {
    @Bindable var model: Library
    @Environment(\.dismiss) var dismiss
    @AppStorage("showMenu") var showMenu = true
    @AppStorage("includeXcodePreviews") private var includeXcodePreviews = false
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var problem: String?
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 22).padding(.top, 20)
            Form {
                HootUpdateSettings(model: model)
                Section {
                    Picker("Check for updates", selection: $model.hours) {
                        Text("Hourly").tag(1)
                        Text("Every 6 hours").tag(6)
                        Text("Daily").tag(24)
                        Text("At launch only").tag(0)
                    }
                    Toggle("Show in menu bar", isOn: $showMenu)
                    Toggle("Open at login", isOn: Binding(get: { login }, set: { changeLogin($0) }))
                        .disabled(!AppLocation.canConfigure)
                    if let problem { Text(problem).font(.callout).foregroundStyle(.secondary) }
                } footer: {
                    Text("Keep Hoot-Up running for scheduled checks. Closing the window keeps the menu bar available when enabled.")
                }
                Section("App Management") {
                    Text(AppLocation.canConfigure
                         ? "macOS may require permission to replace apps. You can check for updates without it."
                         : "Open Hoot-Up.app from Applications to set up App Management or Open at Login.")
                        .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
                    Button("Open App Management…") {
                        dismiss()
                        AccessGuide.show()
                    }.disabled(!AppLocation.canConfigure)
                }
                Section("Automatic updates") {
                    Text(model.automatic ? "Automatic updates are on" : "Automatic updates are off").font(.headline)
                    Text("Use the switch in the main window to update eligible apps after they close. Major versions, phased releases and apps excluded with the ••• menu stay manual.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !model.excluded.isEmpty {
                        Button("Reset \(model.excluded.count) Exclusions") { model.excluded.removeAll() }
                    }
                    if !model.skipped.isEmpty {
                        Button("Unskip All Versions") { model.skipped.removeAll() }.disabled(model.restoring)
                    }
                }
                Section("Previous versions") {
                    Toggle("Keep the last version for 7 days", isOn: $model.keepPrevious)
                        .disabled(model.updatingApps)
                    Text(model.keepPrevious
                         ? "Hoot-Up saves one compressed copy of each other app it updates. Restore it from History. If saving fails, the old copy goes to Trash."
                         : "Future updates move the previous app to Trash. Existing archives will expire on schedule.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !model.versions.isEmpty {
                        let size = model.versions.reduce(Int64.zero) { $0 + $1.size }
                        Button("View in History · \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))") {
                            model.query = ""
                            model.page = .history
                            dismiss()
                        }
                    }
                }
                Section("Xcode") {
                    Toggle("Include betas and release candidates", isOn: $includeXcodePreviews)
                    Text("Check Xcode Releases for compatible builds. Choose Get Xcode to use Xcodes or download from Apple.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Link("Open Apple Developer Downloads", destination: XcodeCatalog.downloads)
                }
                CommandLineSettings()
                Section("Other sources") {
                    Text("For App Store apps, open App Store → Settings and turn on Automatic Updates. Setapp handles its own library.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open App Store") { NSWorkspace.shared.open(URL(string: "macappstore://showUpdatesPage")!) }
                }
                Section("Privacy") {
                    Text("Checks contact publishers, Apple for App Store IDs and Homebrew for catalog entries. Hoot-Up checks Google’s Mac rollout for Chrome and Xcode Releases for Xcode when installed. Official builds fetch Hoot-Up’s signed release list from GitHub. History and saved versions stay on this Mac.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.formStyle(.grouped)
        }
        .frame(width: 455, height: 525)
    }

    private func changeLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            problem = SMAppService.mainApp.status == .requiresApproval ? "Allow Hoot-Up in System Settings → Login Items." : nil
        } catch { problem = error.localizedDescription }
        login = SMAppService.mainApp.status == .enabled
    }
}

struct Review: View {
    var model: Library
    @State private var excluded: Set<String>
    init(model: Library) {
        self.model = model
        _excluded = State(initialValue: model.reviewUnchecked)
    }

    private var selected: [Finding] {
        model.review.filter { !excluded.contains($0.id) && !model.mustQuitManually($0) }
    }
    private var willReopen: Bool { selected.contains { model.reviewReopen[$0.id] != nil } }
    private var action: String {
        if willReopen { return "Quit, Update & Reopen" }
        return selected.count == 1 ? "Update 1 App" : "Update \(selected.count) Apps"
    }
    private var duplicateNames: Set<String> {
        Set(Dictionary(grouping: model.items, by: { $0.app.name }).filter { $0.value.count > 1 }.keys)
    }

    private func versions(_ item: Finding) -> String {
        guard let release = item.release else { return item.app.version }
        if release.version == item.app.version, let build = release.build {
            return "\(release.version) · Build \(item.app.build) → \(build)"
        }
        return "\(item.app.version) → \(release.version)"
    }

    var body: some View {
        let duplicates = duplicateNames
        VStack(alignment: .leading, spacing: 14) {
            Text("Review updates").font(.title.bold())
            Text(model.keepPrevious
                 ? "Hoot-Up keeps one previous version per app for 7 days in History, with Trash as a fallback."
                 : "Hoot-Up moves the previous version of each app to Trash.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            if !model.reviewReopen.isEmpty {
                Label(willReopen
                      ? "Save your work first. Once each update is verified, Hoot-Up asks the app to quit and reopens it after installation. It never forces a quit. Windows may not return."
                      : "Open apps start unchecked. Select one to quit, update and reopen it.",
                      systemImage: willReopen ? "exclamationmark.triangle" : "info.circle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(model.review) { item in
                        Toggle(isOn: Binding(get: { !excluded.contains(item.id) }, set: { enabled in
                            if enabled { excluded.remove(item.id) } else { excluded.insert(item.id) }
                        })) {
                            HStack {
                                Icon(path: item.id)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.app.name).font(.headline)
                                    Text(versions(item)).foregroundStyle(.secondary)
                                    if model.reviewReopen[item.id] != nil {
                                        Label("Quit, update & reopen", systemImage: "arrow.triangle.2.circlepath")
                                            .font(.caption.bold()).foregroundStyle(.tint)
                                    } else if model.mustQuitManually(item) {
                                        Text("Quit this app yourself, then review again.").font(.caption).foregroundStyle(.primary)
                                    }
                                    if duplicates.contains(item.app.name) {
                                        Text((item.id as NSString).abbreviatingWithTildeInPath)
                                            .font(.caption).foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Spacer()
                                if !item.permitsAuto { Text("Manual").font(.callout).foregroundStyle(.secondary) }
                                if let size = item.release?.size {
                                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)).font(.callout)
                                }
                            }.contentShape(Rectangle())
                        }.toggleStyle(.checkbox).disabled(model.mustQuitManually(item)).padding(.vertical, 4)
                    }
                }.padding(.horizontal, 4)
            }.frame(height: min(model.reviewReopen.isEmpty ? 238 : 180,
                                CGFloat(model.review.count) * (duplicates.isEmpty && model.reviewReopen.isEmpty && model.reviewUnchecked.isEmpty ? 58 : 84)))
            if model.automatic || model.review.contains(where: { model.pending.contains($0.id) }) {
                Text("Unchecking an app affects this batch only. To prevent a scheduled update, choose Skip This Version in the app’s ••• menu.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button("App Management…") { AccessGuide.show() }.buttonStyle(.link)
                    .disabled(!AppLocation.canConfigure)
                Spacer()
                Button("Cancel") { model.review = [] }.keyboardShortcut(.cancelAction)
                Button(action) {
                    let targets = selected
                    let reopen = model.reviewReopen
                    model.review = []
                    model.begin(targets, reopen: reopen)
                }.disabled(selected.isEmpty || model.busy).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 510)
    }
}

struct Coverage: View {
    var model: Library
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Update coverage").font(.title3.bold())
            Text("\(model.checked) of \(model.items.count) apps checked").foregroundStyle(.secondary)
            ForEach(Source.allCases, id: \.self) { source in
                let group = model.items.filter { $0.app.source == source }
                if !group.isEmpty {
                    HStack {
                        Text(source.rawValue)
                        Spacer()
                        Text("\(group.filter(\.checked).count) / \(group.count)").monospacedDigit()
                    }
                }
            }
            Divider()
            Text("Apps with no compatible source stay unchecked. Setapp manages its own updates.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("See All Apps") { model.page = .library; dismiss() }
        }.padding(18).frame(width: 260)
    }
}
