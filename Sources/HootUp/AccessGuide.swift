import AppKit
import HootUpKit
import SwiftUI

@MainActor
enum AppLocation {
    static let isTransient: Bool = {
        let url = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let volume = try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey])
        return volume?.volumeIsReadOnly == true || url.pathComponents.contains("AppTranslocation")
    }()

    static var canConfigure: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app" && !isTransient
    }
}

struct Welcome: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var cli = WelcomeCLI()
    @State private var inverted = false
    var commandLink: () -> CommandLink? = { .current }
    enum Choice { case setUpInstalls, checkOnly }
    let onContinue: (Choice, Notice?) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if AppLocation.isTransient {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().interpolation(.high).frame(width: 80, height: 80)
                    .accessibilityHidden(true).padding(.top, 18)
                Text("Move Hoot-Up to Applications")
                    .font(.system(size: 22, weight: .bold, design: .rounded)).padding(.top, 6)
                Text("Quit this copy, drag Hoot-Up from the disk image or Downloads into Applications, then open it from there.")
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondary).padding(18)
                HStack {
                    Button("Show Applications") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
                    }
                    Button("Quit Hoot-Up") { dismiss() }.prominentGlass()
                }.controlSize(.large).buttonBorderShape(.capsule)
            } else {
                ZStack(alignment: .leading) {
                    Sky(checking: false, inverted: $inverted, layout: .welcome)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Welcome to Hoot-Up")
                            .font(.system(size: 25, weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader)
                        Text("Choose what to install. Auto-update starts off.")
                            .foregroundStyle(.primary.opacity(0.78))
                    }.padding(.leading, 24)
                }.frame(height: 114)

                VStack(alignment: .leading, spacing: 16) {
                    intro("lock.shield.fill", .teal, "Install updates with Hoot-Up",
                          "Turn on App Management in System Settings to let Hoot-Up update or delete apps. Without it, macOS may block installs and restores.")
                    intro("magnifyingglass", .hootIndigo, AppLocation.canConfigure ? "Both options check for updates" : "How checks work",
                          "Hoot-Up checks now and every six hours while open. It contacts publishers, Homebrew, Google for Chrome, Xcode Releases and GitHub. App Store IDs go to Apple.")
                    WelcomeCommandRow(cli: $cli)
                        .onChange(of: phase, initial: true) { _, new in
                            if new == .active || cli.state == nil { cli.refresh(commandLink()) }
                        }
                }
                .padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 20)
                HStack(spacing: 12) {
                    if AppLocation.canConfigure {
                        Button("Check Only") { start(.checkOnly) }
                            .help("Check now without opening System Settings. Set up installs later in Settings → Privacy.")
                        Button("Set Up App Management…") { start(.setUpInstalls) }
                            .prominentGlass().keyboardShortcut(.defaultAction)
                            .help("Start checking and open the App Management guide in System Settings")
                    } else {
                        Button("Check for Updates") { start(.checkOnly) }
                            .prominentGlass().keyboardShortcut(.defaultAction)
                    }
                }.controlSize(.large).buttonBorderShape(.capsule)
                Button("Quit Hoot-Up") { dismiss() }.buttonStyle(.link).padding(.top, 12)
            }
        }
        .padding(.bottom, 20).frame(width: 472)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func start(_ choice: Choice) {
        onContinue(choice, cli.finish(using: commandLink()))
        dismiss()
    }

    private func intro(_ symbol: String, _ tint: Color, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            SettingsIcon(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            }
        }
    }
}

/// Keep the real application within reach while System Settings is active.
/// A successful drag is not evidence that the user granted access.
@MainActor
enum AccessGuide {
    private static let panel: NSPanel = {
        let window = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.title = "Hoot-Up · App Management"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isFloatingPanel = true
        window.level = .floating
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.worksWhenModal = true
        let host = NSHostingView(rootView: AccessInstructions())
        window.contentView = host
        window.setContentSize(host.fittingSize)
        return window
    }()

    static func show() {
        guard AppLocation.canConfigure else {
            let alert = NSAlert()
            alert.messageText = "Open Hoot-Up from Applications"
            alert.informativeText = "Move Hoot-Up.app to Applications and reopen it there before setting up App Management."
            alert.runModal()
            return
        }
        if let frame = (NSApp.mainWindow?.screen ?? NSScreen.main)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.minX + 16, y: frame.midY - panel.frame.height / 2))
        }
        panel.orderFrontRegardless()
        openSettings()
    }

    static func openSettings() {
        let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")!
        if !NSWorkspace.shared.open(settings) {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!)
        }
    }

    static func finish() {
        panel.close()
        NSApp.activate()
    }
}

private struct AccessInstructions: View {
    @State private var hovering = false
    private let appURL = Bundle.main.bundleURL

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("App Management").font(.system(size: 21, weight: .bold, design: .rounded))
                Text("System Settings → Privacy & Security")
                    .font(.callout).foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                    .resizable().interpolation(.high).frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(appURL.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text("Drag to the list").foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                Image(systemName: "arrow.right").font(.title2.bold()).foregroundStyle(.indigo)
            }
            .padding(10).padding(.trailing, 5)
            .background(.indigo.opacity(hovering ? 0.18 : 0.08), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.indigo.opacity(0.65),
                      style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 5])))
            .overlay(AppDragSource())
            .onHover { hovering = $0 }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Drag \(appURL.lastPathComponent) to App Management")
            .accessibilityHint("You can also use the Add button in System Settings.")

            Text("Turn on the switch next to **Hoot-Up**. If it’s already on, you’re ready. Confirm in macOS if asked.")
            Text("Can’t drop it? Click **+** and choose **\(appURL.lastPathComponent)**. You can also drag the owl into the file picker.")
                .foregroundStyle(.secondary)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([appURL]) }
                .buttonStyle(.link)
            Divider()
            HStack {
                Button("Reopen Settings") { AccessGuide.openSettings() }
                Spacer()
                Button("Done") { AccessGuide.finish() }.prominentGlass()
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(22).padding(.top, 14).frame(width: 304)
        .background(LinearGradient(colors: [.indigo.opacity(0.14), .clear], startPoint: .top, endPoint: .center))
    }
}

/// Supply a Finder-compatible file URL even on the first click in an inactive panel.
private struct AppDragSource: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView, NSDraggingSource {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) {
            let url = Bundle.main.bundleURL
            guard AppLocation.canConfigure else { return }
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let p = convert(event.locationInWindow, from: nil)
            item.setDraggingFrame(NSRect(x: p.x - 32, y: p.y - 32, width: 64, height: 64),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? .copy : []
        }
    }
}
