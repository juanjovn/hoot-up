import AppKit
import HootUpKit
import Security
import SwiftUI

enum XcodesApp {
    private static let identifier = "com.xcodesorg.xcodesapp"

    // A matching filename or bundle identifier alone is not enough to launch
    // a third-party tool. Only offer the official Xcodes distribution.
    static func locate() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        let locations = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier)
            + [URL(fileURLWithPath: "/Applications/Xcodes.app"), home.appendingPathComponent("Xcodes.app")]
        return locations.first(where: verified)
    }

    static func verified(_ url: URL) -> Bool {
        guard url.isFileURL, url.pathExtension == "app",
              (try? url.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsReadOnlyKey])).map({
                  $0.volumeIsLocal == true && $0.volumeIsReadOnly == false
              }) == true else { return false }
        let rule = """
        anchor apple generic and identifier "\(identifier)" and \
        certificate leaf[field.1.2.840.113635.100.6.1.13] exists and \
        certificate leaf[subject.OU] = ZU6GR6B2FY
        """
        var requirement: SecRequirement?
        var code: SecStaticCode?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}

struct XcodeActions: View {
    let primary: XcodeCatalog.Option
    let stable: XcodeCatalog.Option?
    @Environment(\.dismiss) private var dismiss
    @State private var useStable = false
    @State private var xcodes: URL?
    @State private var copied: String?
    @State private var error: String?
    @State private var opening = false
    private var choice: XcodeCatalog.Option { useStable ? stable ?? primary : primary }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Image(systemName: "hammer.fill").font(.title2).foregroundStyle(.indigo)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Xcode \(choice.label)").font(.system(size: 17, weight: .bold, design: .rounded))
                    Text("Build \(choice.build)").font(.callout).monospacedDigit()
                        .foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("Close").keyboardShortcut(.cancelAction)
            }
            if let stable {
                Picker("Release", selection: $useStable) {
                    Text(primary.label).tag(false)
                    Text("\(stable.label) Stable").tag(true)
                }.labelsHidden().pickerStyle(.segmented).disabled(opening)
            }
            if let xcodes {
                VStack(alignment: .leading, spacing: 6) {
                    Button { openXcodes(xcodes) } label: {
                        Label("Copy Version & Open Xcodes", systemImage: "arrow.up.forward.app")
                            .frame(maxWidth: .infinity)
                    }.prominentGlass().controlSize(.large).disabled(opening)
                    Text("Paste \(choice.number) in Xcodes search and choose build \(choice.build).")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                if let url = choice.archive {
                    Link(destination: url) {
                        Label("Download .xip from Apple", systemImage: "arrow.down.circle")
                    }.help("Open the Xcode \(choice.label) download in your browser")
                }
                Link(destination: choice.developerPage) {
                    Label("Find Xcode \(choice.number) on Apple Developer", systemImage: "safari")
                }
                Text("Apple may ask you to sign in.").font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Text("Xcodes CLI").font(.headline)
                Spacer()
                Button {
                    if copy(choice.installCommand) { copied = choice.installCommand }
                } label: {
                    if copied == choice.installCommand {
                        Label("Copied", systemImage: "checkmark")
                    } else {
                        Label("Copy command", systemImage: "doc.on.doc")
                    }
                }.help("Copy only. Run it in Terminal if you have the xcodes command installed.")
            }
            Text(choice.installCommand).font(.system(.caption, design: .monospaced))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
            if let error {
                Text(error).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18).frame(width: 336)
        .onChange(of: useStable) { _, _ in copied = nil; error = nil }
        .task {
            let found = await Task.detached { XcodesApp.locate() }.value
            if !Task.isCancelled { xcodes = found }
        }
    }

    private func copy(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            error = "Couldn’t copy to the clipboard."
            return false
        }
        error = nil
        return true
    }

    private func openXcodes(_ url: URL) {
        opening = true
        Task {
            defer { opening = false }
            guard await Task.detached(operation: { XcodesApp.verified(url) }).value else {
                xcodes = nil
                error = "Xcodes is unavailable. Use Apple Developer instead."
                return
            }
            guard copy(choice.number) else { return }
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
                dismiss()
            } catch {
                self.error = "Couldn’t open Xcodes. Use Apple Developer instead."
            }
        }
    }
}
