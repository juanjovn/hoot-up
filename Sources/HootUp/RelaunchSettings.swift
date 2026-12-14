import CryptoKit
import Foundation
import HootUpKit

/// One source for the window, Settings, menu extra and automatic scheduler.
/// Reading the initial values must not write defaults back during startup.
struct AppChoices: Codable, Equatable {
    var automatic: Bool
    var showMenu: Bool
    var hideDockWhenClosed: Bool

    init(_ prefs: UserDefaults) {
        automatic = prefs.bool(forKey: "allowedChecks") && prefs.bool(forKey: "automatic")
            && UpdatePreferences(prefs).recovery.isEmpty
        showMenu = prefs.object(forKey: "showMenu") as? Bool != false
        hideDockWhenClosed = prefs.bool(forKey: "hideDockWhenClosed")
    }
}

/// A single-use checkpoint, separate from the live keys in the same defaults
/// domain. Only the GUI writes it, just before approving a verified update.
/// It never contains an App Management grant or permission to start checking.
struct RelaunchSettings: Codable {
    static let key = "pendingRelaunchSettings"
    private let id: UUID
    private let build: Int
    private let location: String
    private let saved: Date
    private let choices: AppChoices
    private let automaticPolicy: Data
    let loginEnabled: Bool?

    // Don't resume automated installs with a missing exclusion, skipped
    // release or a different backup policy. Keep paths out of the checkpoint.
    private static func policy(_ prefs: UserDefaults) throws -> Data {
        let updates = UpdatePreferences(prefs)
        let rules: [String: Any] = [
            "excluded": updates.excluded.sorted(),
            "skipped": updates.skipped.mapValues { $0.sorted() },
            "previousVersions": updates.previousVersions.rawValue
        ]
        return Data(SHA256.hash(data: try JSONSerialization.data(withJSONObject: rules, options: .sortedKeys)))
    }

    static func save(in prefs: UserDefaults, id: UUID, build: Int, choices: AppChoices, loginEnabled: Bool?,
                     location: String = Bundle.main.bundlePath, now: Date = Date()) throws {
        let checkpoint = Self(id: id, build: build, location: location, saved: now,
                              choices: choices, automaticPolicy: try policy(prefs), loginEnabled: loginEnabled)
        let data = try JSONEncoder().encode(checkpoint)
        prefs.set(data, forKey: key)
        // The next reader will be another process. Fail before giving the
        // helper approval if our defaults can't be committed.
        guard prefs.synchronize(), prefs.data(forKey: key) == data else {
            prefs.removeObject(forKey: key)
            throw HootUpKit.Issue("Couldn’t save your settings. Hoot-Up hasn’t been replaced.")
        }
    }

    /// Take a checkpoint only after the helper has confirmed the new process.
    /// Explicit values (particularly false) always beat the checkpoint.
    static func consume(in prefs: UserDefaults, id: UUID, build: Int?,
                        location: String = Bundle.main.bundlePath, now: Date = Date())
        -> (loginEnabled: Bool?, automaticPaused: Bool)? {
        guard let data = prefs.data(forKey: key) else { return nil }
        prefs.removeObject(forKey: key)
        guard let build, prefs.bool(forKey: "allowedChecks"),
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.id == id, value.build == build, value.location == location,
              (0...300).contains(now.timeIntervalSince(value.saved)) else { return nil }
        if prefs.object(forKey: "showMenu") == nil { prefs.set(value.choices.showMenu, forKey: "showMenu") }
        if prefs.object(forKey: "hideDockWhenClosed") == nil {
            prefs.set(value.choices.hideDockWhenClosed, forKey: "hideDockWhenClosed")
        }
        let current = prefs.object(forKey: "automatic") as? Bool
        if value.choices.automatic, current != false {
            let safe = UpdatePreferences(prefs).recovery.isEmpty && (try? policy(prefs)) == value.automaticPolicy
            if !safe || current == nil { prefs.set(safe, forKey: "automatic") }
            return (value.loginEnabled, !safe)
        }
        return (value.loginEnabled, false)
    }
}
