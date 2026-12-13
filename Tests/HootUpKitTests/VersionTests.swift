import Testing
@testable import HootUpKit

@Test func dottedVersions() {
    #expect(Version("1.2.0") == Version("1.2"))
    #expect(Version("1.10")! > Version("1.9.9")!)
    #expect(Version("Build 4215")! > Version("4200")!)
    #expect(Version("2.0-beta") == nil)
    #expect(Version("2..1") == nil)
}

@Test func boundedVersionParsing() {
    #expect(Version(String(repeating: "1.", count: 40_000) + "0") == nil)
    #expect(Version(String(repeating: "0", count: 25) + "1") == nil)
    #expect(Version("1.2.3.4.5.6.7.8.9.10.11.12") != nil)
    #expect(Version("1.2.3.4.5.6.7.8.9.10.11.12.13") == nil)
}
