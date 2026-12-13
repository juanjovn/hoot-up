import SwiftUI
import HootUpKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var library: Library?
    private var waitingToQuit = false
    private var readyToQuit = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if readyToQuit { return .terminateNow }
        if waitingToQuit { return .terminateCancel }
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
}

@main
struct HootUpApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var library = Library()
    @AppStorage("showMenu") var showMenu = true

    var body: some Scene {
        Window("Hoot-Up", id: "main") {
            MainView(model: library)
                .onAppear {
                    delegate.library = library
                    library.start()
                    library.refreshDisk()
                }
        }
        .defaultSize(width: 650, height: 740)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) { HootUpdateCommand(model: library) }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { library.settings = true }
                    .keyboardShortcut(",").disabled(library.starting || library.welcome || !library.review.isEmpty || library.updatingHootUp != nil)
                Button("App Management…") { AccessGuide.show() }.disabled(library.starting || library.welcome)
            }
            CommandGroup(replacing: .newItem) {
                Button("Check for Updates") { library.scan() }
                    .keyboardShortcut("r").disabled(!library.canCheck)
                Button("Review All Ready Apps…") { library.request(library.ready, alwaysReview: true) }
                    .disabled(!library.canCheck || library.ready.isEmpty)
            }
            CommandGroup(after: .toolbar) {
                ForEach(Array(Page.allCases.enumerated()), id: \.offset) { index, page in
                    Button(page.rawValue) { library.page = page }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
            }
        }

        MenuBarExtra(isInserted: $showMenu) {
            QuickMenu(model: library)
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

    private func show() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
    var body: some View {
        Text(model.title)
        Button("Open Hoot-Up") { show() }
        Button("Check for Updates") { model.scan() }.disabled(!model.canCheck)
        HootUpdateCommand(model: model)
        Button("Update \(model.ready.count) Ready…") {
            show()
            model.request(model.ready, alwaysReview: true)
        }.disabled(!model.canCheck || model.ready.isEmpty)
        Divider()
        Button("Settings…") { show(); model.settings = true }.disabled(model.starting || model.welcome || !model.review.isEmpty || model.updatingHootUp != nil)
        Button("Quit Hoot-Up") { NSApp.terminate(nil) }.disabled(model.active != nil || model.updatingHootUp != nil)
    }
}
