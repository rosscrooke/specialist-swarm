import Foundation

/// In-memory backend for previews and for running the app without an API key.
public actor MockBackend: AgentBackend {
    private var conversations: [Conversation]
    private var events: [String: [AgentEvent]] = [:]

    public init() {
        let now = Date()
        conversations = [
            Conversation(id: "mock-1", title: "Résumé du jour", createdAt: now, updatedAt: now),
            Conversation(id: "mock-2", title: "Relances fournisseurs", createdAt: now.addingTimeInterval(-86_400),
                         updatedAt: now.addingTimeInterval(-86_400)),
        ]
        events["mock-1"] = [
            .userMessage(id: "u1", text: "Fais-moi le résumé du jour"),
            .agentText(id: "a1", text: MockBackend.sampleReply),
        ]
    }

    public func listConversations() async throws -> [Conversation] { conversations }

    public func createConversation(title: String) async throws -> Conversation {
        let c = Conversation(id: UUID().uuidString, title: title, createdAt: .now, updatedAt: .now)
        conversations.insert(c, at: 0)
        return c
    }

    public func history(conversationID: String) async throws -> [AgentEvent] { events[conversationID] ?? [] }

    public nonisolated func send(_ text: String, conversationID: String) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let id = UUID().uuidString
                continuation.yield(.running)
                continuation.yield(.threadCreated(agentName: "Triage Agent"))
                try? await Task.sleep(for: .milliseconds(300))
                for word in MockBackend.sampleReply.split(separator: " ", omittingEmptySubsequences: false) {
                    continuation.yield(.agentText(id: id, text: word + " "))
                    try? await Task.sleep(for: .milliseconds(15))
                }
                continuation.yield(.idle)
                continuation.finish()
            }
        }
    }

    public static let sampleReply = """
    **3 mails à traiter aujourd'hui**, 1 spam supprimé.

    ```pigeon-triage
    [
      {"id":"m1","from":"alice@client.com","subject":"Devis Q1 — validation","action":"reply","priority":3,
       "reason":"Le client attend une réponse avant vendredi","draftReply":"Bonjour Alice, je valide le devis…"},
      {"id":"m2","from":"rh@entreprise.fr","subject":"Contrat à signer","action":"review","priority":2,
       "reason":"Document juridique, lecture humaine requise"},
      {"id":"m3","from":"newsletter@outil.io","subject":"Nouveautés de décembre","action":"archive","priority":0},
      {"id":"m4","from":"promo@cheap.biz","subject":"Vous avez gagné !!!","action":"delete","priority":0,
       "reason":"Spam"}
    ]
    ```
    """
}
