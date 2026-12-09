import Foundation
import PigeonCore

/// `PigeonService` backed by the back team's FastAPI server (`uv run pigeon serve`).
public final class PigeonHTTPService: PigeonService {
    public let baseURL: URL
    private let session: URLSession
    private let requests: RequestBuilder

    public init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
        self.requests = RequestBuilder(baseURL: baseURL)
    }

    public func digestToday() async throws -> Digest? {
        do {
            return try await send(requests.digestToday(), endpoint: "GET /digest/today", decode: Wire.decodeDigest)
        } catch PigeonHTTPError.status(code: 404, _) {
            return nil
        }
    }

    public func mails(flagged: Bool?, category: PigeonCore.Category?) async throws -> [Mail] {
        try await send(requests.mails(flagged: flagged, category: category), endpoint: "GET /mails",
                       decode: Wire.decodeMails)
    }

    public func mail(id: String) async throws -> Mail {
        try await send(requests.mail(id: id), endpoint: "GET /mails/{id}", decode: Wire.decodeMail)
    }

    public func approvals() async throws -> [Approval] {
        try await send(requests.approvals(), endpoint: "GET /approvals", decode: Wire.decodeApprovals)
    }

    public func resolveApproval(id: Int, approve: Bool) async throws -> Approval {
        try await send(requests.resolveApproval(id: id, approve: approve), endpoint: "POST /approvals/{id}",
                       decode: Wire.decodeApproval)
    }

    public func actions(limit: Int) async throws -> [ActionRecord] {
        try await send(requests.actions(limit: limit), endpoint: "GET /actions", decode: Wire.decodeActions)
    }

    public func startRun(dryRun: Bool) async throws -> RunSummary {
        try await send(requests.startRun(dryRun: dryRun), endpoint: "POST /runs", decode: Wire.decodeRunSummary)
    }

    public func saveDraft(mailID: String, body: String) async throws -> String {
        try await send(requests.saveDraft(mailID: mailID, body: body), endpoint: "POST /mails/{id}/draft",
                       decode: Wire.decodeDraftID)
    }

    /// `POST /mails/{id}/send`. A server without the route answers 404 "Not Found" or 405:
    /// reported as "not available yet" rather than "mail not found".
    public func sendReply(mailID: String, body: String) async throws -> String {
        do {
            return try await send(requests.sendReply(mailID: mailID, body: body), endpoint: "POST /mails/{id}/send",
                                  decode: Wire.decodeMessageID)
        } catch let error as PigeonHTTPError {
            if case let .status(code, detail) = error, code == 405 || (code == 404 && detail == "Not Found") {
                throw PigeonHTTPError.status(code: code, detail: HTTPConstants.sendUnavailable)
            }
            throw error
        }
    }

    /// Streams the `text/plain` body chunk by chunk as the server flushes it. Uses a task delegate
    /// rather than `bytes(for:)`, whose byte-by-byte iteration hides chunk boundaries.
    /// Cancelling the consumer (stream termination) cancels the request.
    public func chat(mailID: String, message: String) -> AsyncThrowingStream<String, Error> {
        stream { try $0.chat(mailID: mailID, message: message) }
    }

    /// `POST /chat` `{message, mail_id}`: general assistant (not in the V0 plan, see app/CONTRACT.md).
    public func ask(_ message: String, mailID: String?) -> AsyncThrowingStream<String, Error> {
        stream { try $0.ask(message, mailID: mailID) }
    }

    private func stream(_ build: @escaping @Sendable (RequestBuilder) throws -> URLRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let request: URLRequest
            do {
                request = try build(requests)
            } catch {
                continuation.finish(throwing: error)
                return
            }
            let task = session.dataTask(with: request)
            task.delegate = ChatStreamDelegate(continuation: continuation, baseURL: baseURL)
            continuation.onTermination = { _ in task.cancel() }
            task.resume()
        }
    }

    // MARK: - Transport

    private func send<T>(_ request: @autoclosure () throws -> URLRequest, endpoint: String,
                         decode: (Data) throws -> T) async throws -> T {
        let request = try request()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw PigeonHTTPError.mapTransport(error, baseURL: baseURL)
        }
        guard let http = response as? HTTPURLResponse else { throw PigeonHTTPError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw PigeonHTTPError.fromStatus(http.statusCode, body: data)
        }
        do {
            return try decode(data)
        } catch {
            throw PigeonHTTPError.decoding(endpoint: endpoint, message: Self.describe(error))
        }
    }

    static func describe(_ error: Error) -> String {
        guard let error = error as? DecodingError else { return error.localizedDescription }
        let (context, what): (DecodingError.Context, String) = switch error {
        case .keyNotFound(let key, let context): (context, "clé manquante « \(key.stringValue) »")
        case .typeMismatch(_, let context): (context, "type inattendu")
        case .valueNotFound(_, let context): (context, "valeur nulle")
        case .dataCorrupted(let context): (context, context.debugDescription)
        @unknown default: (DecodingError.Context(codingPath: [], debugDescription: ""), "\(error)")
        }
        let path = context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        return path.isEmpty ? what : "\(what) à \(path)"
    }
}

/// Feeds the chat response into the stream: decoded text on 2xx, `PigeonHTTPError` otherwise.
/// Callbacks are serialized on the session's delegate queue; the lock keeps the state safe anyway.
private final class ChatStreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let continuation: AsyncThrowingStream<String, Error>.Continuation
    private let baseURL: URL
    private let lock = NSLock()
    private var decoder = UTF8ChunkDecoder()
    private var errorBody = Data()

    init(continuation: AsyncThrowingStream<String, Error>.Continuation, baseURL: URL) {
        self.continuation = continuation
        self.baseURL = baseURL
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.withLock {
            if Self.isSuccess(dataTask.response) {
                let text = decoder.decode(data)
                if !text.isEmpty { continuation.yield(text) }
            } else {
                errorBody.append(data)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.withLock {
            if let error {
                continuation.finish(throwing: PigeonHTTPError.mapTransport(error, baseURL: baseURL))
            } else if let http = task.response as? HTTPURLResponse, !Self.isSuccess(http) {
                continuation.finish(throwing: PigeonHTTPError.fromStatus(http.statusCode, body: errorBody))
            } else if task.response is HTTPURLResponse {
                let rest = decoder.finish()
                if !rest.isEmpty { continuation.yield(rest) }
                continuation.finish()
            } else {
                continuation.finish(throwing: PigeonHTTPError.invalidResponse)
            }
        }
    }

    private static func isSuccess(_ response: URLResponse?) -> Bool {
        guard let http = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }
}
