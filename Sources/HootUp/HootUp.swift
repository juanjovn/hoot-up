import SwiftUI
import HootUpKit

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var library: Library?
    let primary = MainWindow()
    private var waitingToQuit = false
    private var readyToQuit = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if readyToQuit { return .terminateNow }
        if waitingToQuit { return .terminateCancel }
        primary.willQuit()
        guard let worker = library?.prepareToQuit() else { return .terminateNow }
        // A nested termination run loop can block the MainActor task we need
        // to finish. Return to the normal event loop and resume Quit once.
        waitingToQuit = true
        Task { @MainActor in
            await worker.value
            self.readyToQuit = true
            sender.terminate(nil)
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        HootRelease.recordNormalQuit()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        UserDefaults.standard.object(forKey: "showMenu") as? Bool == false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        !primary.show()
    }
}

@main
struct HootUpApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var library = Library()
    @AppStorage("showMenu") private var showMenu = true

    var body: some Scene {
        Window("Hoot-Up", id: "main") {
            MainView(model: library)
                .background(MainWindowTracker(main: delegate.primary))
                .onAppear {
                    delegate.primary.foreground()
                    delegate.library = library
                    library.start()
                    library.refreshDisk()
                }
        }
        .defaultSize(width: 650, height: 740)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) { HootUpdateCommand(model: library, main: delegate.primary) }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    if delegate.primary.show() { library.settings = true }
                }
                    .keyboardShortcut(",").disabled(library.starting || library.welcome || !library.review.isEmpty || library.updatingHootUp != nil)
                Button("App Management…") { AccessGuide.show() }.disabled(library.starting || library.welcome)
            }
            CommandGroup(replacing: .newItem) {
                Button("Check for Updates") { library.scan() }
                    .keyboardShortcut("r").disabled(!library.canCheck)
                Button("Review App Updates…") {
                    if delegate.primary.show() { library.request(library.ready, alwaysReview: true, optionalOpen: library.inUse) }
                }
                    .disabled(!library.canCheck || (library.ready.isEmpty && library.inUse.isEmpty))
            }
            CommandGroup(after: .toolbar) {
                ForEach(Array(Page.allCases.enumerated()), id: \.offset) { index, page in
                    Button(page.rawValue) {
                        if delegate.primary.show() { library.page = page }
                    }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
            }
        }

        MenuBarExtra(isInserted: Binding(get: { showMenu }, set: { inserted in
            // The user can also remove the menu extra outside our Settings.
            if !inserted { delegate.primary.foreground() }
            showMenu = inserted
        })) {
            QuickMenu(model: library, main: delegate.primary)
        } label: {
            if library.busy { Image(systemName: "arrow.triangle.2.circlepath") }
            else { Image(nsImage: MenuIcon.owl).accessibilityLabel("Hoot-Up") }
            if library.updateCount > 0 { Text("\(library.updateCount)") }
        }
    }
}

struct QuickMenu: View {
    @Environment(\.openWindow) private var openWindow
    var model: Library
    let main: MainWindow

    var body: some View {
        Text(model.title)
        if model.updatingApps {
            Text(model.subtitle)
            Button(model.restoring ? "Cancel Restore" : "Stop Updates") { model.stop() }
                .disabled(model.finishingSwap)
        }
        Button("Open Hoot-Up") { main.show(using: openWindow) }
        Button("Check for Updates") { model.scan() }.disabled(!model.canCheck)
        HootUpdateCommand(model: model, main: main)
        Button("Review App Updates…") {
            guard main.show(using: openWindow) else { return }
            model.request(model.ready, alwaysReview: true, optionalOpen: model.inUse)
        }.disabled(!model.canCheck || (model.ready.isEmpty && model.inUse.isEmpty))
        Divider()
        Button("Settings…") {
            if main.show(using: openWindow) { model.settings = true }
        }.disabled(model.starting || model.welcome || !model.review.isEmpty || model.updatingHootUp != nil)
        Button("Quit Hoot-Up") { NSApp.terminate(nil) }.disabled(model.updatingApps || model.updatingHootUp != nil)
    }
}
