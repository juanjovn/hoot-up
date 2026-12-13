import HootUpKit
import ServiceManagement
import SwiftUI

enum SettingsTab: String, CaseIterable {
    case general = "General", updates = "Updates", storage = "Storage", tools = "Tools", privacy = "Privacy"
}

struct Preferences: View {
    @Bindable var model: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var tab: SettingsTab
    @State private var inverted = false

    init(model: Library, initialTab: SettingsTab = .general) {
        self.model = model
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Sky(checking: false, inverted: $inverted, layout: .settings)
                VStack(spacing: 0) {
                    HStack {
                        Text("Settings")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .tracking(-0.4).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { dismiss() } label: {
                            Text("Done").fontWeight(.semibold).frame(width: 66, height: 30)
                                .controlGlass()
                        }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.plain)
                    }
                    .padding(.leading, 7).padding(.trailing, 2).frame(height: 83)
                    HootTabs(label: "Settings section", choice: $tab).frame(height: 38)
                }
                .padding(.horizontal, 20).padding(.bottom, 10)
            }.frame(height: 131)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch tab {
                    case .general: GeneralSettings(model: model)
                    case .updates: UpdateSettings(model: model)
                    case .storage: SavedCopies(model: model, copies: model.versions, inSettings: true)
                    case .tools: ToolSettings()
                    case .privacy: PrivacySettings(model: model)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.top, 5).padding(.bottom, 20)
            }
            .id(tab.rawValue + (tab == .storage ? model.cleanupNotice?.message ?? "" : ""))
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: 540, height: 505)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: phase, initial: true) { _, phase in
            if phase == .active && !model.updatingApps { model.refreshJournal() }
        }
        .onExitCommand { dismiss() }
    }
}

struct SettingsGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(.primary.opacity(contrast == .increased ? 0.5 : 0.09))
                    .allowsHitTesting(false)
            }
    }
}

struct SettingsIcon: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(tint.gradient, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.18)))
            .accessibilityHidden(true)
    }
}

struct SettingsRow<Trailing: View>: View {
    let title: String
    let detail: String
    let symbol: String
    let tint: Color
    @ViewBuilder let trailing: () -> Trailing

    init(_ title: String, _ detail: String, icon: String, tint: Color,
         @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.detail = detail
        symbol = icon
        self.tint = tint
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if !detail.isEmpty {
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            trailing().fixedSize()
        }
        .padding(.horizontal, 15).padding(.vertical, 12)
    }
}

struct SettingsRule: View {
    var body: some View { Divider().padding(.leading, 55).opacity(0.72) }
}

struct SettingsSwitch: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        Toggle(title, isOn: $isOn).toggleStyle(.switch).labelsHidden().tint(.hootIndigo)
            .accessibilityLabel(title)
    }
}

private struct GeneralSettings: View {
    @Bindable var model: Library
    @Environment(\.scenePhase) private var phase
    @AppStorage("showMenu") private var showMenu = true
    @AppStorage("hideDockWhenClosed") private var hideDock = false
    @State private var status: SMAppService.Status = .notRegistered
    @State private var problem: String?

    var body: some View {
        SettingsGroup {
            SettingsRow("Check for updates", model.hours == 0 ? "Once when Hoot-Up opens." : "At launch and while Hoot-Up is running.",
                        icon: "clock.arrow.circlepath", tint: .hootIndigo) {
                Picker("Check for updates", selection: $model.hours) {
                    Text("Hourly").tag(1)
                    Text("Every 6 hours").tag(6)
                    Text("Daily").tag(24)
                    Text("At launch only").tag(0)
                }.labelsHidden().pickerStyle(.menu).frame(width: 137)
            }
            SettingsRule()
            SettingsRow("Show in menu bar", showMenu ? "Keep Hoot-Up running when you close the window." : "Closing the window quits Hoot-Up.",
                        icon: "menubar.rectangle", tint: .blue) {
                SettingsSwitch("Show in menu bar", isOn: $showMenu)
            }
            SettingsRule()
            SettingsRow("Hide Dock icon when closed", showMenu ? "Reopen from the menu bar to bring it back." : "Turn on Show in menu bar first.",
                        icon: "dock.rectangle", tint: .purple) {
                SettingsSwitch("Hide Dock icon when closed", isOn: Binding(
                    get: { showMenu && hideDock }, set: { hideDock = $0 }
                )).disabled(!showMenu)
            }
            SettingsRule()
            SettingsRow("Open at login", loginHint, icon: "power", tint: .teal) {
                if status == .requiresApproval {
                    Button("Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                } else {
                    SettingsSwitch("Open at login", isOn: Binding(get: { status == .enabled }, set: { changeLogin($0) }))
                        .disabled(!AppLocation.canConfigure)
                }
            }
        }
        .onChange(of: phase, initial: true) { _, _ in
            if AppLocation.canConfigure { status = SMAppService.mainApp.status }
        }
        SettingsGroup {
            HootUpdateSettings(model: model).padding(.horizontal, 12).padding(.vertical, 10)
        }
    }

    private var loginHint: String {
        if !AppLocation.canConfigure { return "Open Hoot-Up from Applications to set this up." }
        if let problem { return problem }
        if status == .requiresApproval { return "Allow Hoot-Up in System Settings → Login Items." }
        return "Start Hoot-Up when you sign in to your Mac."
    }

    private func changeLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            problem = nil
        } catch { problem = error.localizedDescription }
        status = SMAppService.mainApp.status
    }
}

private struct ToolSettings: View {
    @AppStorage("includeXcodePreviews") private var includeXcodePreviews = false

    var body: some View {
        CommandLineSettings()
        SettingsGroup {
            SettingsRow("Xcode previews", "Include compatible betas and release candidates.",
                        icon: "hammer.fill", tint: .blue) {
                SettingsSwitch("Include Xcode betas and release candidates", isOn: $includeXcodePreviews)
            }
            SettingsRule()
            SettingsRow("Get Xcode", "Use Xcodes or download from Apple.",
                        icon: "arrow.down.circle.fill", tint: .indigo) {
                Link("Downloads ↗", destination: XcodeCatalog.downloads)
            }
        }
    }
}
