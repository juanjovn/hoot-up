import Observation
import ServiceManagement

/// The macOS registration is the source of truth. Only a confirmed update
/// can restore a registration that was active immediately before the swap.
@MainActor @Observable final class LoginItem {
    typealias Status = SMAppService.Status
    private let read: () -> Status
    private let write: (Bool) throws -> Void
    private(set) var status: Status?
    private(set) var problem: String?

    init(read: @escaping () -> Status = { SMAppService.mainApp.status },
         write: @escaping (Bool) throws -> Void = { on in
             if on { try SMAppService.mainApp.register() }
             else { try SMAppService.mainApp.unregister() }
         }) {
        self.read = read
        self.write = write
    }

    func refresh() {
        let current = read()
        if current != status { problem = nil }
        status = current
    }

    func enabledBeforeUpdate() -> Bool? {
        refresh()
        switch status {
        case .enabled: return true
        case .notRegistered: return false
        default: return nil
        }
    }

    func change(_ on: Bool) {
        refresh()
        guard (on && status == .notRegistered) || (!on && status == .enabled) else { return }
        do {
            try write(on)
            problem = nil
        } catch {
            problem = "Couldn’t change Open at login. Try again or check Login Items in System Settings."
        }
        status = read()
        if status == .requiresApproval || (on && status == .enabled) || (!on && status == .notRegistered) {
            problem = nil
        }
    }

    /// Never attempt registration for a missing legacy preference, an
    /// unknown service or a login item disabled in System Settings.
    func afterUpdate(wasEnabled: Bool?) -> Bool {
        refresh()
        if wasEnabled == true && status == .notRegistered { change(true) }
        return status != .enabled && !(wasEnabled == false && status == .notRegistered)
    }
}
