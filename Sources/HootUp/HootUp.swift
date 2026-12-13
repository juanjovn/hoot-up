import SwiftUI
import HootUpKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var library: Library?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let worker = library?.prepareToQuit() else { return .terminateNow }
        Task { @MainActor in
            await worker.value
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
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
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { library.settings = true }
                    .keyboardShortcut(",").disabled(library.starting || library.welcome || !library.review.isEmpty)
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
            if !library.updates.isEmpty { Text("\(library.updates.count)") }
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
        Button("Update \(model.ready.count) Ready…") {
            show()
            model.request(model.ready, alwaysReview: true)
        }.disabled(!model.canCheck || model.ready.isEmpty)
        Divider()
        Button("Settings…") { show(); model.settings = true }.disabled(model.starting || model.welcome || !model.review.isEmpty)
        Button("Quit Hoot-Up") { NSApp.terminate(nil) }.disabled(model.active != nil)
    }
}
