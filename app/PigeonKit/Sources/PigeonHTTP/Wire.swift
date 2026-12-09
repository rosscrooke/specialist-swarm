import Foundation
import PigeonCore

// Snake_case wire shapes of the FastAPI server (pydantic models of the V0 plan, Tasks 2, 8, 10)
// and their mapping to the PigeonCore models. Unknown extra fields (message_id_header,
// list_unsubscribe, signals, …) are ignored.

enum Wire {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            guard let date = WireDate.parse(string) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unparseable date: \(string)")
            }
            return date
        }
        return decoder
    }

    static func decodeDigest(_ data: Data) throws -> Digest { try decoder().decode(DigestDTO.self, from: data).model }
    static func decodeMails(_ data: Data) throws -> [Mail] { try decoder().decode([MailDTO].self, from: data).map(\.model) }
    static func decodeMail(_ data: Data) throws -> Mail { try decoder().decode(MailDTO.self, from: data).model }
    static func decodeApprovals(_ data: Data) throws -> [Approval] {
        try decoder().decode([ApprovalDTO].self, from: data).map(\.model)
    }
    static func decodeApproval(_ data: Data) throws -> Approval { try decoder().decode(ApprovalDTO.self, from: data).model }
    static func decodeActions(_ data: Data) throws -> [ActionRecord] {
        try decoder().decode([ActionDTO].self, from: data).enumerated().map { $1.model(index: $0) }
    }
    static func decodeRunSummary(_ data: Data) throws -> RunSummary {
        try decoder().decode(RunSummaryDTO.self, from: data).model
    }
    static func decodeDraftID(_ data: Data) throws -> String { try decoder().decode(DraftOut.self, from: data).draftID }
    static func decodeMessageID(_ data: Data) throws -> String { try decoder().decode(SentOut.self, from: data).messageID }

    static func encode<T: Encodable>(_ body: T) throws -> Data { try JSONEncoder().encode(body) }
}

// MARK: - Request bodies

struct ApproveIn: Encodable { let approve: Bool }
struct RunIn: Encodable {
    let dryRun: Bool
    enum CodingKeys: String, CodingKey { case dryRun = "dry_run" }
}
struct ChatIn: Encodable { let message: String }
struct AskIn: Encodable {
    let message: String
    let mailID: String?
    enum CodingKeys: String, CodingKey { case message, mailID = "mail_id" }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(message, forKey: .message)
        try c.encode(mailID, forKey: .mailID) // explicit null when general
    }
}
struct DraftIn: Encodable { let body: String }

// MARK: - Response DTOs

struct SentOut: Decodable {
    let messageID: String
    enum CodingKeys: String, CodingKey { case messageID = "message_id" }
}

struct DraftOut: Decodable {
    let draftID: String
    enum CodingKeys: String, CodingKey { case draftID = "draft_id" }
}

struct DigestDTO: Decodable {
    let runID: String
    let finishedAt: Date?
    let digest: String
    let flagged: [MailDTO]

    enum CodingKeys: String, CodingKey { case runID = "run_id", finishedAt = "finished_at", digest, flagged }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        runID = try c.decodeLossyString(.runID)
        finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt)
        digest = try c.decodeIfPresent(String.self, forKey: .digest) ?? ""
        flagged = try c.decodeIfPresent([MailDTO].self, forKey: .flagged) ?? []
    }

    var model: Digest { Digest(runID: runID, finishedAt: finishedAt, digest: digest, flagged: flagged.map(\.model)) }
}

struct MailDTO: Decodable {
    let model: Mail

    enum CodingKeys: String, CodingKey {
        case id, to, cc, subject, date, snippet, labels, body, decision
        case threadID = "thread_id", fromName = "from_name", fromAddr = "from_addr"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        model = Mail(
            id: id,
            threadID: try c.decodeIfPresent(String.self, forKey: .threadID) ?? id,
            fromName: try c.decodeIfPresent(String.self, forKey: .fromName) ?? "",
            fromAddr: try c.decodeIfPresent(String.self, forKey: .fromAddr) ?? "",
            to: try c.decodeIfPresent([String].self, forKey: .to) ?? [],
            cc: try c.decodeIfPresent([String].self, forKey: .cc) ?? [],
            subject: try c.decodeIfPresent(String.self, forKey: .subject) ?? "",
            date: try c.decode(Date.self, forKey: .date),
            snippet: try c.decodeIfPresent(String.self, forKey: .snippet) ?? "",
            labels: try c.decodeIfPresent([String].self, forKey: .labels) ?? [],
            body: try c.decodeIfPresent(String.self, forKey: .body),
            decision: try c.decodeIfPresent(DecisionDTO.self, forKey: .decision)?.model
        )
    }
}

struct DecisionDTO: Decodable {
    let model: Decision

    enum CodingKeys: String, CodingKey {
        case category, priority, summary
        case mailID = "mail_id", flagToday = "flag_today", needsReply = "needs_reply"
        case priorityReason = "priority_reason", triageAdConfidence = "triage_ad_confidence"
        case verifierAdConfidence = "verifier_ad_confidence", deleteCandidate = "delete_candidate"
        case deleteReason = "delete_reason"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawCategory = try c.decode(String.self, forKey: .category)
        model = Decision(
            mailID: try c.decode(String.self, forKey: .mailID),
            category: PigeonCore.Category(rawValue: rawCategory) ?? .other,
            priority: try c.decode(Int.self, forKey: .priority),
            flagToday: try c.decodeIfPresent(Bool.self, forKey: .flagToday) ?? false,
            needsReply: try c.decodeIfPresent(Bool.self, forKey: .needsReply) ?? false,
            priorityReason: try c.decodeIfPresent(String.self, forKey: .priorityReason) ?? "",
            summary: try c.decodeIfPresent(String.self, forKey: .summary) ?? "",
            triageAdConfidence: try c.decodeIfPresent(Double.self, forKey: .triageAdConfidence) ?? 0,
            verifierAdConfidence: try c.decodeIfPresent(Double.self, forKey: .verifierAdConfidence),
            deleteCandidate: try c.decodeIfPresent(Bool.self, forKey: .deleteCandidate) ?? false,
            deleteReason: try c.decodeIfPresent(String.self, forKey: .deleteReason)
        )
    }
}

struct ApprovalDTO: Decodable {
    let model: Approval

    enum CodingKeys: String, CodingKey {
        case id, kind, reasons, status
        case mailID = "mail_id", createdAt = "created_at", resolvedAt = "resolved_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = Approval(
            id: try c.decode(Int.self, forKey: .id),
            mailID: try c.decode(String.self, forKey: .mailID),
            kind: try c.decode(Approval.Kind.self, forKey: .kind),
            reasons: try c.decodeIfPresent([String].self, forKey: .reasons) ?? [],
            status: try c.decodeIfPresent(Approval.Status.self, forKey: .status) ?? .pending,
            createdAt: try c.decode(Date.self, forKey: .createdAt),
            resolvedAt: try c.decodeIfPresent(Date.self, forKey: .resolvedAt)
        )
    }
}

/// The plan leaves `ActionRecord`'s fields open: decode leniently.
struct ActionDTO: Decodable {
    let id: Int?
    let mailID: String?
    let action: String
    let status: ActionRecord.Status
    let detail: String
    let createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, action, status, detail, at, timestamp
        case mailID = "mail_id", createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try? c.decodeIfPresent(Int.self, forKey: .id)
        mailID = try c.decodeIfPresent(String.self, forKey: .mailID)
        action = try c.decode(String.self, forKey: .action)
        status = try c.decode(ActionRecord.Status.self, forKey: .status)
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
            ?? c.decodeIfPresent(Date.self, forKey: .at)
            ?? c.decodeIfPresent(Date.self, forKey: .timestamp)
    }

    func model(index: Int) -> ActionRecord {
        ActionRecord(id: id ?? index, mailID: mailID, action: action, status: status, detail: detail,
                     createdAt: createdAt ?? .distantPast)
    }
}

struct RunSummaryDTO: Decodable {
    let model: RunSummary

    enum CodingKeys: String, CodingKey {
        case processed, flagged, undecided, digest
        case runID = "run_id", autoUnsubscribed = "auto_unsubscribed", approvalsAdded = "approvals_added"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = RunSummary(
            runID: try c.decodeLossyString(.runID),
            processed: try c.decodeIfPresent(Int.self, forKey: .processed) ?? 0,
            flagged: try c.decodeIfPresent(Int.self, forKey: .flagged) ?? 0,
            autoUnsubscribed: try c.decodeIfPresent(Int.self, forKey: .autoUnsubscribed) ?? 0,
            approvalsAdded: try c.decodeIfPresent(Int.self, forKey: .approvalsAdded) ?? 0,
            undecided: try c.decodeIfPresent(Int.self, forKey: .undecided) ?? 0,
            digest: try c.decodeIfPresent(String.self, forKey: .digest) ?? ""
        )
    }
}

extension KeyedDecodingContainer {
    /// `run_id` is a `str` in the plan; accept an int too in case the store uses an autoincrement key.
    func decodeLossyString(_ key: Key) throws -> String {
        if let int = try? decode(Int.self, forKey: key) { return String(int) }
        return try decode(String.self, forKey: key)
    }
}
