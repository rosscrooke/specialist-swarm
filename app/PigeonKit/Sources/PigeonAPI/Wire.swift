import Foundation
import PigeonCore

// JSON shapes of the Managed Agents API, reduced to the fields Pigeon reads.
// Source: anthropic Python SDK 2.18.0, `types/beta/sessions/beta_managed_agents_*.py`.

struct WirePage<Item: Decodable & Sendable>: Decodable, Sendable {
    let data: [Item]
    let nextPage: String?

    enum CodingKeys: String, CodingKey {
        case data
        case nextPage = "next_page"
    }
}

struct WireSession: Decodable, Sendable {
    let id: String
    let title: String?
    let createdAt: Date
    let updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id, title
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    var conversation: Conversation {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Conversation(id: id, title: trimmed.isEmpty ? APIConstants.untitledConversation : trimmed,
                            createdAt: createdAt, updatedAt: updatedAt)
    }
}

struct WireContentBlock: Decodable, Sendable {
    let type: String
    let text: String?
}

struct WireEvent: Decodable, Sendable {
    let type: String
    let id: String?
    let content: [WireContentBlock]?
    let name: String?
    let agentName: String?
    let toAgentName: String?
    let fromAgentName: String?
    let errorMessage: String?

    enum CodingKeys: String, CodingKey {
        case type, id, content, name
        case agentName = "agent_name"
        case toAgentName = "to_agent_name"
        case fromAgentName = "from_agent_name"
        case error
    }

    private struct ErrorObject: Decodable { let message: String? }

    init(type: String, id: String? = nil, content: [WireContentBlock]? = nil, name: String? = nil,
         agentName: String? = nil, toAgentName: String? = nil, fromAgentName: String? = nil) {
        self.type = type; self.id = id; self.content = content; self.name = name
        self.agentName = agentName; self.toAgentName = toAgentName; self.fromAgentName = fromAgentName
        self.errorMessage = nil
    }

    /// Lenient: only `type` is required, so one unexpected field shape never fails a whole history page.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decode(String.self, forKey: .type)
        id = try? c.decodeIfPresent(String.self, forKey: .id)
        content = try? c.decodeIfPresent([WireContentBlock].self, forKey: .content)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        agentName = try? c.decodeIfPresent(String.self, forKey: .agentName)
        toAgentName = try? c.decodeIfPresent(String.self, forKey: .toAgentName)
        fromAgentName = try? c.decodeIfPresent(String.self, forKey: .fromAgentName)
        errorMessage = (try? c.decodeIfPresent(ErrorObject.self, forKey: .error))?.message
    }

    var text: String {
        (content ?? []).filter { $0.type == "text" }.compactMap(\.text).joined()
    }
}

/// `{"type":"error","error":{"type":"...","message":"..."}}`
struct WireErrorEnvelope: Decodable, Sendable {
    struct Detail: Decodable, Sendable {
        let type: String?
        let message: String?
    }
    let error: Detail
}

enum WireCoding {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = parseRFC3339(raw) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an RFC 3339 date: \(raw)")
            }
            return date
        }
        return decoder
    }

    /// RFC 3339 with or without fractional seconds (any number of digits).
    static func parseRFC3339(_ raw: String) -> Date? {
        if let date = try? Date(raw, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            return date
        }
        if let date = try? Date(raw, strategy: Date.ISO8601FormatStyle()) {
            return date
        }
        // Fractions longer than milliseconds: keep 3 digits and retry.
        guard let dot = raw.firstIndex(of: "."),
              let end = raw[dot...].firstIndex(where: { !$0.isNumber && $0 != "." }) else { return nil }
        let digits = raw[raw.index(after: dot)..<end].prefix(3)
        let normalized = raw[..<dot] + "." + digits.padding(toLength: 3, withPad: "0", startingAt: 0) + raw[end...]
        return try? Date(String(normalized), strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    /// Human-readable message from an error body, falling back to the raw body.
    static func errorDetail(from body: Data) -> (type: String?, message: String) {
        if let envelope = try? JSONDecoder().decode(WireErrorEnvelope.self, from: body) {
            return (envelope.error.type, envelope.error.message ?? String(decoding: body, as: UTF8.self))
        }
        return (nil, String(decoding: body, as: UTF8.self))
    }
}

/// Pure mapping from Managed Agents event JSON to `AgentEvent`.
enum AgentEventMapper {
    static func event(fromJSON data: Data) throws -> AgentEvent {
        event(from: try WireCoding.decoder().decode(WireEvent.self, from: data))
    }

    static func event(from wire: WireEvent) -> AgentEvent {
        switch wire.type {
        case "user.message":
            .userMessage(id: wire.id ?? UUID().uuidString, text: wire.text)
        case "agent.message":
            .agentText(id: wire.id ?? UUID().uuidString, text: wire.text)
        case "agent.tool_use", "agent.mcp_tool_use", "agent.custom_tool_use":
            .toolUse(name: wire.name ?? wire.type)
        case "session.thread_created":
            .threadCreated(agentName: wire.agentName ?? APIConstants.primaryAgentName)
        case "agent.thread_message_sent":
            .delegated(toAgent: wire.toAgentName ?? APIConstants.primaryAgentName)
        case "agent.thread_message_received":
            .replied(fromAgent: wire.fromAgentName ?? APIConstants.primaryAgentName)
        case "session.status_running":
            .running
        case "session.status_idle":
            .idle
        case "session.error":
            .error(message: wire.errorMessage ?? wire.type)
        default:
            .other(type: wire.type)
        }
    }

    /// Maps one SSE message of `/events/stream`. `nil` = nothing to yield (`ping`, empty data).
    /// Throws `ManagedAgentsError.stream` on `event: error`, as the SDK's `Stream` does.
    static func streamEvent(from message: SSEMessage) throws -> (event: AgentEvent, endsTurn: Bool)? {
        if message.event == "ping" { return nil }
        if message.event == "error" {
            let detail = WireCoding.errorDetail(from: Data(message.data.utf8))
            throw ManagedAgentsError.stream(type: detail.type, message: detail.message)
        }
        guard !message.data.isEmpty else { return nil }
        let wire: WireEvent
        do {
            wire = try WireCoding.decoder().decode(WireEvent.self, from: Data(message.data.utf8))
        } catch {
            throw ManagedAgentsError.invalidResponse("undecodable stream event: \(message.data.prefix(200))")
        }
        return (event(from: wire), APIConstants.turnEndingEventTypes.contains(wire.type))
    }
}
