import Foundation

/// Wire-level constants of the Claude Managed Agents API.
/// Source: anthropic Python SDK 2.18.0, `resources/beta/sessions/`.
enum APIConstants {
    static let anthropicVersion = "2023-06-01"
    static let betaHeader = "managed-agents-2026-04-01"

    static let sessionsPath = "v1/sessions"
    static func sessionPath(_ sessionID: String) -> String { "v1/sessions/\(sessionID)" }
    static func eventsPath(_ sessionID: String) -> String { "v1/sessions/\(sessionID)/events" }
    static func streamPath(_ sessionID: String) -> String { "v1/sessions/\(sessionID)/events/stream" }

    /// Idle timeout of the SSE connection (seconds between bytes); turns with sub-agents can be quiet for long.
    static let streamIdleTimeout: TimeInterval = 3600
    /// Safety cap when following `next_page` cursors.
    static let maxPages = 50
    /// Max bytes read from a failed streaming response to build the error message.
    static let maxErrorBodyBytes = 64 * 1024

    static let untitledConversation = "Untitled conversation"
    /// `to_agent_name` / `from_agent_name` are absent when the peer is the primary agent.
    static let primaryAgentName = "coordinator"

    /// Event types after which the stream of a turn is over.
    static let turnEndingEventTypes: Set<String> = [
        "session.status_idle",
        "session.status_terminated",
        "session.deleted",
    ]
}
