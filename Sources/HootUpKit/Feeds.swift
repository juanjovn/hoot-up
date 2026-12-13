import Foundation
import CryptoKit

enum Sparkle {
    // An informational update can apply to every build, just the listed builds,
    // or builds below a threshold. Unknown rules must never permit installation.
    private static func informational(_ item: XMLElement, installed: Version) -> Bool {
        item.elements(forName: "sparkle:informationalUpdate").contains { restriction in
            let rules = restriction.children?.compactMap { $0 as? XMLElement } ?? []
            return rules.isEmpty || rules.contains { rule in
                guard let text = rule.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let limit = Version(text) else { return true }
                switch rule.name {
                case "sparkle:version": return installed == limit
                case "sparkle:belowVersion": return installed < limit
                default: return true
                }
            }
        }
    }

    static func verifyFeed(_ data: Data, key: Data?) throws -> Data {
        let marker = Data("<!-- sparkle-signatures:".utf8)
        guard let key, let range = data.range(of: marker, options: .backwards),
              let footer = String(data: data[range.upperBound...], encoding: .utf8) else {
            throw Issue("Missing feed signature")
        }
        let lines = footer.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let payload = Data(data[..<range.lowerBound])
        guard lines.count == 3, lines[1] == "length: \(payload.count)", lines[2] == "-->",
              lines[0].hasPrefix("edSignature: "), let signature = Data(base64Encoded: String(lines[0].dropFirst(13))),
              try Curve25519.Signing.PublicKey(rawRepresentation: key).isValidSignature(signature, for: payload)
        else { throw Issue("Invalid feed signature") }
        return payload
    }

    static func check(_ data: Data, app: LocalApp) throws -> Status {
        guard let old = Version(app.build), let installed = Version(app.version) else {
            return .managed("Check this build in the app")
        }
        // Release notes can contain an inert HTML doctype in CDATA. No XML
        // entities, external declarations or document DTDs are supported.
        let payload = app.signedFeed ? try verifyFeed(data, key: app.key) : data
        guard let text = String(data: payload, encoding: .utf8),
              !text.contains("<!ENTITY"),
              !text.replacingOccurrences(of: "<!DOCTYPE html>", with: "").contains("<!DOCTYPE")
        else { throw Issue("Unsupported feed format") }
        let doc = try XMLDocument(xmlString: text, options: [.nodeLoadExternalEntitiesNever])
        guard doc.dtd == nil, doc.rootElement()?.name == "rss" else { throw Issue("Unsupported feed format") }
        let channel = doc.rootElement()?.elements(forName: "channel").first
        if app.bindFeed && channel?.elements(forName: "sparkle:bundleIdentifier").first?.stringValue != app.bundleID {
            throw Issue("Unexpected app in signed feed")
        }
        let items = channel?.elements(forName: "item") ?? []
        var best: (build: Version, release: Release)?
        var requiresIntermediate: (build: Version, release: Release)?
        var sawStable = false
        for item in items {
            func field(_ key: String) -> String? {
                item.elements(forName: key).first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard (field("sparkle:channel") ?? "").isEmpty,
                  field("title")?.range(of: #"(?i)\b(beta|alpha|nightly|preview|rc|canary)\d*\b"#,
                                        options: .regularExpression) == nil else { continue }
            let enclosure = item.elements(forName: "enclosure").first
            func attr(_ key: String) -> String? { enclosure?.attribute(forName: key)?.stringValue }
            let url = URL.web(attr("url"))
            let needsHandoff = informational(item, installed: old)
            guard attr("sparkle:deltaFrom") == nil, (attr("sparkle:os") ?? "macos") == "macos",
                  let build = field("sparkle:version") ?? attr("sparkle:version"), let numeric = Version(build),
                  url != nil || needsHandoff || URL.web(field("link")) != nil else { continue }
            let short = (field("sparkle:shortVersionString") ?? attr("sparkle:shortVersionString"))
                .flatMap { $0.isEmpty ? nil : $0 }
            if let short, Version(short) == nil { continue }
            let filename = url?.lastPathComponent ?? ""
            #if arch(arm64)
            if filename.contains("x86_64") || filename.contains("x64.") { continue }
            #else
            if field("sparkle:hardwareRequirements") == "arm64" || filename.contains("arm64") { continue }
            #endif
            if let min = field("sparkle:minimumSystemVersion") {
                guard let v = Version(min), v <= .system else { continue }
            }
            if let max = field("sparkle:maximumSystemVersion") {
                guard let v = Version(max), v >= .system else { continue }
            }
            sawStable = true
            guard numeric > old, numeric >= (best?.build ?? old) else { continue }
            if best?.build == numeric && best?.release.file != nil { continue }
            if let short, let display = Version(short), display < installed { continue }
            let needsIntermediate = field("sparkle:minimumUpdateVersion").map { value in
                Version(value).map { $0 > old } ?? true
            } ?? false
            let phased = field("sparkle:phasedRolloutInterval") != nil || field("sparkle:minimumAutoupdateVersion") != nil
            let hardware = field("sparkle:hardwareRequirements")
            let length = attr("length").flatMap(Int64.init).flatMap { $0 > 0 ? $0 : nil }
            var file: PackageFile?
            // A build identifies the archive but cannot tell the user which
            // marketing version they would approve, even for a signed archive.
            if short != nil, !needsHandoff, !needsIntermediate, let url, let key = app.key, key.count == 32,
               let encoded = attr("sparkle:edSignature"), let sig = Data(base64Encoded: encoded), sig.count == 64,
               let kind = PackageFile.Kind(rawValue: url.pathExtension.lowercased()),
               (attr("sparkle:installationType") ?? field("sparkle:installationType") ?? "application") == "application",
               hardware == nil || hardware == "arm64", (length ?? 0) <= HTTPS.maxArchiveSize {
                file = PackageFile(url: url, proof: .ed25519(key: key, signature: sig), kind: kind, size: length)
            }
            let notes = URL.web(field("sparkle:releaseNotesLink") ?? field("sparkle:fullReleaseNotesLink"))
            let buildLabel = build.hasPrefix("Build ") ? build : "Build \(build)"
            let handoff = short == nil ? "Only a build number is available. Use the app’s own updater." : "Use the app’s own updater"
            let release = Release(version: short ?? buildLabel, build: build, notes: notes, file: file,
                                  manualReason: file == nil ? handoff : nil,
                                  manualOnly: phased || short == nil, usesBuildAsVersion: short == nil)
            // A newer build may first require a lower one from the same feed.
            if needsIntermediate {
                if numeric > (requiresIntermediate?.build ?? old) { requiresIntermediate = (numeric, release) }
            } else {
                best = (numeric, release)
            }
        }
        if let best {
            var release = best.release
            if let requiresIntermediate, requiresIntermediate.build > best.build { release.intermediate = true }
            return .update(release)
        }
        if let requiresIntermediate { return .update(requiresIntermediate.release) }
        guard sawStable else { throw Issue("No compatible stable release found") }
        return .current
    }
}

enum Catalog {
    // Match by bundle identity, never by a fuzzy title. Some tools require their own installers.
    static let entries = [
        "com.anthropic.claudefordesktop": "claude",
        "com.hnc.Discord": "discord", "com.figma.Desktop": "figma",
        "com.docker.docker": "docker-desktop", "ru.keepcoder.Telegram": "telegram",
        "com.mitchellh.ghostty": "ghostty", "com.openai.codex": "chatgpt",
        "net.whatsapp.WhatsApp": "whatsapp", "com.spotify.client": "spotify",
        "com.termius-dmg.mac": "termius", "com.sublimetext.4": "sublime-text",
        "com.postmanlabs.mac": "postman", "org.m0k.transmission": "transmission",
        "com.torusknot.SourceTreeNotMAS": "sourcetree", "com.microsoft.VSCode": "visual-studio-code",
        "com.brave.Browser": "brave-browser", "org.mozilla.firefox": "firefox",
        "md.obsidian": "obsidian", "com.tinyspeck.slackmacgap": "slack",
        "notion.id": "notion"
    ]

    static func check(_ data: Data, token: String, app: LocalApp) throws -> Status {
        guard app.bundleID != ChromeReleases.bundleID else {
            return .managed("Check Chrome → About Google Chrome")
        }
        guard let m = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              m["token"] as? String == token, m["tap"] as? String == "homebrew/cask",
              m["disabled"] as? Bool != true, let full = m["version"] as? String else {
            throw Issue("Cask unavailable")
        }
        // Casks can include a numeric revision or build. Don't truncate a
        // prerelease label to an apparently stable, auto-installable version.
        guard full.utf8.count <= 256, let match = full.wholeMatch(of: /([0-9]+(?:\.[0-9]+)*)(?:_[0-9]+)?(?:,[0-9]+(?:\.[0-9]+)*)?/),
              let installed = Version(app.version), let latest = Version(String(match.1)) else {
            return .managed("Check this build in \(app.source == .brew ? "Homebrew" : "the app")")
        }
        let version = String(match.1)
        guard latest > installed else { return .current }
        if let minimum = ((m["depends_on"] as? [String: Any])?["macos"] as? [String: [String]])?[">="]?.first,
           let min = Version(minimum), min > .system { return .managed("Requires macOS \(minimum)") }
        var file: PackageFile?
        let artifacts = m["artifacts"] as? [[String: Any]] ?? []
        let bundles = artifacts.compactMap { ($0["app"] as? [Any])?.first as? String }
        let simple = artifacts.allSatisfy {
            Set($0.keys).isSubset(of: ["app","target","uninstall","zap","binary","manpage",
                                       "zsh_completion","fish_completion","bash_completion"])
        }
        #if arch(arm64)
        // The API's default manifest is for Apple silicon. Other machines get a handoff.
        if app.source == .catalog, !app.signedFeed, entries[app.bundleID] == token, simple,
           bundles == [app.url.lastPathComponent], token != "docker-desktop",
           let digest = m["sha256"] as? String, digest.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
           let url = URL.web(m["url"] as? String),
           let type = PackageFile.Kind(rawValue: url.pathExtension.lowercased()) ?? (token == "postman" ? .zip : nil) {
            file = PackageFile(url: url, proof: .sha256(digest), kind: type, size: nil)
        }
        #endif
        return .update(Release(version: version, build: nil, notes: nil, file: file,
                               manualReason: file != nil ? nil : app.source == .brew ? "Managed by Homebrew" : "Listed in the catalog. Check availability in the app."))
    }
}

enum Store {
    struct Result: Decodable {
        let bundleId: String
        let version: String
        let trackId: Int
        let minimumOsVersion: String?
    }
    struct Response: Decodable { let results: [Result] }
    static func check(_ results: [Result], app: LocalApp) -> Status {
        guard let match = results.first(where: { $0.bundleId == app.bundleID }),
              let latest = Version(match.version), let installed = Version(app.version) else {
            return .managed("Check availability in the App Store")
        }
        if !app.wrapped, let min = match.minimumOsVersion, let minimum = Version(min), minimum > .system {
            return .managed("Requires macOS \(min)")
        }
        guard latest > installed else { return .current }
        return .update(Release(version: match.version, build: nil,
                               notes: URL.web("https://apps.apple.com/app/id\(match.trackId)"),
                               file: nil, manualReason: "Install in the App Store"))
    }
}
