import Foundation

/// Only for idempotent update checks. A retry starts a fresh, size-limited
/// request. Downloads, signature checks and installation never enter this loop.
enum MetadataRetry {
    struct HTTPFailure: Error {
        let code: Int
        let retryAfter: String?

        init(_ response: HTTPURLResponse) {
            code = response.statusCode
            retryAfter = response.value(forHTTPHeaderField: "Retry-After")
        }

        var message: String {
            switch code {
            case 401, 403: "Access to the update service was denied (HTTP \(code))."
            case 404, 410: "Update feed not found (HTTP \(code)). Check in the app."
            case 408, 504: "The update service timed out (HTTP \(code)). Try again later."
            case 429: "Too many checks (HTTP 429). Try again later."
            case 500...599: "Update service unavailable (HTTP \(code)). Try again later."
            default: "The update service returned HTTP \(code)."
            }
        }

        // Never retry earlier than requested. Defer long or unrecognized
        // Retry-After values to a later check instead of holding up this scan.
        func delay(now: Date) -> TimeInterval? {
            guard [408, 429, 500, 502, 503, 504].contains(code) else { return nil }
            guard let retryAfter else { return code == 429 ? nil : 0 }
            let value = retryAfter.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, value.utf8.count <= 64 else { return nil }
            let seconds: TimeInterval
            if value.utf8.allSatisfy({ (48...57).contains($0) }) {
                guard let n = UInt(value) else { return nil }
                seconds = TimeInterval(n)
            } else {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
                guard let date = formatter.date(from: value) else { return nil }
                seconds = max(0, date.timeIntervalSince(now))
            }
            return seconds <= 5 ? seconds : nil
        }
    }

    private static func retryDelay(_ error: Error, attempt: Int) -> Duration? {
        let minimum: TimeInterval
        if let failure = error as? HTTPFailure {
            guard let delay = failure.delay(now: Date()) else { return nil }
            minimum = delay
        } else if let url = error as? URLError {
            switch url.code {
            case .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                minimum = 0
            default: return nil
            }
        } else { return nil }
        // Spread simultaneous failures across different retry slots.
        let backoff = (attempt == 0 ? 0.5 : 1.5) + Double.random(in: 0...0.25)
        return .seconds(max(minimum, backoff))
    }

    // A Foundation error may contain a feed URL, credentials or a local path.
    static func message(_ error: URLError) -> String {
        switch error.code {
        case .notConnectedToInternet: "You’re offline. Reconnect and check again."
        case .cannotFindHost, .dnsLookupFailed: "Couldn’t find the update server (DNS)."
        case .cannotConnectToHost: "Couldn’t connect to the update server."
        case .networkConnectionLost: "Connection lost during the update check."
        case .timedOut: "The update check timed out. Try again later."
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
             .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection:
            "Couldn’t establish a secure connection to the update server."
        case .httpTooManyRedirects, .redirectToNonExistentLocation: "The update server sent an invalid redirect."
        case .dataNotAllowed, .internationalRoamingOff: "Network access is restricted."
        case .cancelled: "Update check cancelled."
        default: "Update check failed (network error \(error.errorCode))."
        }
    }

    /// All attempts share the original metadata time budget, even when a
    /// connection stalls mid-response. Cancellation also interrupts backoff.
    static func fetch(timeout: Duration = .seconds(35),
                      sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                      request: @escaping @Sendable () async throws -> Data) async throws -> Data {
        try Task.checkCancellation()
        do {
            return try await withThrowingTaskGroup(of: Data.self) { group in
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw URLError(.timedOut)
                }
                group.addTask {
                    var attempt = 0
                    while true {
                        try Task.checkCancellation()
                        do {
                            let value = try await request()
                            try Task.checkCancellation()
                            return value
                        } catch {
                            try Task.checkCancellation()
                            guard attempt < 2, let delay = retryDelay(error, attempt: attempt) else { throw error }
                            attempt += 1
                            try await sleep(delay)
                        }
                    }
                }
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw CancellationError() }
                return result
            }
        } catch {
            try Task.checkCancellation()
            if let failure = error as? HTTPFailure { throw Issue(failure.message) }
            if let url = error as? URLError { throw Issue(message(url)) }
            throw error
        }
    }
}
