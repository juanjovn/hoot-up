import Foundation
import ServiceManagement
import Testing
@testable import HootUpKit
@testable import HootUp

@MainActor private final class TestLogin {
    var status: SMAppService.Status = .notRegistered
    var writes: [Bool] = []
    var fail = false
    lazy var item = LoginItem(read: { [unowned self] in self.status }, write: { [unowned self] enabled in
        self.writes.append(enabled)
        if self.fail { throw HootUpKit.Issue("Test failure") }
        self.status = enabled ? .enabled : .notRegistered
    })
}

@MainActor private func isolated(_ check: (UserDefaults, TestLogin) throws -> Void) rethrows {
    let suite = "HootUp-Relaunch-" + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    try check(prefs, TestLogin())
}

@Test @MainActor func legacyUpdateRereadsSettingsAfterTheLaunchHandshake() {
    isolated { prefs, login in
        let relaunched = Library(prefs: prefs, loginItem: login.item)
        #expect(!relaunched.automatic && !relaunched.hideDockWhenClosed)
        // The old release's defaults become visible before confirmation.
        prefs.set(true, forKey: "allowedChecks")
        prefs.set(true, forKey: "automatic")
        prefs.set(true, forKey: "hideDockWhenClosed")
        prefs.set(true, forKey: "showMenu")
        prefs.set(["protected"], forKey: "excluded")
        prefs.set(["old": "2.0"], forKey: "skipped")
        prefs.set(24, forKey: "hours")
        PreviousVersionPolicy.trash.save(in: prefs)
        relaunched.restoreSettings(after: .updated(UUID()), build: 11, installed: true)
        #expect(relaunched.automatic && relaunched.hideDockWhenClosed && relaunched.showMenu)
        #expect(relaunched.excluded == ["protected"] && relaunched.skipped == ["old": ["2.0"]])
        #expect(relaunched.hours == 24 && relaunched.retention == .trash)
        #expect(prefs.dictionary(forKey: "skipped") as? [String: String] == ["old": "2.0"])
        #expect(MainWindow.hideWhenClosed(prefs))
        #expect(relaunched.reviewAfterUpdate && relaunched.reviewLogin)
        #expect(login.writes.isEmpty)
        #expect(relaunched.lastReplacement == nil)
    }
}

@Test @MainActor func menuDockAndAutomaticSettingsSurviveQuitAndRelaunch() {
    for active in [true, false] {
        isolated { prefs, login in
            let model = Library(prefs: prefs, loginItem: login.item)
            model.allowChecks()
            model.showMenu = true
            model.hideDockWhenClosed = active
            model.automatic = active
            model.hours = 24
            model.excluded = ["/Applications/Fixture.app"]
            model.skipped = ["fixture": ["2.0:"]]
            model.updatingHootUp = .relaunching
            model.menuExtraChanged(false)
            _ = model.prepareToQuit()
            model.menuExtraChanged(false)
            let next = Library(prefs: prefs, loginItem: login.item)
            #expect(next.automatic == active)
            #expect(next.showMenu && next.hideDockWhenClosed == active)
            #expect(MainWindow.hideWhenClosed(prefs) == active)
            #expect(next.hours == 24 && next.excluded == model.excluded && next.skipped == model.skipped)
            #expect(login.writes.isEmpty)
        }
    }
}

@Test @MainActor func verifiedUpdateRecoversMissingOptionsAndLostLoginOnce() throws {
    try isolated { prefs, login in
        let id = UUID()
        let old = Library(prefs: prefs, loginItem: login.item)
        old.allowChecks()
        old.automatic = true
        old.showMenu = false
        old.hideDockWhenClosed = true
        login.status = .enabled
        try RelaunchSettings.save(in: prefs, id: id, build: 12, choices: AppChoices(prefs),
                                  loginEnabled: login.item.enabledBeforeUpdate())
        for key in ["showMenu", "automatic", "hideDockWhenClosed"] { prefs.removeObject(forKey: key) }
        login.status = .notRegistered
        let current = Library(prefs: prefs, loginItem: login.item)
        current.restoreSettings(after: .updated(id), build: 12, installed: true)
        #expect(current.automatic && !current.showMenu && current.hideDockWhenClosed)
        #expect(!MainWindow.hideWhenClosed(prefs))
        current.showMenu = true
        #expect(MainWindow.hideWhenClosed(prefs))
        #expect(login.writes == [true] && login.status == .enabled)
        #expect(!current.reviewLogin && current.reviewAfterUpdate)
        #expect(prefs.data(forKey: RelaunchSettings.key) == nil)
        login.status = .notRegistered
        current.restoreSettings(after: .updated(id), build: 12, installed: true)
        #expect(login.writes == [true])
        #expect(login.status == .notRegistered)
    }
}

@Test @MainActor func automaticRecoveryRequiresTheSameSafetySettings() throws {
    for affected in ["excluded", "skipped", "previousVersionPolicy", "none"] {
        try isolated { prefs, login in
            let id = UUID()
            prefs.set(true, forKey: "allowedChecks")
            prefs.set(true, forKey: "automatic")
            prefs.set(["hidden", "protected"], forKey: "excluded")
            prefs.set(["example": ["2", "1"]], forKey: "skipped")
            PreviousVersionPolicy.trash.save(in: prefs)
            try RelaunchSettings.save(in: prefs, id: id, build: 12, choices: AppChoices(prefs), loginEnabled: false)
            prefs.set(["protected", "hidden"], forKey: "excluded")
            prefs.set(["example": ["1", "2"]], forKey: "skipped")
            prefs.removeObject(forKey: affected)
            if affected != "skipped" { prefs.removeObject(forKey: "automatic") }
            let model = Library(prefs: prefs, loginItem: login.item)
            model.restoreSettings(after: .updated(id), build: 12, installed: true)
            #expect(model.automatic == (affected == "none"))
            #expect(prefs.bool(forKey: "automatic") == model.automatic)
            #expect((model.notice?.warning == true) == (affected != "none"))
        }
    }
}

@Test @MainActor func explicitOffAlwaysWinsOverThePreUpdateCopy() throws {
    try isolated { prefs, login in
        let id = UUID()
        for key in ["allowedChecks", "automatic", "showMenu", "hideDockWhenClosed"] { prefs.set(true, forKey: key) }
        try RelaunchSettings.save(in: prefs, id: id, build: 12, choices: AppChoices(prefs), loginEnabled: false)
        for key in ["automatic", "showMenu", "hideDockWhenClosed"] { prefs.set(false, forKey: key) }
        let model = Library(prefs: prefs, loginItem: login.item)
        model.restoreSettings(after: .updated(id), build: 12, installed: true)
        #expect(!model.automatic && !model.hideDockWhenClosed && !model.showMenu)
        #expect(!model.reviewLogin && login.writes.isEmpty)
    }
}

@Test @MainActor func onlyTheMatchingConfirmedRelaunchCanUsePreferences() throws {
    let id = UUID()
    for (outcome, build, path, age) in [
        (nil as HootRelease.Restart?, 12, Bundle.main.bundlePath, 0.0),
        (.interrupted, 12, Bundle.main.bundlePath, 0),
        (.unconfirmed, 12, Bundle.main.bundlePath, 0),
        (.updated(UUID()), 12, Bundle.main.bundlePath, 0),
        (.updated(id), 11, Bundle.main.bundlePath, 0),
        (.updated(id), 12, "/Applications/Other.app", 0),
        (.updated(id), 12, Bundle.main.bundlePath, 3600),
        (.updated(id), 12, Bundle.main.bundlePath, -300)
    ] {
        try isolated { prefs, login in
            prefs.set(true, forKey: "allowedChecks")
            prefs.set(true, forKey: "automatic")
            try RelaunchSettings.save(in: prefs, id: id, build: 12, choices: AppChoices(prefs),
                                      loginEnabled: true, location: path, now: Date().addingTimeInterval(-age))
            prefs.removeObject(forKey: "automatic")
            let model = Library(prefs: prefs, loginItem: login.item)
            model.restoreSettings(after: outcome, build: build, installed: true)
            #expect(!model.automatic && login.writes.isEmpty)
            #expect(prefs.data(forKey: RelaunchSettings.key) == nil)
        }
    }
}

@Test @MainActor func noConsentOrRecoveryNeverRestartsAutomaticWork() throws {
    for allowed in [true, false] {
        try isolated { prefs, login in
            let id = UUID()
            prefs.set(true, forKey: "allowedChecks")
            prefs.set(true, forKey: "automatic")
            try RelaunchSettings.save(in: prefs, id: id, build: 12, choices: AppChoices(prefs), loginEnabled: nil)
            prefs.set(allowed, forKey: "allowedChecks")
            if allowed { prefs.set(["held": "recovery-folder"], forKey: "recovery") }
            prefs.removeObject(forKey: "automatic")
            let model = Library(prefs: prefs, loginItem: login.item)
            model.restoreSettings(after: .updated(id), build: 12, installed: true)
            #expect(!model.automatic && !prefs.bool(forKey: "automatic"))
            #expect(prefs.bool(forKey: "allowedChecks") == allowed)
            #expect(model.reviewAfterUpdate == allowed && login.writes.isEmpty)
        }
    }
}

@Test @MainActor func neverRegisterOnDenialUnknownStatusOrMissingOptIn() {
    for state: SMAppService.Status in [.enabled, .requiresApproval, .notFound, .notRegistered] {
        for wasEnabled: Bool? in [true, false, nil] where !(state == .notRegistered && wasEnabled == true) {
            let login = TestLogin()
            login.status = state
            let review = login.item.afterUpdate(wasEnabled: wasEnabled)
            #expect(login.writes.isEmpty && login.item.status == state)
            #expect(review == (state != .enabled && !(state == .notRegistered && wasEnabled == false)))
            if state == .requiresApproval || state == .notFound {
                #expect(login.item.enabledBeforeUpdate() == nil)
            }
        }
    }
}

@Test @MainActor func registrationFailureIsVisibleAndRefreshDoesNotRegisterAgain() {
    let login = TestLogin()
    login.fail = true
    #expect(login.item.afterUpdate(wasEnabled: true))
    #expect(login.item.problem != nil && login.item.status == .notRegistered)
    login.item.refresh()
    #expect(login.writes == [true])
    login.status = .enabled
    login.item.refresh()
    #expect(login.item.status == .enabled && login.item.problem == nil)
    login.fail = false
    login.item.change(false)
    #expect(login.writes == [true, false] && login.item.enabledBeforeUpdate() == false)
}

@Test @MainActor func registrationRespectsARevocationDuringStartup() {
    var reads = 0
    var writes = [Bool]()
    let login = LoginItem(read: {
        reads += 1
        return reads == 1 ? .notRegistered : .requiresApproval
    }, write: { writes.append($0) })
    #expect(login.afterUpdate(wasEnabled: true))
    #expect(writes.isEmpty && login.status == .requiresApproval)
}

@Test @MainActor func aFailedRegistrationCanBeRetriedByTheUser() {
    let login = TestLogin()
    login.fail = true
    #expect(login.item.afterUpdate(wasEnabled: true))
    #expect(login.item.problem != nil && login.writes == [true])
    login.fail = false
    login.item.change(true)
    #expect(login.writes == [true, true] && login.item.status == .enabled && login.item.problem == nil)
}

@Test @MainActor func previousBuildHasOnlyHistoricalAppManagementEvidence() throws {
    try isolated { prefs, _ in
        let old = ReplacementResult(allowed: true, date: Date().addingTimeInterval(-300))
        let encoded = try JSONEncoder().encode(old)
        var record = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        record["build"] = "1.1.2 (build 10)"
        prefs.set(try JSONSerialization.data(withJSONObject: record), forKey: "lastGUIReplacement")
        let prior = try #require(ReplacementResult.load(prefs))
        #expect(prior.allowed && !prior.isCurrentBuild && abs(prior.date.timeIntervalSince(old.date)) < 0.001)
        record["location"] = "/Applications/Other.app"
        prefs.set(try JSONSerialization.data(withJSONObject: record), forKey: "lastGUIReplacement")
        #expect(ReplacementResult.load(prefs) == nil)
        ReplacementResult(allowed: false, date: Date().addingTimeInterval(600)).save(in: prefs)
        #expect(ReplacementResult.load(prefs) == nil)
        ReplacementResult(allowed: false).save(in: prefs)
        #expect(ReplacementResult.load(prefs)?.isCurrentBuild == true)
    }
}
