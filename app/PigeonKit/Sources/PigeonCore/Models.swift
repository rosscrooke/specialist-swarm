import Foundation

// Mirrors the back team's pydantic schema (pigeon/swarm/schema.py, pigeon/store.py)
// and the FastAPI contract in the V0 plan (Task 10). JSON keys are snake_case on the wire;
// PigeonHTTP does the mapping.

public enum Category: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case personal, work, transactional, notification, newsletter, ad, other
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .personal: "Personnel"
        case .work: "Travail"
        case .transactional: "Transactions"
        case .notification: "Notifications"
        case .newsletter: "Newsletters"
        case .ad: "Publicités"
        case .other: "Autres"
        }
    }

    public var symbol: String {
        switch self {
        case .personal: "person"
        case .work: "briefcase"
        case .transactional: "cart"
        case .notification: "bell"
        case .newsletter: "newspaper"
        case .ad: "megaphone"
        case .other: "tray"
        }
    }
}

public struct Decision: Codable, Hashable, Sendable {
    public var mailID: String
    public var category: Category
    /// 0–100
    public var priority: Int
    public var flagToday: Bool
    public var needsReply: Bool
    public var priorityReason: String
    public var summary: String
    /// 0–1
    public var triageAdConfidence: Double
    public var verifierAdConfidence: Double?
    public var deleteCandidate: Bool
    public var deleteReason: String?

    public init(mailID: String, category: Category, priority: Int, flagToday: Bool, needsReply: Bool,
                priorityReason: String, summary: String, triageAdConfidence: Double = 0,
                verifierAdConfidence: Double? = nil, deleteCandidate: Bool = false, deleteReason: String? = nil) {
        self.mailID = mailID; self.category = category; self.priority = priority; self.flagToday = flagToday
        self.needsReply = needsReply; self.priorityReason = priorityReason; self.summary = summary
        self.triageAdConfidence = triageAdConfidence; self.verifierAdConfidence = verifierAdConfidence
        self.deleteCandidate = deleteCandidate; self.deleteReason = deleteReason
    }
}

/// `MailOut` (list, no body) and `MailDetailOut` (with body) share this type.
public struct Mail: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var threadID: String
    public var fromName: String
    public var fromAddr: String
    public var to: [String]
    public var cc: [String]
    public var subject: String
    public var date: Date
    public var snippet: String
    public var labels: [String]
    /// nil in list responses.
    public var body: String?
    /// nil when the swarm left the mail undecided.
    public var decision: Decision?

    public init(id: String, threadID: String, fromName: String, fromAddr: String, to: [String] = [], cc: [String] = [],
                subject: String, date: Date, snippet: String, labels: [String] = [], body: String? = nil,
                decision: Decision? = nil) {
        self.id = id; self.threadID = threadID; self.fromName = fromName; self.fromAddr = fromAddr
        self.to = to; self.cc = cc; self.subject = subject; self.date = date; self.snippet = snippet
        self.labels = labels; self.body = body; self.decision = decision
    }

    public var displaySender: String { fromName.isEmpty ? fromAddr : fromName }
}

public struct Digest: Codable, Hashable, Sendable {
    public var runID: String
    public var finishedAt: Date?
    /// Markdown.
    public var digest: String
    public var flagged: [Mail]

    public init(runID: String, finishedAt: Date?, digest: String, flagged: [Mail]) {
        self.runID = runID; self.finishedAt = finishedAt; self.digest = digest; self.flagged = flagged
    }
}

public struct Approval: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case delete, unsubscribe }
    public enum Status: String, Codable, Sendable { case pending, approved, rejected, done, failed }

    public let id: Int
    public var mailID: String
    public var kind: Kind
    public var reasons: [String]
    public var status: Status
    public var createdAt: Date
    public var resolvedAt: Date?

    public init(id: Int, mailID: String, kind: Kind, reasons: [String], status: Status = .pending,
                createdAt: Date, resolvedAt: Date? = nil) {
        self.id = id; self.mailID = mailID; self.kind = kind; self.reasons = reasons
        self.status = status; self.createdAt = createdAt; self.resolvedAt = resolvedAt
    }
}

/// Row of `GET /actions` (action_log). Field names not yet fixed by the back team.
public struct ActionRecord: Identifiable, Codable, Hashable, Sendable {
    public enum Status: String, Codable, Sendable { case ok, failed, skipped }

    public let id: Int
    public var mailID: String?
    public var action: String
    public var status: Status
    public var detail: String
    public var createdAt: Date

    public init(id: Int, mailID: String?, action: String, status: Status, detail: String = "", createdAt: Date) {
        self.id = id; self.mailID = mailID; self.action = action; self.status = status
        self.detail = detail; self.createdAt = createdAt
    }
}

public struct RunSummary: Codable, Hashable, Sendable {
    public var runID: String
    public var processed: Int
    public var flagged: Int
    public var autoUnsubscribed: Int
    public var approvalsAdded: Int
    public var undecided: Int
    public var digest: String

    public init(runID: String, processed: Int, flagged: Int, autoUnsubscribed: Int, approvalsAdded: Int,
                undecided: Int, digest: String) {
        self.runID = runID; self.processed = processed; self.flagged = flagged
        self.autoUnsubscribed = autoUnsubscribed; self.approvalsAdded = approvalsAdded
        self.undecided = undecided; self.digest = digest
    }
}

/// One turn of the per-mail Reply Assistant chat.
public struct ChatTurn: Identifiable, Hashable, Sendable {
    public enum Role: Sendable, Hashable { case user, assistant }
    public let id: UUID
    public var role: Role
    public var text: String

    public init(id: UUID = UUID(), role: Role, text: String) {
        self.id = id; self.role = role; self.text = text
    }
}

/// Left-column entries, like Mail's mailboxes.
public enum Mailbox: Hashable, Sendable {
    case digest
    case flagged
    case needsReply
    case approvals
    case category(Category)
    case actions
}
