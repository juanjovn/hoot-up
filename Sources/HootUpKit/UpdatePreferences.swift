import Foundation

/// The bundled CLI and the GUI share one local history. Writes during
/// installation are made while the same UpdateLock is held.
public struct UpdateEvent: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let time: Date
    public let path: String
    public let name: String
    public let note: String
    public let success: Bool

    public static func recent(_ prefs: UserDefaults) -> [Self] {
        guard let data = prefs.data(forKey: "events") else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }

    @discardableResult
    public static func record(_ item: Finding, _ note: String, success: Bool, in prefs: UserDefaults) -> [Self] {
        let event = Self(id: UUID(), time: Date(), path: item.id, name: item.app.name, note: note, success: success)
        let history = [event] + recent(prefs).prefix(99)
        prefs.set(try? JSONEncoder().encode(history), forKey: "events")
        return Array(history)
    }

    public static func detail(_ item: Finding, after next: Finding, installation: Installation) -> String {
        let same = item.app.version == next.app.version
        let before = same ? "Build " + item.app.build : item.app.version
        let after = same ? "Build " + next.app.build : next.app.version
        return ["\(before) → \(after)", installation.note].compactMap { $0 }.joined(separator: " · ")
    }
}

public enum PreviousVersionPolicy: String, Sendable, Encodable {
    case archive, trash, discard

    public init(_ prefs: UserDefaults) {
        // Older versions had only a switch. Off meant Trash, never deletion.
        if let raw = prefs.string(forKey: "previousVersionPolicy"), let saved = Self(rawValue: raw) {
            self = saved
        } else {
            self = prefs.object(forKey: "keepPrevious") as? Bool == false ? .trash : .archive
        }
    }

    public func save(in prefs: UserDefaults) {
        prefs.set(rawValue, forKey: "previousVersionPolicy")
    }

    public var explanation: String {
        switch self {
        case .archive: "Hoot-Up keeps one previous version per app for 7 days in History, with Trash as a fallback."
        case .trash: "Hoot-Up moves the previous version of each app to Trash."
        case .discard: "After verifying each update, Hoot-Up permanently deletes the previous app without using Trash."
        }
    }
}

public struct UpdatePreferences: Sendable {
    public let previousVersions: PreviousVersionPolicy
    public let includePreviews: Bool
    public let excluded: Set<String>
    public let skipped: [String: Set<String>]
    public let recovery: [String: String]

    public init(_ prefs: UserDefaults) {
        previousVersions = PreviousVersionPolicy(prefs)
        includePreviews = prefs.bool(forKey: "includeXcodePreviews")
        excluded = Set(prefs.stringArray(forKey: "excluded") ?? [])
        recovery = prefs.dictionary(forKey: "recovery") as? [String: String] ?? [:]
        skipped = (prefs.dictionary(forKey: "skipped") ?? [:]).compactMapValues { value in
            if let legacy = value as? String { return [legacy] }
            if let releases = value as? [String], !releases.isEmpty { return Set(releases) }
            return nil
        }
    }

    public func isSkipped(_ item: Finding) -> Bool {
        guard let release = item.release else { return false }
        return skipped[item.id]?.contains(release.key) == true
    }

    public static func hold(_ item: Finding, _ error: RecoveryRequired, in prefs: UserDefaults) {
        var held = Self(prefs).recovery
        held[item.id] = error.folder
        prefs.set(held, forKey: "recovery")
        prefs.set(false, forKey: "automatic")
    }
}
