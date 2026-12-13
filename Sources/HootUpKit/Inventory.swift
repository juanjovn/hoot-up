import Foundation

public enum Inventory {
    private static var fm: FileManager { .default }
    static let roots = [URL(fileURLWithPath: "/Applications", isDirectory: true),
                        fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]

    static func contents(_ directory: URL) -> [URL] {
        (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                     options: [.skipsHiddenFiles])) ?? []
    }

    /// Homebrew leaves a link from the installed cask version back to the app it owns.
    static func caskLinks() -> [String: String] {
        var links = [String: String]()
        for prefix in ["/opt/homebrew", "/usr/local"] {
            for cask in contents(URL(fileURLWithPath: prefix + "/Caskroom")) {
                let name = cask.lastPathComponent
                guard name.range(of: #"^[a-z0-9][a-z0-9+@._-]*$"#, options: .regularExpression) != nil else { continue }
                for version in contents(cask) {
                    for link in contents(version) where link.pathExtension == "app" {
                        links[link.resolvingSymlinksInPath().path] = name
                    }
                }
            }
        }
        return links
    }

    public static func apps() -> [LocalApp] {
        let links = caskLinks()
        let directories = roots.flatMap { [$0, $0.appendingPathComponent("Setapp"), $0.appendingPathComponent("Utilities")] }
        return directories.flatMap(contents).compactMap { url in
            guard url.pathExtension.lowercased() == "app",
                  url.resolvingSymlinksInPath().path == url.path else { return nil }
            return inspect(url, cask: links[url.path])
        }.filter { $0.bundleID != HootRelease.identifier }
         .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Keep a possible store app out of direct installs, but require a real
    /// store marker before sending its identifier to Apple. Never read receipts.
    static func hasStoreMarker(_ app: LocalApp) -> Bool {
        guard app.source == .store else { return false }
        func marker(_ path: String) -> Bool {
            let file = app.url.resolvingSymlinksInPath().appendingPathComponent(path)
            guard file.resolvingSymlinksInPath().path == file.path,
                  let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return false }
            return values.isRegularFile == true && (values.fileSize ?? 0) > 0
        }
        if marker("Contents/_MASReceipt/receipt") { return true }
        return app.wrapped && marker("Wrapper/iTunesMetadata.plist") && marker("Wrapper/BundleMetadata.plist")
    }

    static func inspect(_ url: URL, cask: String? = nil) -> LocalApp? {
        let bundle = url.resolvingSymlinksInPath()
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        let wrapped = !fm.fileExists(atPath: plist.path)
        let components: [String]
        if wrapped {
            guard Installer.realFile(["Wrapper"], in: bundle),
                  let nested = contents(bundle.appendingPathComponent("Wrapper"))
                    .first(where: { $0.pathExtension == "app" }) else { return nil }
            components = ["Wrapper", nested.lastPathComponent, "Info.plist"]
        } else {
            components = ["Contents", "Info.plist"]
        }
        let info = bundle.appendingPathComponent(components.joined(separator: "/"))
        guard Installer.realFile(components, in: bundle),
              let attributes = try? info.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              attributes.isRegularFile == true, let size = attributes.fileSize, size <= 8_000_000,
              let data = try? Data(contentsOf: info),
              let p = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = p["CFBundleIdentifier"] as? String, !id.isEmpty else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        let version = p["CFBundleShortVersionString"] as? String ?? p["CFBundleVersion"] as? String ?? "—"
        let xcode = id == "com.apple.dt.Xcode" && !wrapped
        let build = xcode ? (XcodeCatalog.productBuild(in: bundle) ?? "") : (p["CFBundleVersion"] as? String ?? version)
        let key = (p["SUPublicEDKey"] as? String).flatMap { Data(base64Encoded: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let feed = URL.web(p["SUFeedURL"] as? String)
        let needsSignedFeed = p["SURequireSignedFeed"] as? Bool == true || p["SURequireFeedBundleIdentifier"] as? Bool == true
        let source: Source
        if xcode {
            source = .xcode
        } else if id == "com.setapp.DesktopClient" || url.deletingLastPathComponent().lastPathComponent == "Setapp" {
            source = .setapp
        } else if wrapped || fm.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path) {
            source = .store
        } else if cask != nil {
            source = .brew
        } else if id == ChromeReleases.bundleID {
            source = .chrome
        } else if id == "com.apple.Safari" {
            source = .system
        } else if id.hasPrefix("com.apple.") {
            source = .other
        } else if feed != nil && (key != nil || needsSignedFeed || Catalog.entries[id] == nil) {
            source = .sparkle
        } else if Catalog.entries[id] != nil && !needsSignedFeed {
            source = .catalog
        } else {
            source = .other
        }
        let inode = (try? fm.attributesOfItem(atPath: bundle.path)[.systemFileNumber] as? NSNumber)?.uint64Value
        return LocalApp(url: url, bundleID: id, name: name, version: version, build: build, source: source,
                        cask: cask, feed: feed, key: key, allowsAuto: p["SUAllowsAutomaticUpdates"] as? Bool != false,
                        signedFeed: needsSignedFeed, bindFeed: p["SURequireFeedBundleIdentifier"] as? Bool == true,
                        wrapped: wrapped, minimumOS: minimumOS(p),
                        executable: p["CFBundleExecutable"] as? String, installationID: inode)
    }

    private static func minimumOS(_ info: [String: Any]) -> String? {
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        let general = info["LSMinimumSystemVersion"] as? String
        let perArchitecture = info["LSMinimumSystemVersionByArchitecture"] as? [String: Any]
        guard let specific = perArchitecture?[arch] as? String else { return general }
        guard let general, let base = Version(general), let native = Version(specific) else { return specific }
        return native > base ? specific : general
    }
}
