import Foundation
import Testing
import PigeonCore
@testable import PigeonHTTP

// MARK: - URLProtocol stub (no network). Each test gets its own host so suites can run in parallel.

struct RecordedRequest: Sendable {
    let method: String
    let url: URL
    let body: Data
}

enum StubReply: Sendable {
    case response(status: Int, contentType: String = "application/json", chunks: [Data])
    case failure(URLError.Code)

    static func json(_ body: String, status: Int = 200) -> StubReply {
        .response(status: status, chunks: [Data(body.utf8)])
    }
}

final class StubRegistry: @unchecked Sendable {
    static let shared = StubRegistry()
    private let lock = NSLock()
    private var handlers: [String: @Sendable (RecordedRequest) -> StubReply] = [:]
    private var recorded: [String: [RecordedRequest]] = [:]

    func register(host: String, handler: @escaping @Sendable (RecordedRequest) -> StubReply) {
        lock.withLock { handlers[host] = handler }
    }

    func handle(_ request: RecordedRequest) -> StubReply {
        lock.withLock {
            let host = request.url.host() ?? ""
            recorded[host, default: []].append(request)
            return handlers[host]?(request) ?? .json(#"{"detail": "no stub"}"#, status: 500)
        }
    }

    func requests(host: String) -> [RecordedRequest] { lock.withLock { recorded[host] ?? [] } }
}

final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let recorded = RecordedRequest(method: request.httpMethod ?? "GET", url: request.url!, body: Self.body(of: request))
        switch StubRegistry.shared.handle(recorded) {
        case .failure(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .response(let status, let contentType, let chunks):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": contentType])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for chunk in chunks { client?.urlProtocol(self, didLoad: chunk) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

struct Stub {
    let host = "stub-\(UUID().uuidString.lowercased()).test"
    let service: PigeonHTTPService
    var baseURL: URL { service.baseURL }

    init(_ handler: @escaping @Sendable (RecordedRequest) -> StubReply) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        service = PigeonHTTPService(baseURL: URL(string: "http://\(host):8000")!,
                                    session: URLSession(configuration: configuration))
        StubRegistry.shared.register(host: host, handler: handler)
    }

    var requests: [RecordedRequest] { StubRegistry.shared.requests(host: host) }

    func jsonBody(_ index: Int = 0) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: requests[index].body) as? NSDictionary)
    }
}

// MARK: - Tests

@Suite struct ServiceTests {
    @Test func digestToday() async throws {
        let stub = Stub { _ in .json(Fixtures.digest) }
        let digest = try #require(try await stub.service.digestToday())
        #expect(digest.flagged.count == 1)
        #expect(stub.requests.first?.method == "GET")
        #expect(stub.requests.first?.url.path() == "/digest/today")
    }

    @Test func digest404IsNil() async throws {
        let stub = Stub { _ in .json(#"{"detail": "No run yet"}"#, status: 404) }
        #expect(try await stub.service.digestToday() == nil)
    }

    @Test func mailsSendsQuery() async throws {
        let stub = Stub { _ in .json("[\(Fixtures.mailOut)]") }
        let mails = try await stub.service.mails(flagged: true, category: .work)
        #expect(mails.map(\.id) == ["18c1"])
        #expect(stub.requests.first?.url.query() == "flagged=true&category=work")
    }

    @Test func mail404Throws() async {
        let stub = Stub { _ in .json(#"{"detail": "Mail not found"}"#, status: 404) }
        await #expect(throws: PigeonHTTPError.status(code: 404, detail: "Mail not found")) {
            try await stub.service.mail(id: "nope")
        }
    }

    @Test func resolveApprovalPostsBody() async throws {
        let approval = #"{"id": 3, "mail_id": "18c2", "kind": "delete", "reasons": [], "status": "done", "created_at": "2026-12-09T07:05:00", "resolved_at": "2026-12-09T09:00:00.000001"}"#
        let stub = Stub { _ in .json(approval) }
        let result = try await stub.service.resolveApproval(id: 3, approve: true)
        #expect(result.status == .done)
        #expect(stub.requests.first?.method == "POST")
        #expect(stub.requests.first?.url.path() == "/approvals/3")
        #expect(try stub.jsonBody() == ["approve": true])
    }

    @Test func resolveApproval409() async {
        let stub = Stub { _ in .json(#"{"detail": "Approval is not pending"}"#, status: 409) }
        do {
            _ = try await stub.service.resolveApproval(id: 3, approve: false)
            Issue.record("expected an error")
        } catch let error as PigeonHTTPError {
            #expect(error.statusCode == 409)
            #expect(error.detail == "Approval is not pending")
        } catch {
            Issue.record("unexpected \(error)")
        }
    }

    @Test func actionsSendsLimit() async throws {
        let stub = Stub { _ in .json(Fixtures.actions) }
        #expect(try await stub.service.actions(limit: 25).count == 3)
        #expect(stub.requests.first?.url.query() == "limit=25")
    }

    @Test func startRunPostsDryRun() async throws {
        let stub = Stub { _ in .json(Fixtures.runSummary) }
        #expect(try await stub.service.startRun(dryRun: true).processed == 40)
        #expect(stub.requests.first?.url.path() == "/runs")
        #expect(try stub.jsonBody() == ["dry_run": true])
    }

    @Test func saveDraft() async throws {
        let stub = Stub { _ in .json(#"{"draft_id": "r-42"}"#) }
        #expect(try await stub.service.saveDraft(mailID: "18c1", body: "Merci !") == "r-42")
        #expect(stub.requests.first?.url.path() == "/mails/18c1/draft")
        #expect(try stub.jsonBody() == ["body": "Merci !"])
    }

    @Test func saveDraft502() async {
        let stub = Stub { _ in .json(#"{"detail": "Gmail draft creation failed"}"#, status: 502) }
        await #expect(throws: PigeonHTTPError.status(code: 502, detail: "Gmail draft creation failed")) {
            try await stub.service.saveDraft(mailID: "18c1", body: "x")
        }
    }

    @Test func askSendsMessageWithNullMailID() async throws {
        let stub = Stub { _ in .response(status: 200, contentType: "text/plain", chunks: [Data("Bonjour".utf8)]) }
        var text = ""
        for try await chunk in stub.service.ask("Résumé ?", mailID: nil) { text += chunk }
        #expect(text == "Bonjour")
        #expect(stub.requests.first?.url.path() == "/chat")
        let body = try #require(stub.requests.first).body
        #expect(String(decoding: body, as: UTF8.self).contains(#""mail_id":null"#))
    }

    @Test func sendReply() async throws {
        let stub = Stub { _ in .json(#"{"message_id": "m-9"}"#) }
        #expect(try await stub.service.sendReply(mailID: "18c1", body: "Merci !") == "m-9")
        #expect(stub.requests.first?.url.path() == "/mails/18c1/send")
        #expect(try stub.jsonBody() == ["body": "Merci !"])
    }

    @Test func sendReplyWithoutRouteSaysNotAvailable() async {
        let stub = Stub { _ in .json(#"{"detail": "Not Found"}"#, status: 404) }
        await #expect(throws: PigeonHTTPError.status(code: 404, detail: HTTPConstants.sendUnavailable)) {
            try await stub.service.sendReply(mailID: "18c1", body: "x")
        }
    }

    @Test func sendReplyUnknownMailKeepsServerDetail() async {
        let stub = Stub { _ in .json(#"{"detail": "Mail not found"}"#, status: 404) }
        await #expect(throws: PigeonHTTPError.status(code: 404, detail: "Mail not found")) {
            try await stub.service.sendReply(mailID: "18c1", body: "x")
        }
    }

    @Test func decodingErrorNamesEndpointAndField() async {
        let stub = Stub { _ in .json(#"[{"id": "1"}]"#) }
        do {
            _ = try await stub.service.mails(flagged: nil, category: nil)
            Issue.record("expected an error")
        } catch let PigeonHTTPError.decoding(endpoint, message) {
            #expect(endpoint == "GET /mails")
            #expect(message.contains("date"))
        } catch {
            Issue.record("unexpected \(error)")
        }
    }

    @Test func connectionRefused() async {
        let stub = Stub { _ in .failure(.cannotConnectToHost) }
        await #expect(throws: PigeonHTTPError.unreachable(baseURL: stub.baseURL)) {
            try await stub.service.approvals()
        }
    }
}

@Suite struct ChatStreamTests {
    @Test func streamsChunksAndJoinsSplitCharacter() async throws {
        let bytes = Array("Bonjour,\n\nvoici une réponse.\n<draft>Merci</draft>".utf8)
        let split = bytes.firstIndex(of: 0xC3)! + 1 // inside "é"
        let stub = Stub { _ in
            .response(status: 200, contentType: "text/plain; charset=utf-8",
                      chunks: [Data(bytes[..<split]), Data(bytes[split...])])
        }
        var chunks: [String] = []
        for try await chunk in stub.service.chat(mailID: "18c1", message: "Propose une réponse") { chunks.append(chunk) }
        #expect(chunks.joined() == "Bonjour,\n\nvoici une réponse.\n<draft>Merci</draft>")
        #expect(!chunks.joined().contains("\u{FFFD}"))
        #expect(stub.requests.first?.url.path() == "/mails/18c1/chat")
        #expect(try stub.jsonBody() == ["message": "Propose une réponse"])
    }

    @Test func httpErrorFinishesStreamWithDetail() async {
        let stub = Stub { _ in .json(#"{"detail": "Mail not found"}"#, status: 404) }
        await #expect(throws: PigeonHTTPError.status(code: 404, detail: "Mail not found")) {
            for try await _ in stub.service.chat(mailID: "x", message: "hi") {}
        }
    }

    @Test func unreachableFinishesStream() async {
        let stub = Stub { _ in .failure(.cannotConnectToHost) }
        await #expect(throws: PigeonHTTPError.unreachable(baseURL: stub.baseURL)) {
            for try await _ in stub.service.chat(mailID: "x", message: "hi") {}
        }
    }
}
