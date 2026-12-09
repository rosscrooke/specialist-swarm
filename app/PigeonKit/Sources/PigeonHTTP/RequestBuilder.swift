import Foundation
import PigeonCore

/// Builds the `URLRequest` of every endpoint of the FastAPI contract (plan Task 10).
struct RequestBuilder: Sendable {
    let baseURL: URL

    func url(_ path: [String], query: [URLQueryItem] = []) -> URL {
        var url = baseURL
        for component in path { url = url.appending(component: component) }
        if !query.isEmpty { url = url.appending(queryItems: query) }
        return url
    }

    func digestToday() -> URLRequest { get(["digest", "today"]) }

    func mails(flagged: Bool?, category: PigeonCore.Category?) -> URLRequest {
        var query: [URLQueryItem] = []
        if let flagged { query.append(URLQueryItem(name: "flagged", value: flagged ? "true" : "false")) }
        if let category { query.append(URLQueryItem(name: "category", value: category.rawValue)) }
        return get(["mails"], query: query)
    }

    func mail(id: String) -> URLRequest { get(["mails", id]) }

    func approvals() -> URLRequest { get(["approvals"]) }

    func resolveApproval(id: Int, approve: Bool) throws -> URLRequest {
        try post(["approvals", String(id)], body: ApproveIn(approve: approve))
    }

    func actions(limit: Int) -> URLRequest {
        get(["actions"], query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    func startRun(dryRun: Bool) throws -> URLRequest {
        var request = try post(["runs"], body: RunIn(dryRun: dryRun))
        request.timeoutInterval = HTTPConstants.runTimeout
        return request
    }

    func chat(mailID: String, message: String) throws -> URLRequest {
        var request = try post(["mails", mailID, "chat"], body: ChatIn(message: message))
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        request.timeoutInterval = HTTPConstants.chatTimeout
        return request
    }

    func ask(_ message: String, mailID: String?) throws -> URLRequest {
        var request = try post(["chat"], body: AskIn(message: message, mailID: mailID))
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        request.timeoutInterval = HTTPConstants.chatTimeout
        return request
    }

    func saveDraft(mailID: String, body: String) throws -> URLRequest {
        try post(["mails", mailID, "draft"], body: DraftIn(body: body))
    }

    func sendReply(mailID: String, body: String) throws -> URLRequest {
        try post(["mails", mailID, "send"], body: DraftIn(body: body))
    }

    private func get(_ path: [String], query: [URLQueryItem] = []) -> URLRequest {
        var request = URLRequest(url: url(path, query: query))
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func post<Body: Encodable>(_ path: [String], body: Body) throws -> URLRequest {
        var request = URLRequest(url: url(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try Wire.encode(body)
        return request
    }
}
