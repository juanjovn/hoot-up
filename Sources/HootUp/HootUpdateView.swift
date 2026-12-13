import SwiftUI
import HootUpKit

struct HootUpdateView: View {
    @Bindable var model: Library

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().interpolation(.high).frame(width: 48, height: 48)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Hoot-Up").font(.system(size: 15, weight: .semibold, design: .rounded))
                if model.checkingHootUp {
                    Text("Checking for updates…").font(.callout).foregroundStyle(.secondary)
                }
                if let release = model.hootRelease {
                    Text("\(HootRelease.installedLabel) → \(release.label)")
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Link("Release Notes", destination: release.notes)
                        Text("·")
                        Text(ByteCountFormatter.string(fromByteCount: release.size, countStyle: .file))
                    }.font(.callout).foregroundStyle(.secondary)
                }
                if model.hootInterrupted {
                    Text("The previous version is open. Check App Management or download the DMG.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else if let error = model.hootError {
                    Text(error).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !HootRelease.installed {
                    Text("Move Hoot-Up to Applications to update it here.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if model.updatingHootUp != nil || model.checkingHootUp {
                ProgressView().controlSize(.small)
            } else if model.hootError != nil || model.hootInterrupted || !HootRelease.installed {
                VStack(alignment: .trailing, spacing: 6) {
                    Button("Check Again") { model.checkHootUp(manual: true) }.disabled(!model.canCheck)
                    Link("Downloads ↗", destination: HootRelease.releases).font(.callout)
                }
            } else if model.hootRelease != nil {
                Button("Install & Relaunch") {
                    if model.pending.isEmpty { model.installHootUp() }
                    else { model.confirmHootUp = true }
                }
                .buttonBorderShape(.capsule).prominentGlass()
                .disabled(!model.canCheck)
                .help("Verify the download, then quit and reopen Hoot-Up")
            }
        }
        .padding(12)
        .background(Color.hootIndigo.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hootIndigo.opacity(0.19)))
        .padding(.vertical, 8)
    }
}

struct HootUpdateSettings: View {
    let model: Library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Section {
            HStack(spacing: 9) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 40, height: 40).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Hoot-Up \(HootRelease.installedLabel)").font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if model.checkingHootUp || model.updatingHootUp != nil {
                    ProgressView().controlSize(.small)
                } else if model.hootRelease != nil && model.hootError == nil {
                    Button("View Update") {
                        model.showHootUpUpdate()
                        dismiss()
                    }
                } else if HootRelease.enabled {
                    Button("Check Now") { model.checkHootUp(manual: true) }.disabled(model.busy)
                } else {
                    Link("Releases ↗", destination: HootRelease.releases)
                }
            }
        }
    }

    private var detail: String {
        if !HootRelease.enabled { return "Self-updates are off for local builds." }
        if let step = model.updatingHootUp { return step.label }
        if model.checkingHootUp { return "Checking for updates…" }
        if let error = model.hootError { return error }
        if let release = model.hootRelease { return "\(release.label) is available." }
        return model.checkedHootUp ? "You’re up to date." : "Checks with your other apps."
    }
}

struct HootUpdateCommand: View {
    let model: Library
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if HootRelease.enabled {
            Button(model.hootRelease == nil ? "Check for Hoot-Up Updates…" : "View Hoot-Up Update…") {
                openWindow(id: "main")
                NSApplication.shared.activate(ignoringOtherApps: true)
                model.showHootUpUpdate()
                if model.hootRelease == nil { model.checkHootUp(manual: true) }
            }.disabled(!model.canCheck || model.checkingHootUp)
        }
    }
}
