import HootUpKit
import SwiftUI

/// This choice lasts for one welcome sheet. Neither presenting the sheet
/// nor changing the switch writes to the user's home directory.
struct WelcomeCLI {
    private(set) var state: CommandLink.State?
    var selected = false

    mutating func refresh(_ link: CommandLink?) {
        state = link?.state
        if state != .absent { selected = false }
    }

    func finish(using current: @autoclosure () -> CommandLink?) -> Notice? {
        guard selected, state == .absent else { return nil }
        guard let link = current() else {
            return Notice(message: "Open Hoot-Up from Applications and install the CLI in Settings → Tools.", warning: true)
        }
        do {
            // The app or link may have changed since the sheet appeared.
            if link.state != .installed { try link.install() }
            guard link.state == .installed else {
                return Notice(message: "Couldn’t confirm CLI installation. Check Settings → Tools.", warning: true)
            }
            return Notice(message: "CLI ready. Try \(CommandLink.checkCommand) in Terminal.", command: CommandLink.checkCommand)
        } catch {
            return Notice(message: "CLI installation failed. \(error.localizedDescription)", warning: true)
        }
    }
}

struct WelcomeCommandRow: View {
    @Binding var cli: WelcomeCLI

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: "terminal.fill", tint: .purple)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if cli.state == .absent {
                Toggle("Install the hoot-up CLI", isOn: $cli.selected)
                    .toggleStyle(.switch).labelsHidden().tint(.hootIndigo)
                    .accessibilityLabel("Install the hoot-up CLI")
                    .accessibilityHint("Adds a command at ~/.local/bin/hoot-up when you continue.")
            } else if cli.state == .installed {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 11)
        .background(Color.hootIndigo.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.hootIndigo.opacity(0.19)).allowsHitTesting(false))
    }

    private var title: String {
        switch cli.state {
        case .absent: "Install the hoot-up CLI"
        case .installed: "The hoot-up CLI is installed"
        default: "Command line"
        }
    }

    private var detail: String {
        switch cli.state {
        case .absent: "Adds ~/.local/bin/hoot-up when you continue. Update your apps from Terminal."
        case .installed: "Run \(CommandLink.checkCommand) in Terminal."
        case .conflict: "Another command uses ~/.local/bin/hoot-up. Hoot-Up will leave it untouched."
        case .unavailable: "Check permissions for ~/.local/bin, then try Settings → Tools."
        case nil: "Open Hoot-Up from Applications to install the optional CLI in Settings."
        }
    }
}
