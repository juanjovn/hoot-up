import HootUpKit
import SwiftUI

struct SavedCopies: View {
    @Bindable var model: Library
    let copies: [SavedVersion]
    var inSettings = false
    @Environment(\.dismiss) private var dismiss
    @State private var selection: [SavedVersion]?
    @State private var confirmDiscard = false

    private var retentionDetail: String {
        switch model.retention {
        case .archive:
            inSettings ? "One compressed copy per app. Restore from History." : "Save one compressed copy per app. App data isn’t included."
        case .trash: "The old app takes up space until you empty Trash."
        case .discard: "Delete the old app after verification. You won’t be able to restore it."
        }
    }

    private var filtering: Bool { !inSettings && !model.query.isEmpty }
    private var count: String {
        let noun = copies.count == 1 ? "copy" : "copies"
        return filtering ? "\(copies.count) matching \(noun)" : "\(copies.count) saved \(noun)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !filtering {
                SettingsGroup {
                    SettingsRow("After each update", retentionDetail,
                                icon: "clock.arrow.circlepath", tint: .hootIndigo) {
                        Picker("Previous versions after each update", selection: Binding(
                            get: { model.retention }, set: { policy in
                                if policy == .discard { confirmDiscard = true }
                                else { model.setRetention(policy) }
                            }
                        )) {
                            Text("Keep for 7 days").tag(PreviousVersionPolicy.archive)
                            Text("Move to Trash").tag(PreviousVersionPolicy.trash)
                            Text("Don’t keep a copy").tag(PreviousVersionPolicy.discard)
                        }
                        .labelsHidden().pickerStyle(.menu).frame(width: 159)
                        .disabled(model.updatingApps || model.cleaningVersions)
                    }
                }
                .padding(.top, inSettings ? 0 : 14)
                .alert("Stop keeping previous versions?", isPresented: $confirmDiscard) {
                    Button("Don’t Keep a Copy", role: .destructive) {
                        model.setRetention(.discard)
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("After each verified update, Hoot-Up will permanently delete the old app without using Trash. This includes automatic and Terminal updates. Existing saved copies keep their expiry date. Emergency recovery copies are protected.")
                }
            }
            if let notice = model.cleanupNotice {
                HStack(spacing: 7) {
                    Image(systemName: notice.warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(notice.warning ? Color.orange : Color.green)
                    Text(notice.message).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { model.cleanupNotice = nil } label: {
                        Image(systemName: "xmark").frame(width: 20, height: 20)
                    }.buttonStyle(.plain).accessibilityLabel("Dismiss cleanup result")
                }
                .padding(.horizontal, 6).padding(.top, 10)
            }
            if !copies.isEmpty || model.cleaningVersions {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Previous versions").font(.system(size: 15, weight: .bold, design: .rounded))
                            .accessibilityAddTraits(.isHeader)
                        Text("\(count) · \(copies.storageSize)").monospacedDigit().font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if model.cleaningVersions {
                        ProgressView().controlSize(.small)
                        Text("Removing copies…").foregroundStyle(.secondary)
                    } else {
                        if inSettings {
                            Button("View in History") {
                                model.page = .history
                                model.query = ""
                                model.updateNavigation += 1
                                dismiss()
                            }.buttonStyle(.link)
                        }
                        Button(filtering ? "Delete Matches…" : "Delete All…") { selection = copies }
                            .disabled(!model.canCleanVersions)
                            .accessibilityLabel(filtering ? "Delete matching previous versions" : "Delete all previous versions")
                            .help("Delete only the saved copies shown here")
                    }
                }
                .padding(.top, 17).padding(.bottom, 6).padding(.horizontal, inSettings ? 6 : 0)
                if inSettings {
                    SettingsGroup { rows.padding(.horizontal, 12) }
                } else {
                    rows
                }
            } else if inSettings {
                ContentUnavailableView("No saved copies", systemImage: "archivebox",
                                       description: Text(model.retention == .archive
                                        ? "Previous versions will appear here after you update apps."
                                        : "New updates won’t save copies in Hoot-Up."))
                    .frame(maxWidth: .infinity, minHeight: 193)
            }
        }
        .alert(title, isPresented: Binding(
            get: { selection != nil }, set: { if !$0 { selection = nil } }
        ), presenting: selection) { selected in
            Button(selected.count == 1 ? "Delete Copy" : "Delete \(selected.count) Copies", role: .destructive) {
                model.deleteVersions(selected)
            }
            Button("Cancel", role: .cancel) {}
        } message: { selected in
            let path = selected.count == 1 ? "\n\n" + (selected[0].path as NSString).abbreviatingWithTildeInPath : ""
            Text("Permanently delete \(selected.storageSize) of saved versions? You won’t be able to restore these copies. Installed apps, history and emergency recovery copies stay untouched.\(path)")
        }
    }

    private var title: String {
        guard let selection, let first = selection.first else { return "Delete saved copies?" }
        if selection.count == 1 { return "Delete the saved copy of \(first.name) \(first.label)?" }
        return "Delete \(selection.count) \(filtering ? "matching" : "saved") copies?"
    }

    private var rows: some View {
        ForEach(copies) { saved in
            PreviousRow(model: model, saved: saved, inSettings: inSettings) { selection = [saved] }
            if saved.id != copies.last?.id { Divider().padding(.leading, 57).opacity(0.65) }
        }
    }
}
