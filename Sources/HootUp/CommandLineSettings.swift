import HootUpKit
import SwiftUI

struct CommandLineSettings: View {
    @Environment(\.scenePhase) private var phase
    @State private var state = CommandLink.current?.state
    @State private var message: String?

    var body: some View {
        Section("Command line") {
            HStack {
                Label("hoot-up", systemImage: "terminal")
                    .font(.system(.body, design: .monospaced, weight: .medium))
                Spacer()
                if state == .installed {
                    Button("Remove Link") { change(install: false) }
                } else {
                    Button("Install CLI") { change(install: true) }.disabled(state != .absent)
                }
            }
            if state == .installed {
                Text("Run hoot-up check in Terminal. If your shell can’t find it, paste the PATH command first. It lasts for this session.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Copy Check Command") { copy("~/.local/bin/hoot-up check") }
                    Button("Copy PATH Command") { copy(#"export PATH="$HOME/.local/bin:$PATH""#) }
                }
            } else {
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let message {
                Text(message).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: phase) { _, new in
            if new == .active { state = CommandLink.current?.state }
        }
    }

    private var detail: String {
        switch state {
        case nil: "Open Hoot-Up from Applications to install the command line tool."
        case .conflict: "Another file already uses ~/.local/bin/hoot-up. Hoot-Up won’t replace it."
        case .unavailable: "Make sure ~/.local and its bin folder belong to you and aren’t links or writable by other users."
        default: "Check and update apps from Terminal. Adds a link at ~/.local/bin/hoot-up without changing your shell settings."
        }
    }

    private func change(install: Bool) {
        guard let link = CommandLink.current else { state = nil; return }
        message = nil
        do {
            if install { try link.install() } else { try link.remove() }
        } catch { message = error.localizedDescription }
        state = link.state
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        message = "Copied “\(text)”"
    }
}
