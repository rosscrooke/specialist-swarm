import Foundation

/// One conversation = one Managed Agents session against the coordinator.
public struct Conversation: Identifiable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String, title: String, createdAt: Date, updatedAt: Date) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum ChatRole: String, Sendable, Hashable {
    case user, agent, system
}

public struct ChatMessage: Identifiable, Hashable, Sendable {
    public let id: String
    public var role: ChatRole
    public var text: String
    public var createdAt: Date

    public init(id: String = UUID().uuidString, role: ChatRole, text: String, createdAt: Date = .now) {
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
    }
}

/// Normalised view of the Managed Agents event stream (see run_deal_desk.py).
public enum AgentEvent: Sendable, Hashable {
    /// `user.message` echoed back in history.
    case userMessage(id: String, text: String)
    /// `agent.message` text block. Streamed chunks share no id; append them.
    case agentText(id: String, text: String)
    /// `agent.tool_use`
    case toolUse(name: String)
    /// `session.thread_created` — a specialist sub-agent spawned.
    case threadCreated(agentName: String)
    /// `agent.thread_message_sent` — coordinator delegates to a specialist.
    case delegated(toAgent: String)
    /// `agent.thread_message_received` — a specialist replied.
    case replied(fromAgent: String)
    /// `session.status_running`
    case running
    /// `session.status_idle` — the turn is over.
    case idle
    /// `session.error` — the session hit a problem (overload, rate limit, billing…).
    case error(message: String)
    /// Any other event type, kept for debugging.
    case other(type: String)
}

// MARK: - Mail triage (contract with the back team, see app/CONTRACT.md)

public enum TriageAction: String, Codable, Sendable, CaseIterable, Hashable {
    case reply        // needs an answer
    case review       // a human must read it
    case archive      // informational, keep
    case delete       // spam / noise
    case other
}

public enum Priority: Int, Codable, Sendable, CaseIterable, Comparable, Hashable {
    case low = 0, normal = 1, high = 2, urgent = 3
    public static func < (a: Priority, b: Priority) -> Bool { a.rawValue < b.rawValue }
}

public struct MailItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var from: String
    public var subject: String
    public var receivedAt: Date?
    public var snippet: String?
    public var action: TriageAction
    public var priority: Priority
    public var reason: String?
    public var draftReply: String?

    public init(id: String, from: String, subject: String, receivedAt: Date? = nil, snippet: String? = nil,
                action: TriageAction, priority: Priority, reason: String? = nil, draftReply: String? = nil) {
        self.id = id; self.from = from; self.subject = subject; self.receivedAt = receivedAt
        self.snippet = snippet; self.action = action; self.priority = priority
        self.reason = reason; self.draftReply = draftReply
    }
}

public enum SummaryPeriod: String, CaseIterable, Identifiable, Sendable {
    case daily, weekly, monthly
    public var id: String { rawValue }
}

/// What the right-hand viewer shows.
public enum InspectorContent: Hashable, Sendable {
    case mailList([MailItem])
    case mail(MailItem)
    case markdown(title: String, body: String)
}
