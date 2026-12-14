import HootUpKit
import SwiftUI

struct UpdateSettings: View {
    let model: Library
    @State private var confirmation: Change?

    private enum Change {
        case automatic, exclusions, skipped

        var question: String {
            switch self {
            case .automatic: "Turn on automatic updates?"
            case .exclusions: "Reset all exclusions?"
            case .skipped: "Unskip all versions?"
            }
        }

        var detail: String {
            switch self {
            case .automatic:
                "When you close Settings, Hoot-Up will update eligible closed apps. Future checks will do the same. Major releases and updates that require review stay manual."
            case .exclusions:
                "Previously excluded apps will be eligible for automatic updates when Auto-update is on."
            case .skipped:
                "Skipped releases will appear again, including any versions you rolled back. Eligible releases can install when Auto-update is on."
            }
        }
    }

    var body: some View {
        SettingsGroup {
            SettingsRow("Auto-update", "Update eligible apps when they’re closed. Major and phased releases stay manual.",
                        icon: "arrow.triangle.2.circlepath", tint: .hootIndigo) {
                SettingsSwitch("Auto-update", isOn: Binding(get: { model.automatic }, set: { on in
                    if on { confirmation = .automatic } else { model.setAuto(false) }
                }))
                .disabled(AppLocation.isTransient || model.restoring || model.updatingHootUp != nil || model.cleaningVersions)
            }
            if !model.excluded.isEmpty {
                SettingsRule()
                SettingsRow("Excluded apps", "\(model.excluded.count) excluded from automatic updates.",
                            icon: "hand.raised.fill", tint: .orange) {
                    Button("Reset All…") { confirmation = .exclusions }.disabled(model.updatingApps)
                }
            }
            if !model.skipped.isEmpty {
                SettingsRule()
                SettingsRow("Skipped versions", "Hidden releases for \(model.skipped.count) \(model.skipped.count == 1 ? "app" : "apps").",
                            icon: "forward.end.fill", tint: .purple) {
                    Button("Unskip All…") { confirmation = .skipped }.disabled(model.updatingApps)
                }
            }
        }
        .alert(confirmation?.question ?? "", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { change in
            switch change {
            case .automatic: Button("Turn On") { model.automatic = true }
            case .exclusions: Button("Reset All") { model.excluded.removeAll() }
            case .skipped: Button("Unskip All") { model.skipped.removeAll() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { change in
            Text(change.detail)
        }

        AppManagementCard(result: model.lastReplacement)
        SettingsGroup {
            SettingsRow("App Store & Setapp", "Turn on Automatic Updates in App Store settings. Setapp manages its own apps.",
                        icon: "bag.fill", tint: .blue) {
                Button("App Store ↗") { NSWorkspace.shared.open(URL(string: "macappstore://showUpdatesPage")!) }
            }
        }
        Text("Use an app’s ••• menu to exclude it or skip a version.")
            .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 8)
    }
}

private struct AppManagementCard: View {
    let result: ReplacementResult?
    @Environment(\.dismiss) private var dismiss

    private var title: String {
        guard let result else { return "Not checked yet" }
        if !result.isCurrentBuild { return result.allowed ? "Allowed before update" : "Denied before update" }
        return result.allowed ? "Last replacement allowed" : "Last replacement denied"
    }

    private var icon: String {
        guard let result else { return "questionmark.circle.fill" }
        if !result.isCurrentBuild { return "clock.arrow.circlepath" }
        return result.allowed ? "checkmark.circle.fill" : "xmark.circle.fill"
    }

    private var color: Color {
        guard let result else { return .secondary }
        if !result.isCurrentBuild { return .secondary }
        return result.allowed ? .green : .red
    }

    private var detail: String {
        guard AppLocation.canConfigure else { return "Open Hoot-Up from Applications to set this up." }
        if result == nil { return "Turn this on for installs and restores. After your first attempt, the result appears here." }
        if result?.isCurrentBuild == false { return "This result is from an earlier version. macOS may ask again. Check the switch in System Settings." }
        if result?.allowed == false { return "Check Hoot-Up’s switch in System Settings, then try the update or restore again." }
        return "Access can vary by app. View the current switch in System Settings."
    }

    var body: some View {
        SettingsGroup {
            HStack(spacing: 12) {
                SettingsIcon(symbol: "lock.shield.fill", tint: .teal)
                VStack(alignment: .leading, spacing: 5) {
                    Text("App Management").font(.headline)
                    HStack(spacing: 5) {
                        Image(systemName: icon).foregroundStyle(color).accessibilityHidden(true)
                        Text(title).fontWeight(.medium)
                        if let result {
                            Text(result.date.formatted(date: .abbreviated, time: .shortened))
                                .foregroundStyle(.secondary)
                        }
                    }.font(.callout).accessibilityElement(children: .combine)
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button("Manage…") {
                    dismiss()
                    AccessGuide.show()
                }
                .disabled(!AppLocation.canConfigure).fixedSize()
                .accessibilityLabel("Open App Management").help("Open App Management in System Settings")
            }.padding(.horizontal, 15).padding(.vertical, 13)
        }
    }
}

struct PrivacySettings: View {
    let model: Library

    var body: some View {
        AppManagementCard(result: model.lastReplacement)
        SettingsGroup {
            SettingsRow("On this Mac", "History, previous versions and your preferences stay here. Manage saved copies in Storage.",
                        icon: "internaldrive.fill", tint: .hootIndigo) { EmptyView() }
            SettingsRule()
            SettingsRow("Update checks", "Hoot-Up checks publishers and Homebrew. It sends App Store IDs to Apple and checks Google for Chrome and Xcode Releases for Xcode when installed.",
                        icon: "globe", tint: .blue) { EmptyView() }
            SettingsRule()
            SettingsRow("Hoot-Up releases", "Official builds fetch a signed update list from GitHub. You choose when to install.",
                        icon: "checkmark.seal.fill", tint: .purple) { EmptyView() }
        }
    }
}
