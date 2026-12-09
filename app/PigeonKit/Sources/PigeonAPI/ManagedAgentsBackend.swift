import Foundation
import PigeonCore

/// `AgentBackend` over the Claude Managed Agents REST API (beta `managed-agents-2026-04-01`), URLSession only.
/// One conversation = one session of the coordinator agent.
public final class ManagedAgentsBackend: AgentBackend {
    private let config: ManagedAgentsConfig
    private let urlSession: URLSession

    public init(config: ManagedAgentsConfig, urlSession: URLSession = .shared) {
        self.config = config
        self.urlSession = urlSession
    }

    // MARK: - AgentBackend

    /// `GET /v1/sessions?agent_id=<coordinator>`, newest first, all pages.
    public func listConversations() async throws -> [Conversation] {
        let sessions: [WireSession] = try await fetchAllPages(
            path: APIConstants.sessionsPath,
            query: [URLQueryItem(name: "agent_id", value: config.coordinatorID),
                    URLQueryItem(name: "order", value: "desc")])
        return sessions.map(\.conversation)
    }

    /// `POST /v1/sessions {agent, environment_id, title}`
    public func createConversation(title: String) async throws -> Conversation {
        let body = try JSONSerialization.data(withJSONObject: [
            "agent": config.coordinatorID,
            "environment_id": config.environmentID,
            "title": title,
        ])
        let request = makeRequest(method: "POST", path: APIConstants.sessionsPath, body: body)
        let data = try await perform(request)
        return try decode(WireSession.self, from: data).conversation
    }

    /// `DELETE /v1/sessions/{id}`
    public func deleteConversation(id: String) async throws {
        _ = try await perform(makeRequest(method: "DELETE", path: APIConstants.sessionPath(id)))
    }

    /// `GET /v1/sessions/{id}/events?order=asc`, all pages.
    public func history(conversationID: String) async throws -> [AgentEvent] {
        let events: [WireEvent] = try await fetchAllPages(
            path: APIConstants.eventsPath(conversationID),
            query: [URLQueryItem(name: "order", value: "asc")])
        return events.map(AgentEventMapper.event(from:))
    }

    /// Opens `GET /v1/sessions/{id}/events/stream` first, then `POST /v1/sessions/{id}/events` with the
    /// `user.message` (same order as run_deal_desk.py), and yields events until the session goes idle.
    public func send(_ text: String, conversationID: String) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { [self] in
                do {
                    try await streamTurn(text, conversationID: conversationID, continuation: continuation)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Streaming

    private func streamTurn(_ text: String, conversationID: String,
                            continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation) async throws {
        var streamRequest = makeRequest(method: "GET", path: APIConstants.streamPath(conversationID))
        streamRequest.setValue("text/event-stream", forHTTPHeaderField: "accept")
        streamRequest.timeoutInterval = APIConstants.streamIdleTimeout

        let (bytes, response) = try await urlSession.bytes(for: streamRequest)
        let dataTask = bytes.task
        try await withTaskCancellationHandler {
            try await checkStreamResponse(response, bytes: bytes)

            let body = try JSONSerialization.data(withJSONObject: [
                "events": [["type": "user.message", "content": [["type": "text", "text": text]]]],
            ])
            _ = try await perform(makeRequest(method: "POST", path: APIConstants.eventsPath(conversationID), body: body))

            var splitter = SSELineSplitter()
            var parser = SSEParser()
            for try await byte in bytes {
                guard let line = splitter.feed(byte), let message = parser.feed(line: line) else { continue }
                if try handle(message, continuation) { return }
            }
            if let line = splitter.flush(), let message = parser.feed(line: line), try handle(message, continuation) {
                return
            }
            if let message = parser.finish(), try handle(message, continuation) { return }
            continuation.finish()
        } onCancel: {
            dataTask.cancel()
        }
    }

    /// Yields the mapped event; returns `true` (and finishes the stream) once the turn is over.
    private func handle(_ message: SSEMessage,
                        _ continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation) throws -> Bool {
        guard let mapped = try AgentEventMapper.streamEvent(from: message) else { return false }
        continuation.yield(mapped.event)
        if mapped.endsTurn {
            continuation.finish()
            return true
        }
        return false
    }

    private func checkStreamResponse(_ response: URLResponse, bytes: URLSession.AsyncBytes) async throws {
        guard let http = response as? HTTPURLResponse else {
            throw ManagedAgentsError.invalidResponse("not an HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count >= APIConstants.maxErrorBodyBytes { break }
            }
            let detail = WireCoding.errorDetail(from: body)
            throw ManagedAgentsError.http(status: http.statusCode, type: detail.type, message: detail.message)
        }
    }

    // MARK: - HTTP

    private func makeRequest(method: String, path: String, query: [URLQueryItem] = [], body: Data? = nil) -> URLRequest {
        var url = config.baseURL.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(APIConstants.anthropicVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue(APIConstants.betaHeader, forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        return request
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ManagedAgentsError.invalidResponse("not an HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = WireCoding.errorDetail(from: data)
            throw ManagedAgentsError.http(status: http.statusCode, type: detail.type, message: detail.message)
        }
        return data
    }

    private func fetchAllPages<Item: Decodable & Sendable>(path: String, query: [URLQueryItem]) async throws -> [Item] {
        var items: [Item] = []
        var cursor: String?
        for _ in 0..<APIConstants.maxPages {
            var pageQuery = query
            if let cursor { pageQuery.append(URLQueryItem(name: "page", value: cursor)) }
            let data = try await perform(makeRequest(method: "GET", path: path, query: pageQuery))
            let page = try decode(WirePage<Item>.self, from: data)
            items.append(contentsOf: page.data)
            guard let next = page.nextPage, !next.isEmpty else { break }
            cursor = next
        }
        return items
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try WireCoding.decoder().decode(type, from: data)
        } catch {
            throw ManagedAgentsError.invalidResponse("\(T.self): \(error)")
        }
    }
}
