import Foundation
import Testing
@testable import HootUpKit

private let payload = Data("complete response".utf8)

private func response(_ code: Int, after: String? = nil) -> MetadataRetry.HTTPFailure {
    let url = URL(string: "https://example.org/updates?key=private-test-value")!
    return MetadataRetry.HTTPFailure(HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/2",
                                                      headerFields: after.map { ["Retry-After": $0] })!)
}

private actor Requests {
    private var failures: [any Error]
    private(set) var calls = 0
    private(set) var delays: [Duration] = []

    init(_ failures: [any Error] = []) { self.failures = failures }

    func next() throws -> Data {
        calls += 1
        if !failures.isEmpty { throw failures.removeFirst() }
        return payload
    }
    func pause(_ delay: Duration) { delays.append(delay) }

    func run() async throws -> Data {
        try await MetadataRetry.fetch(sleep: { await self.pause($0) }, request: { try await self.next() })
    }

    func issue() async -> String {
        do {
            _ = try await run()
            Testing.Issue.record("Expected the check to fail")
        } catch let error as HootUpKit.Issue {
            return error.localizedDescription
        } catch {
            Testing.Issue.record("Expected a safe, displayable issue")
        }
        return ""
    }
}

@Test func metadataNoRetryOnSuccess() async throws {
    let calls = Requests()
    let data = try await calls.run()
    #expect(data == payload)
    #expect(await calls.calls == 1)
    #expect(await calls.delays.isEmpty)
}

@Test func metadataRecoversAfterTwoTransientErrors() async throws {
    let script = Requests([URLError(.cannotFindHost), URLError(.networkConnectionLost)])
    let data = try await script.run()
    let pauses = await script.delays
    #expect(data == payload)
    #expect(await script.calls == 3)
    try #require(pauses.count == 2)
    #expect(pauses[0] >= .milliseconds(500) && pauses[1] > pauses[0])
    #expect(pauses[1] <= .seconds(2))
}

@Test func metadataStopsAfterThreeAttemptsAndReportsTheLastError() async {
    let script = Requests([URLError(.cannotConnectToHost), response(502), URLError(.timedOut)])
    #expect(await script.issue().contains("timed out"))
    #expect(await script.calls == 3)
    #expect(await script.delays.count == 2)
}

@Test func metadataNeverRepeatsAPermanentFailure() async {
    for (error, reason) in [(URLError.Code.notConnectedToInternet, "offline"),
                            (.serverCertificateUntrusted, "secure"), (.secureConnectionFailed, "secure"),
                            (.cancelled, "cancelled"), (.dataNotAllowed, "restricted"),
                            (.httpTooManyRedirects, "redirect"), (.badServerResponse, "-1011")] {
        let secret = "https://example.org/a?token=private-test-value"
        let script = Requests([URLError(error, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: secret)!,
                                                         NSLocalizedDescriptionKey: secret])])
        let message = await script.issue()
        #expect(await script.calls == 1)
        #expect(message.contains(reason))
        #expect(!message.contains("private-test-value") && !message.contains("example.org"))
    }
    for code in [301, 401, 403, 404, 410, 429, 501] {
        let script = Requests([response(code)])
        let message = await script.issue()
        #expect(message.contains("HTTP \(code)") && !message.contains("private-test-value"))
        #expect(await script.calls == 1)
    }
    let script = Requests([HootUpKit.Issue("Response too large")])
    #expect(await script.issue() == "Response too large")
    #expect(await script.calls == 1)
}

@Test func metadataRetriesBusyServersAndHonorsRetryAfter() async throws {
    for code in [408, 500, 502, 503, 504] {
        let script = Requests([response(code)])
        let data = try await script.run()
        #expect(data == payload)
        #expect(await script.calls == 2)
    }
    let throttled = Requests([response(429, after: "3")])
    _ = try await throttled.run()
    #expect(await throttled.delays == [.seconds(3)])
    for header in ["60", "-1", "not a date", "123456789012345678901234567890"] {
        let blocked = Requests([response(503, after: header)])
        #expect(await blocked.issue().contains("HTTP 503"))
        #expect(await blocked.calls == 1)
    }
    let date = response(503, after: "Thu, 01 Jan 1970 00:00:10 GMT")
    #expect(date.delay(now: Date(timeIntervalSince1970: 6)) == 4)
    #expect(date.delay(now: Date(timeIntervalSince1970: 0)) == nil)
}

@Test func metadataDoesNotRetryOrExposeTheURLAfterTLSFailure() async {
    let script = Requests([URLError(.dnsLookupFailed), URLError(.serverCertificateHasBadDate)])
    #expect(await script.issue().contains("secure connection"))
    #expect(await script.calls == 2)
    #expect(await script.delays.count == 1)
}

@Test func metadataCancellationInterruptsRetrySleep() async {
    let script = Requests([URLError(.timedOut)])
    let (pauses, signal) = AsyncStream<Void>.makeStream()
    let job = Task {
        defer { signal.finish() }
        return try await MetadataRetry.fetch(sleep: { _ in
            signal.yield()
            try await Task.sleep(for: .seconds(10))
        }, request: { try await script.next() })
    }
    for await _ in pauses { job.cancel(); break }
    do {
        _ = try await job.value
        Testing.Issue.record("A cancelled check must not return an update")
    } catch {
        #expect(error is CancellationError)
    }
    #expect(await script.calls == 1)
}

@Test func metadataTimeoutIsSharedAcrossRetries() async {
    let script = Requests([URLError(.networkConnectionLost)])
    do {
        _ = try await MetadataRetry.fetch(timeout: .milliseconds(400), sleep: { _ in
            try await Task.sleep(for: .seconds(5))
        }, request: { try await script.next() })
        Testing.Issue.record("The time budget must also cover backoff")
    } catch {
        #expect((error as? HootUpKit.Issue)?.errorDescription?.contains("timed out") == true)
    }
    #expect(await script.calls == 1)
}
