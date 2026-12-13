import SwiftUI
import HootUpKit

extension Array where Element == SavedVersion {
    var storageSize: String {
        ByteCountFormatter.string(fromByteCount: reduce(0) { $0 + $1.size }, countStyle: .file)
    }
}

struct PreviousRow: View {
    var model: Library
    let saved: SavedVersion
    let inSettings: Bool
    let delete: () -> Void

    private var reason: String? {
        guard model.recovery[saved.path] == nil else { return "Check recovery first" }
        guard let item = model.items.first(where: { saved.matches($0.app) }) else {
            if model.scanning { return "Checking installed app…" }
            if model.items.contains(where: { $0.id == saved.path }) {
                return "Restore needs the original \(saved.installedLabel) installation."
            }
            return "App no longer found here. Restore unavailable."
        }
        if model.isOpen(item) { return "Quit the app to restore" }
        if saved.expires <= Date() { return "Expired" }
        return nil
    }

    var body: some View {
        HStack(spacing: 11) {
            if model.items.contains(where: { $0.id == saved.path }) {
                Icon(path: saved.path)
            } else {
                Image(systemName: "archivebox.fill").font(.title).foregroundStyle(.secondary)
                    .frame(width: 46, height: 46).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(saved.name).font(.headline)
                Text("\(saved.label) · \([saved].storageSize) · Expires \(saved.expires.formatted(date: .abbreviated, time: .shortened))")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if model.versions.contains(where: { $0.id != saved.id && $0.name == saved.name }) ||
                    model.items.contains(where: { $0.id != saved.path && $0.app.name == saved.name }) {
                    Text((saved.path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary)
                }
                if let reason { Text(reason).foregroundStyle(.secondary).font(.callout) }
            }
            Spacer(minLength: 0)
            if model.queue.contains(saved.path) {
                ProgressView().controlSize(.small)
            } else if !inSettings {
                Button("Restore…") { model.restoreChoice = saved }
                    .disabled(reason != nil || !model.canCheck)
                    .accessibilityLabel("Restore \(saved.name) \(saved.label)")
                    .help(reason ?? "Review the previous version before restoring")
            }
            Button(action: delete) {
                Image(systemName: "trash").frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(!model.canCleanVersions)
            .help("Delete this saved copy…")
            .accessibilityLabel("Delete saved copy of \(saved.name) \(saved.label)")
        }.padding(.vertical, 9)
    }
}

struct RecoveryRow: View {
    var model: Library
    let path: String
    @State private var confirm = false
    private var name: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(name, systemImage: "exclamationmark.triangle.fill").font(.headline).foregroundStyle(.orange)
            Text("Hoot-Up couldn’t verify the exchange. Check the installed app and its recovery copy. Updates for this app are paused.")
                .fixedSize(horizontal: false, vertical: true)
            Text((path as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary).textSelection(.enabled)
            HStack {
                if let id = model.recovery[path], let folder = Installer.recoveryFolder(id) {
                    Button("Show Recovery Copy") { NSWorkspace.shared.open(folder) }
                } else {
                    Text("Recovery folder unavailable").foregroundStyle(.secondary)
                }
                Button("Mark Reviewed…") { confirm = true }.disabled(!model.canCheck)
            }
        }
        .padding(.vertical, 10)
        .alert("Resume checks for \(name)?", isPresented: $confirm) {
            Button("Mark Reviewed") { model.acknowledgeRecovery(path) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Continue only after verifying the installed copy. Hoot-Up will leave the recovery folder untouched.")
        }
    }
}
