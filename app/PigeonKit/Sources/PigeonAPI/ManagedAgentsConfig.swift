import Foundation

public struct ManagedAgentsConfig: Sendable {
    public var apiKey: String
    /// Agent ID of the coordinator (`.coordinator_id`).
    public var coordinatorID: String
    /// Environment ID (`.environment_id`).
    public var environmentID: String
    public var baseURL: URL

    public init(apiKey: String, coordinatorID: String, environmentID: String,
                baseURL: URL = URL(string: "https://api.anthropic.com")!) {
        self.apiKey = apiKey
        self.coordinatorID = coordinatorID
        self.environmentID = environmentID
        self.baseURL = baseURL
    }
}

public enum ManagedAgentsError: Error, Sendable, Equatable, LocalizedError {
    /// Non-2xx HTTP response. `type`/`message` come from the `{"type":"error","error":{...}}` body when present,
    /// otherwise `message` is the raw body.
    case http(status: Int, type: String?, message: String)
    /// `event: error` received on the SSE stream.
    case stream(type: String?, message: String)
    /// The response was not HTTP or could not be decoded.
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case let .http(status, type, message):
            "Managed Agents API error \(status)\(type.map { " (\($0))" } ?? ""): \(message)"
        case let .stream(type, message):
            "Managed Agents stream error\(type.map { " (\($0))" } ?? ""): \(message)"
        case let .invalidResponse(detail):
            "Invalid Managed Agents response: \(detail)"
        }
    }
}
