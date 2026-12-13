import AppKit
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
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().interpolation(.high).frame(width: 92, height: 92)
                .accessibilityHidden(true)
            if AppLocation.isTransient {
                Text("Move Hoot-Up to Applications")
                    .font(.system(size: 22, weight: .bold, design: .rounded)).padding(.top, 6)
                Text("Quit this copy, drag Hoot-Up from the disk image or Downloads into Applications, then open it from there.")
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondary).padding(.vertical, 18)
                HStack {
                    Button("Show Applications") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
                    }
                    Button("Quit Hoot-Up") { NSApp.terminate(nil) }.prominentGlass()
                }.controlSize(.large).buttonBorderShape(.capsule)
            } else {
                Text("Welcome to Hoot-Up")
                    .font(.system(size: 25, weight: .bold, design: .rounded)).padding(.top, 6)
                Text("Check for updates without special permissions.")
                    .foregroundStyle(.secondary).padding(.top, 5)

                VStack(alignment: .leading, spacing: 16) {
                    intro("magnifyingglass", "How checks work",
                          "Checks contact publishers, send App Store app IDs to Apple and look up supported apps with Homebrew. Checks repeat every six hours while running.")
                    intro("lock.shield.fill", "Installing updates is optional",
                          "App Management allows updates and deletions. Hoot-Up uses it for verified replacements. You can set it up later in Settings.")
                    intro("hand.raised.fill", "You choose what changes",
                          "Auto-update is off by default. Checking for updates won’t install anything.")
                }
                .padding(.vertical, 22)
                HStack(spacing: 12) {
                    if AppLocation.canConfigure {
                        Button("Set Up & Check…") {
                            onContinue()
                            dismiss()
                            AccessGuide.show()
                        }.help("Start checking and open App Management")
                    }
                    Button("Check for Updates") { onContinue(); dismiss() }
                        .prominentGlass().keyboardShortcut(.defaultAction)
                }.controlSize(.large).buttonBorderShape(.capsule)
                Button("Quit Hoot-Up") { NSApp.terminate(nil) }.buttonStyle(.link).padding(.top, 12)
            }
        }
        .padding(24).frame(width: 442)
        .background(LinearGradient(colors: [.indigo.opacity(0.20), .clear], startPoint: .top, endPoint: .center))
        .interactiveDismissDisabled()
    }

    private func intro(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: symbol).font(.system(size: 19)).foregroundStyle(.indigo)
                .frame(width: 26, height: 24).accessibilityHidden(true)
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

            Text("If Hoot-Up is already listed, turn on its switch. Confirm in macOS if asked.")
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
