import Foundation
import HootUpKit

func verifyDownloads(_ results: [Finding]) async {
    guard CommandLine.arguments.dropFirst().first == "--verify" else { return }
    for name in CommandLine.arguments.dropFirst(2) {
        guard let item = results.first(where: { $0.app.name == name }) else { continue }
        do {
            try await Installer.verify(item) { step in print(name, step) }
            print("Verified", name)
        } catch {
            print(name, "failed:", error.localizedDescription)
        }
    }
}
