import Foundation

/// The catalog provides version metadata. Only construct links to Apple,
/// and never route Xcode through the automatic app replacement pipeline.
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

    public struct Option: Sendable, Equatable {
        public let number: String
        public let label: String
        public let build: String
        public let archive: URL?
        public let installCommand: String

        public var developerPage: URL {
            var page = URLComponents(url: XcodeCatalog.downloads, resolvingAgainstBaseURL: false)
            page?.queryItems = [URLQueryItem(name: "q", value: "Xcode " + number)]
            return page?.url ?? XcodeCatalog.downloads
        }
    }

    /// Compare the entire catalog URL with a locally generated Apple path.
    /// A redirector, credentials, query, mismatched build channel or alternate
    /// host gets only a version-filtered search on Apple Developer.
    private static func archive(_ source: String?, number: String, channel: Int,
                                sequence: Int, arch: String) -> URL? {
        guard let source, source.utf8.count < 384 else { return nil }
        let suffix: String
        switch channel {
        case 0: suffix = "_beta"
        case 1: suffix = "_Release_Candidate"
        case 2: suffix = ""
        default: return nil
        }
        let ordinal = sequence > 1 ? "_\(sequence)" : ""
        let names = number.hasSuffix(".0") ? [number, String(number.dropLast(2))] : [number]
        let variants = arch == "arm64" ? ["", "_Apple_silicon", "_Universal"] : ["", "_Universal"]
        for name in names {
            let base = "Xcode_" + name + suffix + ordinal
            for variant in variants {
                let path = "/Developer_Tools/\(base)/\(base)\(variant).xip"
                guard source == "https://download.developer.apple.com" + path else { continue }
                let encoded = path.replacingOccurrences(of: "/", with: "%2F")
                return URL(string: "https://developer.apple.com/services-account/download?path=" + encoded)
            }
        }
        return nil
    }

    private struct Entry {
        let version: Version
        let build: String
        let channel: Int // Stable > release candidate > beta at a given version.
        let sequence: Int
        let label: String
        let option: Option
        let preferredArchive: Bool

        init?(_ row: [String: Any], system: Version, arch: String) {
            guard let name = row["name"] as? String,
                  name == "Xcode" || name == "Xcode (Universal)" || (arch == "arm64" && name == "Xcode (Apple Silicon)"),
                  let minimum = row["requires"] as? String, let requirement = Version(minimum), requirement <= system,
                  let fields = row["version"] as? [String: Any],
                  let number = fields["number"] as? String, number.utf8.count <= 24,
                  number.wholeMatch(of: /[0-9]+(?:\.[0-9]+){0,2}/) != nil,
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
            let source = download?["url"] as? String
            let archive = XcodeCatalog.archive(source, number: number, channel: channel,
                                               sequence: sequence, arch: arch)
            preferredArchive = arch == "arm64" && source?.hasSuffix("_Apple_silicon.xip") == true && archive != nil
            // Xcodes CLI spells the first RC "Release Candidate" without a 1.
            let cliVersion = channel == 1
                ? number + " Release Candidate" + (sequence > 1 ? " \(sequence)" : "")
                : label
            option = Option(number: number, label: label, build: build, archive: archive,
                            installCommand: "xcodes install --update " + cliVersion)
        }

        func precedes(_ other: Entry) -> Bool {
            if version != other.version { return version < other.version }
            if channel != other.channel { return channel < other.channel }
            if sequence != other.sequence { return sequence < other.sequence }
            if (option.archive == nil) != (other.option.archive == nil) { return option.archive == nil }
            return !preferredArchive && other.preferredArchive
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
        // Check the two tracks independently. An up-to-date preview must not
        // hide a stable update for a different installation on the same Mac.
        func offer(for target: Entry) -> (app: LocalApp, release: Entry)? {
            guard !apps.contains(where: { $0.build == target.build }) else { return nil }
            let eligible = apps.filter { app in
                guard let version = Version(app.version) else { return false }
                if version != target.version { return version < target.version }
                let installed = entries.filter { $0.build == app.build && $0.version == version }.max { $0.precedes($1) }
                return installed?.precedes(target) == true
            }
            let newest = eligible.compactMap { Version($0.version) }.max()
            guard let preferred = eligible.first(where: { Version($0.version) == newest }) else { return nil }
            return (preferred, target)
        }
        var offers = [offer(for: best)].compactMap { $0 }
        if best.channel != 2, let stable, let alternative = offer(for: stable) {
            offers.append(alternative)
        }
        let current = apps.contains { $0.build == best.build }
        return apps.map { app in
            func result(_ status: Status) -> Finding { Finding(app: app, status: status) }
            guard let version = Version(app.version) else { return result(.managed("Check this build with Apple")) }
            if app.build == best.build { return result(.current) }
            if version > best.version { return result(.managed("Newer than the selected Xcode channel")) }
            guard let primary = offers.first, app.id == primary.app.id else {
                if current { return result(.managed("Xcode \(best.label) is already installed")) }
                if version == best.version { return result(.managed("Check this Xcode build with Apple")) }
                return result(.managed("Kept alongside another Xcode installation"))
            }
            let choices = offers.map { $0.release.option }
            var detail = "Build \(primary.release.build)"
            if let additional = choices.dropFirst().first {
                detail += " · Stable \(additional.label) also available"
            }
            return result(.update(Release(version: primary.release.label, build: primary.release.build, notes: nil, file: nil,
                                          manualReason: detail, manualOnly: true, xcodeOptions: choices)))
        }
    }

    public static func findings(_ apps: [LocalApp], previews: Bool) async -> [Finding] {
        guard !apps.isEmpty, apps.allSatisfy({ $0.source == .xcode }) else { return [] }
        do {
            let data = try await HTTPS.metadata(feed, lookup: .xcode)
            return try check(data, apps: apps, previews: previews)
        } catch {
            let reason = (error as? Issue)?.errorDescription ?? "Couldn’t check Xcode Releases"
            return apps.map { Finding(app: $0, status: .failed(reason)) }
        }
    }
}
