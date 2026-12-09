import Foundation

/// The only seam between the UI and the back end: the team's FastAPI server (PigeonHTTP)
/// or the in-memory mock (MockService).
public protocol PigeonService: Sendable {
    /// `GET /digest/today`. nil when no run happened yet (404).
    func digestToday() async throws -> Digest?
    /// `GET /mails?flagged=&category=`, sorted by priority desc.
    func mails(flagged: Bool?, category: Category?) async throws -> [Mail]
    /// `GET /mails/{id}` (with body).
    func mail(id: String) async throws -> Mail
    /// `GET /approvals` (pending).
    func approvals() async throws -> [Approval]
    /// `POST /approvals/{id}` `{approve}`.
    func resolveApproval(id: Int, approve: Bool) async throws -> Approval
    /// `GET /actions?limit=`
    func actions(limit: Int) async throws -> [ActionRecord]
    /// `POST /runs` `{dry_run}`. Synchronous on the server: can take minutes.
    func startRun(dryRun: Bool) async throws -> RunSummary
    /// `POST /mails/{id}/chat` `{message}` → streamed text chunks.
    func chat(mailID: String, message: String) -> AsyncThrowingStream<String, Error>
    /// `POST /chat` `{message, mail_id}` → streamed text. General assistant over the whole mailbox
    /// (summary, trash, what to delete or answer). May end with a ```pigeon-ui block (see AssistantCards).
    /// Not in the back team's V0 plan yet (see app/CONTRACT.md).
    func ask(_ message: String, mailID: String?) -> AsyncThrowingStream<String, Error>
    /// `POST /mails/{id}/draft` `{body}` → Gmail draft id. Never sends.
    func saveDraft(mailID: String, body: String) async throws -> String
    /// `POST /mails/{id}/send` `{body}` → Gmail message id. Sends the reply in the mail's thread.
    /// Not in the back team's V0 plan yet (see app/CONTRACT.md).
    func sendReply(mailID: String, body: String) async throws -> String
}

/// Action cards the general assistant attaches to an answer:
/// ```pigeon-ui
/// {"mail_ids": ["m1"], "approval_ids": [3]}
/// ```
public struct AssistantCards: Codable, Hashable, Sendable {
    public var mailIDs: [String]
    public var approvalIDs: [Int]

    enum CodingKeys: String, CodingKey { case mailIDs = "mail_ids", approvalIDs = "approval_ids" }

    public init(mailIDs: [String] = [], approvalIDs: [Int] = []) {
        self.mailIDs = mailIDs; self.approvalIDs = approvalIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mailIDs = try c.decodeIfPresent([String].self, forKey: .mailIDs) ?? []
        approvalIDs = try c.decodeIfPresent([Int].self, forKey: .approvalIDs) ?? []
    }

    public var isEmpty: Bool { mailIDs.isEmpty && approvalIDs.isEmpty }

    static let fence = "```pigeon-ui"

    /// Splits an answer into its text and its cards (last block wins; blocks are removed from the text).
    public static func split(_ text: String) -> (text: String, cards: AssistantCards) {
        var out = text
        var cards = AssistantCards()
        while let open = out.range(of: fence) {
            guard let close = out.range(of: "```", range: open.upperBound..<out.endIndex) else {
                out.removeSubrange(open.lowerBound..<out.endIndex) // still streaming
                break
            }
            let json = out[open.upperBound..<close.lowerBound]
            if let decoded = try? JSONDecoder().decode(AssistantCards.self, from: Data(json.utf8)) { cards = decoded }
            out.removeSubrange(open.lowerBound..<close.upperBound)
        }
        return (out.trimmingCharacters(in: .whitespacesAndNewlines), cards)
    }

    public func rendered() -> String {
        let data = (try? JSONEncoder().encode(self)) ?? Data("{}".utf8)
        return "\(Self.fence)\n\(String(decoding: data, as: UTF8.self))\n```"
    }
}

/// The Reply Assistant wraps a proposed reply in `<draft>…</draft>`; the last block wins.
public enum DraftExtractor {
    public static func lastDraft(in text: String) -> String? {
        guard let open = text.range(of: "<draft>", options: .backwards) else { return nil }
        let rest = text[open.upperBound...]
        guard let close = rest.range(of: "</draft>") else { return nil }
        return rest[..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Chat text with draft blocks removed (the draft is shown in its own editor).
    public static func stripDrafts(from text: String) -> String {
        var out = text
        while let open = out.range(of: "<draft>"), let close = out.range(of: "</draft>", range: open.upperBound..<out.endIndex) {
            out.removeSubrange(open.lowerBound..<close.upperBound)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
