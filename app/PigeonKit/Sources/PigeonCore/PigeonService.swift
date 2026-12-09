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
    /// `POST /mails/{id}/draft` `{body}` → Gmail draft id. Never sends.
    func saveDraft(mailID: String, body: String) async throws -> String
    /// `POST /mails/{id}/send` `{body}` → Gmail message id. Sends the reply in the mail's thread.
    /// Not in the back team's V0 plan yet (see app/CONTRACT.md).
    func sendReply(mailID: String, body: String) async throws -> String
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
