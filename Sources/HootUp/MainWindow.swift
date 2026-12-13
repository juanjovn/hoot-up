import SwiftUI

/// Keep a normal Mac app while its window is open. Only closing that specific
/// window can switch to menu-only mode. Minimizing, hiding, dismissing a sheet
/// or closing the floating setup guide must leave the Dock alone.
@MainActor final class MainWindow: NSObject {
    private weak var window: NSWindow?
    private var opener: OpenWindowAction?
    private var pendingHide: Task<Void, Never>?
    private var terminating = false

    static func hideWhenClosed(_ prefs: UserDefaults) -> Bool {
        prefs.object(forKey: "showMenu") as? Bool != false && prefs.bool(forKey: "hideDockWhenClosed")
    }

    func track(_ window: NSWindow, opener: OpenWindowAction) {
        self.opener = opener
        guard self.window !== window else { return }
        let center = NotificationCenter.default
        center.removeObserver(self)
        self.window = window
        center.addObserver(self, selector: #selector(closed(_:)), name: NSWindow.willCloseNotification, object: window)
        center.addObserver(self, selector: #selector(becameMain(_:)), name: NSWindow.didBecomeMainNotification, object: window)
        foreground()
    }

    @objc private func becameMain(_ notification: Notification) { foreground() }

    @objc private func closed(_ notification: Notification) {
        guard !terminating else { return }
        pendingHide?.cancel()
        pendingHide = Task { @MainActor [weak self] in
            // Let AppKit finish closing, including a possible immediate reopen.
            await Task.yield()
            guard let self, !Task.isCancelled, !terminating, Self.hideWhenClosed(.standard),
                  window?.isVisible != true, window?.isMiniaturized != true else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func foreground() {
        pendingHide?.cancel()
        pendingHide = nil
        guard !terminating, NSApp.activationPolicy() == .accessory else { return }
        NSApp.setActivationPolicy(.regular)
    }

    @discardableResult
    func show(using fallback: OpenWindowAction? = nil) -> Bool {
        guard !terminating, let open = fallback ?? opener else { return false }
        foreground()
        open(id: "main")
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        NSApp.activate()
        return true
    }

    func willQuit() {
        terminating = true
        pendingHide?.cancel()
    }
}

struct MainWindowTracker: NSViewRepresentable {
    let main: MainWindow
    @Environment(\.openWindow) private var openWindow

    final class Tracker: NSView {
        var attached: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { attached?(window) }
        }
    }

    func makeNSView(context: Context) -> Tracker {
        let view = Tracker()
        view.attached = { [main, openWindow] window in main.track(window, opener: openWindow) }
        return view
    }

    func updateNSView(_ view: Tracker, context: Context) {}
}
