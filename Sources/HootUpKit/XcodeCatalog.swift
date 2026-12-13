import Foundation

/// Xcode Releases provides availability metadata only. Never use a URL from
/// the community feed for a download. Toolchains are always installed by hand.
public enum XcodeCatalog {
    public static let downloads = URL(string: "https://developer.apple.com/download/all/?q=Xcode")!
    private static let feed = URL(string: "https://xcodereleases.com/data.json")!

    #if arch(arm64)
    static let cpu = "arm64"
    #else
    static let cpu = "x86_64"
    #endif

    static func productBuild(in bundle: URL) -> String? {
        // DTXcodeBuild identifies the compiler that built Xcode, not this installation.
        let url = bundle.appendingPathComponent("Contents/version.plist")
        guard Installer.realFile(["Contents", "version.plist"], in: bundle),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size < 100_000,
              let data = try? Data(contentsOf: url),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let build = info["ProductBuildVersion"] as? String, validBuild(build) else { return nil }
        return build
    }

    private static func validBuild(_ build: String) -> Bool {
        (1...24).contains(build.utf8.count) &&
        build.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
    }

    private struct Entry {
        let version: Version
        let build: String
        let channel: Int // Stable > release candidate > beta at a given version.
        let sequence: Int
        let label: String

        init?(_ row: [String: Any], system: Version, arch: String) {
            guard let name = row["name"] as? String,
                  name == "Xcode" || name == "Xcode (Universal)" || (arch == "arm64" && name == "Xcode (Apple Silicon)"),
                  let minimum = row["requires"] as? String, let requirement = Version(minimum), requirement <= system,
                  let fields = row["version"] as? [String: Any],
                  let number = fields["number"] as? String, number.utf8.count <= 24, !number.hasPrefix("Build "),
                  let version = Version(number), let build = fields["build"] as? String, validBuild(build),
                  let release = fields["release"] as? [String: Any], release.count == 1 else { return nil }
            let links = row["links"] as? [String: Any]
            let download = links?["download"] as? [String: Any]
            if let architectures = download?["architectures"] {
                guard (architectures as? [String])?.contains(arch) == true else { return nil }
            }
            self.version = version
            self.build = build
            if release["release"] as? Bool == true || release["gm"] as? Bool == true {
                (channel, sequence, label) = (2, 0, number)
            } else if let rc = release["rc"] as? Int, (1...99).contains(rc) {
                (channel, sequence, label) = (1, rc, "\(number) RC \(rc)")
            } else if let beta = release["beta"] as? Int, (1...99).contains(beta) {
                (channel, sequence, label) = (0, beta, "\(number) Beta \(beta)")
            } else { return nil }
        }

        func precedes(_ other: Entry) -> Bool {
            if version != other.version { return version < other.version }
            if channel != other.channel { return channel < other.channel }
            return sequence < other.sequence
        }
    }

    static func check(_ data: Data, apps: [LocalApp], previews: Bool,
                      system: Version = .system, arch: String = cpu) throws -> [Finding] {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw Issue("Couldn’t read Xcode releases")
        }
        let entries = rows.compactMap { Entry($0, system: system, arch: arch) }
        let stable = entries.filter { $0.channel == 2 }.max { $0.precedes($1) }
        guard let best = previews ? entries.max(by: { $0.precedes($1) }) : stable else {
            throw Issue("No compatible Xcode release found")
        }
        // Keep older side-by-side toolchains visible, but offer a new download only once.
        let current = apps.first { $0.build == best.build }
        let eligible = apps.filter { app in
            guard let version = Version(app.version) else { return false }
            if version != best.version { return version < best.version }
            let installed = entries.filter { $0.build == app.build && $0.version == version }.max { $0.precedes($1) }
            return installed?.precedes(best) == true
        }
        let newest = eligible.compactMap { Version($0.version) }.max()
        let preferred = eligible.first { Version($0.version) == newest }
        return apps.map { app in
            func result(_ status: Status) -> Finding { Finding(app: app, status: status) }
            guard let version = Version(app.version) else { return result(.managed("Check this build with Apple")) }
            if app.build == best.build { return result(.current) }
            if version > best.version { return result(.managed("Newer than the selected Xcode channel")) }
            if current != nil { return result(.managed("Xcode \(best.label) is already installed")) }
            if version == best.version && !eligible.contains(app) {
                return result(.managed("Check this Xcode build with Apple"))
            }
            guard app.id == preferred?.id else { return result(.managed("Kept alongside another Xcode installation")) }
            var detail = "Build \(best.build) · Download from Apple"
            if best.channel != 2, let stable, stable.version > version, !apps.contains(where: { $0.build == stable.build }) {
                detail += " · Stable \(stable.label) also available"
            }
            return result(.update(Release(version: best.label, build: best.build, notes: nil, file: nil,
                                          manualReason: detail, manualOnly: true)))
        }
    }

    public static func findings(_ apps: [LocalApp], previews: Bool) async -> [Finding] {
        guard !apps.isEmpty, apps.allSatisfy({ $0.source == .xcode }) else { return [] }
        do {
            let data = try await HTTPS.metadata(feed, lookup: .xcode)
            return try check(data, apps: apps, previews: previews)
        } catch {
            return apps.map { Finding(app: $0, status: .failed("Couldn’t check Xcode Releases")) }
        }
    }
}
