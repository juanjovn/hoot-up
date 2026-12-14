import Foundation
import HootUpKit

/// Evidence from a real GUI exchange, never a query of macOS privacy settings.
/// Terminal can have different permissions. Do not derive this from its journal.
struct ReplacementResult: Codable, Equatable {
    let allowed: Bool
    let date: Date
    private let build: String
    private let location: String
    private static let key = "lastGUIReplacement"

    var isCurrentBuild: Bool { build == HootRelease.installedLabel }

    init(allowed: Bool, date: Date = Date()) {
        self.allowed = allowed
        self.date = date
        build = HootRelease.installedLabel
        location = Bundle.main.bundlePath
    }

    static func load(_ prefs: UserDefaults) -> ReplacementResult? {
        guard let data = prefs.data(forKey: key),
              let result = try? JSONDecoder().decode(Self.self, from: data),
              result.location == Bundle.main.bundlePath,
              result.date <= Date() else { return nil }
        return result
    }

    func save(in prefs: UserDefaults) {
        prefs.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    static func clear(in prefs: UserDefaults) { prefs.removeObject(forKey: key) }
}
