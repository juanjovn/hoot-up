import CryptoKit
import Foundation

/// Compile with the shipping verifier. Only --online needs network access.
/// Never run the downloaded software or write to either Applications folder.
@main struct VerifyUpdate {
    static func main() async {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            guard args.count == 2 else { throw Issue("Expected a mode and file.") }
            let file = URL(fileURLWithPath: args[1])
            switch args[0] {
            case "--preflight":
                try verifyBundle(image: file, expected: nil)
            case "--local":
                let release = try HootRelease.decode(Data(contentsOf: file))
                let image = URL(fileURLWithPath: "dist").appendingPathComponent(release.package.url.lastPathComponent)
                try verifyArchive(image, release)
                try verifyBundle(image: image, expected: release)
            case "--online":
                let feed = try await HTTPS.metadata(HootRelease.feedURL, lookup: .hootFeed)
                let release = try HootRelease.decode(feed)
                guard try Data(contentsOf: file) == feed else {
                    throw Issue("GitHub is serving a different appcast.")
                }
                let (image, response) = try await HTTPS.download(release.package, lookup: .hootArchive)
                defer { try? FileManager.default.removeItem(at: image) }
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      HTTPS.permits(response.url, lookup: .hootArchive) else { throw HootRelease.invalid }
                try verifyArchive(image, release)
            default:
                throw Issue("Unknown mode.")
            }
        } catch {
            FileHandle.standardError.write(Data("Update verification failed. \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func verifyArchive(_ image: URL, _ release: HootRelease) throws {
        try Installer.verifyArchive(image, release.package)
        let digest = SHA256.hash(data: try Data(contentsOf: image)).map { String(format: "%02x", $0) }.joined()
        print("Verified signed feed and DMG for \(release.label)\n\(digest)  \(release.package.url.lastPathComponent)")
    }

    private static func verifyBundle(image: URL, expected: HootRelease?) throws {
        let reference = try SelfUpdateBundle(URL(fileURLWithPath: "dist/Hoot-Up.app").standardizedFileURL, expected: expected)
        let name = "Hoot-Up-\(reference.app.version)-build.\(reference.app.build).dmg"
        let values = try image.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard image.lastPathComponent == name, values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, (1...HootRelease.archiveLimit).contains(Int64(size)) else { throw HootRelease.invalid }
        if expected == nil, FileManager.default.fileExists(atPath: "Updates/appcast.xml") {
            let previous = try HootRelease.decode(Data(contentsOf: URL(fileURLWithPath: "Updates/appcast.xml")))
            guard let build = Int(reference.app.build), build > previous.build,
                  let version = Version(reference.app.version), let old = Version(previous.version), version >= old else {
                throw Issue("Increment the build number and keep the version at least as high as the last release.")
            }
        }
        let scratch = try Installer.temporaryFolder()
        defer { Installer.cleanup(scratch) }
        let staged = try Installer.stage(.dmg, archive: image, directory: scratch, app: reference.app)
        let candidate = try SelfUpdateBundle(staged, replacing: reference, expected: expected)
        guard candidate.codeHash == reference.codeHash, candidate.app.version == reference.app.version,
              candidate.app.build == reference.app.build else { throw HootRelease.invalid }
        print("Verified the official bundle and relaunch helper inside the DMG.")
    }
}
