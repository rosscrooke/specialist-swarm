import Foundation

/// The only seam between the UI and the agent back end.
/// Today: Claude Managed Agents API (PigeonAPI). Later: the team's BFF.
public protocol AgentBackend: Sendable {
    func listConversations() async throws -> [Conversation]
    func createConversation(title: String) async throws -> Conversation
    func deleteConversation(id: String) async throws
    /// Past events of a session, oldest first.
    func history(conversationID: String) async throws -> [AgentEvent]
    /// Sends a user message and yields events until the session goes idle.
    func send(_ text: String, conversationID: String) -> AsyncThrowingStream<AgentEvent, Error>
}

/// Extracts the ```pigeon-triage JSON blocks an agent message may carry (see app/CONTRACT.md).
public enum TriageParser {
    public static func mailItems(in text: String) -> [MailItem] {
        let fence = "```pigeon-triage"
        var items: [MailItem] = []
        var rest = Substring(text)
        while let start = rest.range(of: fence) {
            let after = rest[start.upperBound...]
            guard let end = after.range(of: "```") else { break }
            let json = Data(after[..<end.lowerBound].utf8)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let decoded = try? decoder.decode([MailItem].self, from: json) {
                items.append(contentsOf: decoded)
            }
            rest = after[end.upperBound...]
        }
        return items
    }
}
