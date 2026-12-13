import Foundation

final class HTTPS: NSObject, URLSessionDownloadDelegate {
    static let maxArchiveSize: Int64 = 2_000_000_000
    private static let maxMetadataSize = 6_000_000
    private static let metadataSession = session(resourceTimeout: 35)
    private static let downloadSession = session(resourceTimeout: 600)
    private let limit: Int64

    private init(limit: Int64) { self.limit = limit }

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

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        URL.web(request.url?.absoluteString) == nil ? nil : request
    }

    static func metadata(_ url: URL) async throws -> Data {
        guard URL.web(url.absoluteString) != nil else { throw Issue("Unsupported update URL") }
        let (bytes, response) = try await metadataSession.bytes(from: url, delegate: HTTPS(limit: Int64(maxMetadataSize)))
        defer { bytes.task.cancel() }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Issue("Update service unavailable") }
        guard response.expectedContentLength <= maxMetadataSize else { throw Issue("Response too large") }
        var result = Data()
        for try await byte in bytes {
            guard result.count < maxMetadataSize else { throw Issue("Response too large") }
            result.append(byte)
        }
        return result
    }

    static func download(_ file: PackageFile) async throws -> (URL, URLResponse) {
        guard URL.web(file.url.absoluteString) != nil else { throw Issue("Unsupported download URL") }
        let limit = file.size ?? maxArchiveSize
        guard (1...maxArchiveSize).contains(limit) else { throw Issue("Unsupported download size") }
        let request = URLRequest(url: file.url, timeoutInterval: 100)
        do {
            return try await downloadSession.download(for: request, delegate: HTTPS(limit: limit))
        } catch let error as URLError where error.code == .cancelled && !Task.isCancelled {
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
        switch app.source {
        case .sparkle, .brew:
            if let url = app.feed {
                let status = try Sparkle.check(try await HTTPS.metadata(url), app: app)
                if app.source == .brew, case .update(let r) = status {
                    return .update(Release(version: r.version, build: r.build, notes: r.notes, file: nil,
                                           manualReason: "Managed by Homebrew"))
                }
                return status
            }
            fallthrough
        case .catalog:
            guard let token = app.cask ?? Catalog.entries[app.bundleID],
                  let url = URL.web("https://formulae.brew.sh/api/cask/\(token).json") else {
                return .managed("Check in the app")
            }
            return try Catalog.check(try await HTTPS.metadata(url), token: token, app: app)
        case .system: return .managed("Managed by Software Update")
        case .setapp: return .managed("Managed by Setapp")
        case .store: return .managed("Check in the App Store")
        case .other: return .managed("Check in the app")
        }
    }

    private static func store(_ apps: [LocalApp]) async throws -> [Finding] {
        let ids = apps.map(\.bundleID).joined(separator: ",")
        let country = Locale.current.region?.identifier ?? "US"
        let entity = apps.first?.wrapped == true ? "software" : "macSoftware"
        var parts = URLComponents(string: "https://itunes.apple.com/lookup")!
        parts.queryItems = [URLQueryItem(name: "bundleId", value: ids), URLQueryItem(name: "country", value: country),
                            URLQueryItem(name: "entity", value: entity), URLQueryItem(name: "limit", value: "100")]
        guard let url = parts.url else { throw Issue("Invalid App Store request") }
        let results = try JSONDecoder().decode(Store.Response.self, from: try await HTTPS.metadata(url)).results
        return apps.map { Finding(app: $0, status: Store.check(results, app: $0)) }
    }

    public static func scan(progress: @Sendable (Int, Int) async -> Void = { _, _ in }) async -> [Finding] {
        let apps = Inventory.apps()
        var batches = apps.filter { $0.source != .store }.map { [$0] }
        for wrapped in [true, false] {
            let group = apps.filter { $0.source == .store && $0.wrapped == wrapped }
            for start in stride(from: 0, to: group.count, by: 20) {
                batches.append(Array(group[start..<min(start + 20, group.count)]))
            }
        }
        await progress(0, apps.count)
        var findings: [Finding] = []
        await withTaskGroup(of: [Finding].self) { group in
            var iterator = batches.makeIterator()
            func next() {
                guard let batch = iterator.next(), let app = batch.first else { return }
                group.addTask {
                    do {
                        if app.source == .store { return try await store(batch) }
                        let status = try await check(app)
                        if case let .update(r) = status, r.file != nil, !Installer.canReplace(app) {
                            let manual = Release(version: r.version, build: r.build, notes: r.notes, file: nil,
                                                 manualReason: "Protected location. Use the app’s updater.")
                            return [Finding(app: app, status: .update(manual))]
                        }
                        return [Finding(app: app, status: status)]
                    } catch {
                        return batch.map { Finding(app: $0, status: .failed(error.localizedDescription)) }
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
