import Foundation

final class HTTPS: NSObject, URLSessionDownloadDelegate {
    enum Lookup: String, Sendable {
        case xcode = "xcodereleases.com"
        case apple = "itunes.apple.com"
        case homebrew = "formulae.brew.sh"
        case chrome = "versionhistory.googleapis.com"
        case hootFeed = "raw.githubusercontent.com"
        case hootArchive = "github.com"
    }

    static let maxArchiveSize: Int64 = 2_000_000_000
    private static let maxMetadataSize = 6_000_000
    private static let metadataSession = session(resourceTimeout: 35)
    private static let downloadSession = session(resourceTimeout: 600)
    private let limit: Int64
    private let lookup: Lookup?

    private init(limit: Int64, lookup: Lookup? = nil) {
        self.limit = limit
        self.lookup = lookup
    }

    private static func session(resourceTimeout: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = resourceTimeout
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    /// Catalog requests carry app identifiers. Keep those requests on the
    /// original service across every hop. Publisher feeds can use HTTPS CDNs.
    static func permits(_ url: URL?, lookup: Lookup?) -> Bool {
        guard let destination = URL.web(url?.absoluteString) else { return false }
        guard let lookup else { return true }
        if lookup == .hootArchive {
            let hosts = ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"]
            return hosts.contains(destination.host?.lowercased() ?? "") && destination.absoluteString.utf8.count <= 8192
        }
        if lookup == .hootFeed { return destination == HootRelease.feedURL }
        return destination.host?.lowercased() == lookup.rawValue && destination.absoluteString.utf8.count <= 2048
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        Self.permits(request.url, lookup: lookup) ? request : nil
    }

    static func metadata(_ url: URL, lookup: Lookup? = nil) async throws -> Data {
        guard permits(url, lookup: lookup) else { throw Issue("Unsupported update URL") }
        return try await MetadataRetry.fetch {
            try await metadataAttempt(url, lookup: lookup)
        }
    }

    private static func metadataAttempt(_ url: URL, lookup: Lookup?) async throws -> Data {
        let limit = lookup == .hootFeed ? HootRelease.feedLimit : maxMetadataSize
        let delegate = HTTPS(limit: Int64(limit), lookup: lookup)
        let (bytes, response) = try await metadataSession.bytes(from: url, delegate: delegate)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw Issue("Invalid update response") }
        guard http.statusCode == 200 else { throw MetadataRetry.HTTPFailure(http) }
        guard response.expectedContentLength <= limit else { throw Issue("Response too large") }
        var result = Data()
        for try await byte in bytes {
            guard result.count < limit else { throw Issue("Response too large") }
            result.append(byte)
        }
        return result
    }

    static func download(_ file: PackageFile, budget: Int64 = maxArchiveSize,
                         lookup: Lookup? = nil) async throws -> (URL, URLResponse) {
        guard permits(file.url, lookup: lookup) else { throw Issue("Unsupported download URL") }
        let limit = file.size ?? min(budget, maxArchiveSize)
        guard (1...maxArchiveSize).contains(limit) else { throw Issue("Unsupported download size") }
        guard limit <= budget else { throw Issue("Free up space before downloading.") }
        let request = URLRequest(url: file.url, timeoutInterval: 100)
        do {
            return try await downloadSession.download(for: request, delegate: HTTPS(limit: limit, lookup: lookup))
        } catch let error as URLError where error.code == .cancelled && !Task.isCancelled {
            if file.size == nil && budget < maxArchiveSize { throw Issue("Free up space before downloading.") }
            throw Issue("Download exceeded the expected size.")
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > limit || totalBytesWritten > limit {
            downloadTask.cancel()
        }
    }

    // The async download API returns the temporary file to the caller.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}
}

public enum Scanner {
    private static func check(_ app: LocalApp) async throws -> Status {
        if app.bundleID == ChromeReleases.bundleID && (app.source == .brew || app.source == .chrome) {
            let data = try await HTTPS.metadata(ChromeReleases.endpoint, lookup: .chrome)
            return try ChromeReleases.check(data, app: app)
        }
        switch app.source {
        case .chrome: return .managed("Check in Chrome")
        case .sparkle, .brew:
            if let url = app.feed {
                let status = try Sparkle.check(try await HTTPS.metadata(url), app: app)
                if app.source == .brew, case .update(let r) = status {
                    return .update(Release(version: r.version, build: r.build, notes: r.notes, file: nil,
                                           manualReason: "Managed by Homebrew", manualOnly: true,
                                           usesBuildAsVersion: r.usesBuildAsVersion, intermediate: r.intermediate))
                }
                return status
            }
            fallthrough
        case .catalog:
            guard let token = app.cask ?? Catalog.entries[app.bundleID],
                  let url = URL.web("https://formulae.brew.sh/api/cask/\(token).json") else {
                return .managed("Check in the app")
            }
            return try Catalog.check(try await HTTPS.metadata(url, lookup: .homebrew), token: token, app: app)
        case .xcode: return .managed("Check Xcode downloads")
        case .system: return .managed("Managed by Software Update")
        case .setapp: return .managed("Managed by Setapp")
        case .store: return .managed("Check in the App Store")
        case .other: return .managed("Check in the app")
        }
    }

    static func validStoreID(_ id: String) -> Bool {
        guard (3...255).contains(id.utf8.count) else { return false }
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count > 1 && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    static func storeURL(_ apps: [LocalApp]) -> URL? {
        guard let first = apps.first, apps.count <= 20,
              apps.allSatisfy({ $0.source == .store && $0.wrapped == first.wrapped && validStoreID($0.bundleID) })
        else { return nil }
        let ids = apps.map(\.bundleID).joined(separator: ",")
        let country = Locale.current.region?.identifier ?? "US"
        let entity = first.wrapped ? "software" : "macSoftware"
        var parts = URLComponents(string: "https://itunes.apple.com/lookup")!
        parts.queryItems = [URLQueryItem(name: "bundleId", value: ids), URLQueryItem(name: "country", value: country),
                            URLQueryItem(name: "entity", value: entity), URLQueryItem(name: "limit", value: "100")]
        guard let url = parts.url, HTTPS.permits(url, lookup: .apple) else { return nil }
        return url
    }

    private static func store(_ apps: [LocalApp]) async throws -> [Finding] {
        guard let url = storeURL(apps) else { throw Issue("Invalid App Store request") }
        let results = try JSONDecoder().decode(Store.Response.self, from: try await HTTPS.metadata(url, lookup: .apple)).results
        return apps.map { Finding(app: $0, status: Store.check(results, app: $0)) }
    }

    /// Split before reaching the encoded URL limit. A missing receipt or
    /// malformed ID stays visible locally without invalidating the other apps.
    static func storeBatches(_ apps: [LocalApp]) -> (batches: [[LocalApp]], unchecked: [Finding]) {
        var batches = [[LocalApp]]()
        var unchecked = [Finding]()
        for wrapped in [true, false] {
            var batch = [LocalApp]()
            for app in apps where app.source == .store && app.wrapped == wrapped {
                guard validStoreID(app.bundleID), Inventory.hasStoreMarker(app) else {
                    unchecked.append(Finding(app: app, status: .managed("Check in the App Store")))
                    continue
                }
                if !batch.isEmpty && storeURL(batch + [app]) == nil {
                    batches.append(batch)
                    batch.removeAll(keepingCapacity: true)
                }
                batch.append(app)
            }
            if !batch.isEmpty { batches.append(batch) }
        }
        return (batches, unchecked)
    }

    public static func scan(includeXcodePreviews: Bool = false,
                            progress: @Sendable (Int, Int) async -> Void = { _, _ in }) async -> [Finding] {
        let first = await lookup(Inventory.apps(), includeXcodePreviews: includeXcodePreviews, progress: progress)
        // A publisher may finish an update while other sources are still responding.
        // Retry only the changed apps, at most once.
        let current = reconcile(first, with: Inventory.apps())
        let changed = current.filter(\.needsCheck).map(\.app)
        guard !changed.isEmpty, !Task.isCancelled else { return current }
        let fresh = await lookup(changed, includeXcodePreviews: includeXcodePreviews)
        return reconcile(current.filter { !$0.needsCheck } + fresh, with: Inventory.apps())
    }

    /// Query only the installations selected locally by the caller. Other Xcode
    /// copies inform the single catalog check, but never become extra targets.
    public static func scan(_ selected: [LocalApp], in inventory: [LocalApp],
                            includeXcodePreviews: Bool = false) async -> [Finding] {
        let ids = Set(selected.map(\.id))
        let xcodes = selected.contains { $0.source == .xcode }
        let group = inventory.filter { ids.contains($0.id) || (xcodes && $0.source == .xcode) }
        let findings = await lookup(group, includeXcodePreviews: includeXcodePreviews)
        let current = Inventory.apps().filter { ids.contains($0.id) || (xcodes && $0.source == .xcode) }
        return selectedResults(selected, findings: findings, current: current)
    }

    static func selectedResults(_ selected: [LocalApp], findings: [Finding], current: [LocalApp]) -> [Finding] {
        let fresh = reconcile(findings, with: current)
        return selected.map { app in
            guard let item = fresh.first(where: { $0.id == app.id && $0.app.bundleID == app.bundleID }) else {
                return Finding(app: app, status: .failed("App moved or was replaced during the check"))
            }
            return item
        }
    }

    /// A user-initiated recheck does not reset the schedule or start a batch.
    public static func recheck(_ item: Finding, in previous: [Finding], includeXcodePreviews: Bool) async -> [Finding] {
        let apps = Inventory.apps()
        let group = apps.filter { item.app.source == .xcode ? $0.source == .xcode : $0.id == item.id && $0.bundleID == item.app.bundleID }
        let refreshed = await lookup(group, includeXcodePreviews: includeXcodePreviews)
        let paths = Set(group.map(\.id))
        let unaffected = previous.filter {
            !paths.contains($0.id) && !(item.app.source == .xcode && $0.app.source == .xcode)
        }
        return reconcile(unaffected + refreshed, with: Inventory.apps())
    }

    /// Disk-only refresh. Never reuse download or queue approvals for a changed bundle.
    public static func reconcile(_ previous: [Finding], with apps: [LocalApp]) -> [Finding] {
        let byPath = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let xcodesChanged = previous.filter { $0.app.source == .xcode }.map(\.app).sorted { $0.id < $1.id }
            != apps.filter { $0.source == .xcode }.sorted { $0.id < $1.id }
        return apps.map { app in
            let stale = Finding(app: app, status: .recheck("App changed since the last check"))
            if app.source == .xcode, xcodesChanged { return stale }
            guard let old = byPath[app.id] else {
                return Finding(app: app, status: .recheck("New app"))
            }
            if old.app == app { return old }
            guard app.bundleID == old.app.bundleID, app.source == old.app.source, app.cask == old.app.cask,
                  app.feed == old.app.feed, app.wrapped == old.app.wrapped,
                  let target = old.release, !target.intermediate, !target.usesBuildAsVersion,
                  let installed = Version(app.version), let wanted = Version(target.version) else { return stale }
            if installed == wanted, target.build == nil || app.build == target.build {
                return Finding(app: app, status: .current)
            }
            // A partial handoff is still useful if it has no installable payload.
            if target.file == nil, target.build == nil, installed < wanted,
               let before = Version(old.app.version), installed > before,
               app.source == .store || app.source == .catalog || app.source == .brew {
                return Finding(app: app, status: old.status)
            }
            return stale
        }
    }

    private static func lookup(_ apps: [LocalApp], includeXcodePreviews: Bool,
                               progress: @Sendable (Int, Int) async -> Void = { _, _ in }) async -> [Finding] {
        let storeGroups = storeBatches(apps)
        let xcodes = apps.filter { $0.source == .xcode }
        var batches = apps.filter { $0.source != .store && $0.source != .xcode }.map { [$0] } + storeGroups.batches
        if !xcodes.isEmpty { batches.append(xcodes) }
        var findings = storeGroups.unchecked
        await progress(findings.count, apps.count)
        await withTaskGroup(of: [Finding].self) { group in
            var iterator = batches.makeIterator()
            func next() {
                guard let batch = iterator.next(), let app = batch.first else { return }
                group.addTask {
                    do {
                        if app.source == .xcode { return await XcodeCatalog.findings(batch, previews: includeXcodePreviews) }
                        if app.source == .store { return try await store(batch) }
                        let status = try await check(app)
                        if case let .update(r) = status, r.file != nil, !Installer.canReplace(app) {
                            let manual = Release(version: r.version, build: r.build, notes: r.notes, file: nil,
                                                 manualReason: "Protected location. Use the app’s updater.",
                                                 usesBuildAsVersion: r.usesBuildAsVersion, intermediate: r.intermediate)
                            return [Finding(app: app, status: .update(manual))]
                        }
                        return [Finding(app: app, status: status)]
                    } catch {
                        let reason = (error as? Issue)?.errorDescription
                            ?? (error is CancellationError ? "Update check cancelled." : "Couldn’t read this update source")
                        return batch.map { Finding(app: $0, status: .failed(reason)) }
                    }
                }
            }
            for _ in 0..<6 { next() }
            while let batch = await group.next() {
                findings += batch
                await progress(findings.count, apps.count)
                next()
            }
        }
        return findings.sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
    }
}
