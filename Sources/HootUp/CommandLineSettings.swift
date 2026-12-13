import HootUpKit
import SwiftUI

struct CommandLineSettings: View {
    @Environment(\.scenePhase) private var phase
    @State private var state: CommandLink.State?
    @State private var message: String?
    @State private var copied: String?
    var commandLink: () -> CommandLink? = { .current }

    var body: some View {
        SettingsGroup {
            SettingsRow("Command line", detail, icon: "terminal.fill", tint: .hootIndigo) {
                if state == .installed {
                    Button("Remove Link") { change(install: false) }.help("Remove only Hoot-Up’s command link")
                } else {
                    Button("Install CLI") { change(install: true) }
                        .buttonBorderShape(.capsule).prominentGlass().disabled(state != .absent)
                }
            }
            if state == .installed {
                HStack(spacing: 9) {
                    Text("$").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(CommandLink.checkCommand).textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button { copy(CommandLink.checkCommand) } label: {
                        Image(systemName: copied == CommandLink.checkCommand ? "checkmark" : "doc.on.doc")
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(copied == CommandLink.checkCommand ? "Command copied" : "Copy check command")
                        .help("Copy check command")
                }
                .font(.system(.body, design: .monospaced, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color(red: 0.14, green: 0.12, blue: 0.23).gradient, in: .rect(cornerRadius: 10))
                .padding(.horizontal, 15)
                HStack {
                    Text("Use the shorter hoot-up command in this Terminal session.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 5)
                    Button(copied == Self.pathCommand ? "PATH Copied" : "Copy PATH Command") {
                        copy(Self.pathCommand)
                    }.buttonStyle(.link).help(Self.pathCommand)
                }.font(.callout).padding(.horizontal, 16).padding(.vertical, 10)
            }
            if let message {
                Text(message).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 15).padding(.bottom, 12)
            }
        }
        .onChange(of: phase, initial: true) { _, _ in state = commandLink()?.state }
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = nil }
        }
    }

    private static let pathCommand = #"export PATH="$HOME/.local/bin:$PATH""#

    private var detail: String {
        switch state {
        case nil: "Open Hoot-Up from Applications to install the command line tool."
        case .conflict: "Another file already uses ~/.local/bin/hoot-up. Hoot-Up won’t replace it."
        case .unavailable: "Check that ~/.local and its bin folder belong to you and aren’t links or writable by others."
        case .installed: "Installed. Paste this in Terminal to check your apps."
        case .absent: "Check and update apps from Terminal. Adds a link at ~/.local/bin/hoot-up without editing your shell settings."
        }
    }

    private func change(install: Bool) {
        guard let link = commandLink() else { state = nil; return }
        message = nil
        do {
            if install { try link.install() } else { try link.remove() }
        } catch { message = error.localizedDescription }
        state = link.state
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(text, forType: .string) {
            copied = text
            message = nil
        } else {
            message = "Couldn’t copy the command. Try again."
        }
    }
}
