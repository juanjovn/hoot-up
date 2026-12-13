import Testing
@testable import HootUpKit

@Test func dottedVersions() {
    #expect(Version("1.2.0") == Version("1.2"))
    #expect(Version("1.10")! > Version("1.9.9")!)
    #expect(Version("Build 4215")! > Version("4200")!)
    #expect(Version("2.0-beta") == nil)
    #expect(Version("2..1") == nil)
}
