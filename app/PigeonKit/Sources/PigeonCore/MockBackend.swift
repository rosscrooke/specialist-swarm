import Foundation

/// In-memory backend for previews and for running the app without an API key.
public actor MockBackend: AgentBackend {
    private var conversations: [Conversation]
    private var events: [String: [AgentEvent]] = [:]

    public init() {
        let now = Date()
        func ago(days: Double, hours: Double = 0) -> Date { now.addingTimeInterval(-(days * 86_400 + hours * 3_600)) }
        let seed: [(String, String, Date, String)] = [
            ("mock-1", "Résumé du jour", ago(days: 0, hours: 1), "Fais-moi le résumé du jour"),
            ("mock-2", "Mails auxquels répondre", ago(days: 0, hours: 4), "Quels mails attendent une réponse ?"),
            ("mock-3", "Relances fournisseurs", ago(days: 1), "Relance les fournisseurs sans réponse"),
            ("mock-4", "Spams de la semaine", ago(days: 1, hours: 5), "Liste les spams à supprimer"),
            ("mock-5", "Résumé hebdo — semaine 49", ago(days: 3), "Résumé de la semaine"),
            ("mock-6", "Contrat RH à relire", ago(days: 5), "Qu'est-ce que je dois relire ?"),
            ("mock-7", "Résumé mensuel — novembre", ago(days: 12), "Résumé du mois"),
            ("mock-8", "Tri boîte de réception", ago(days: 30), "Trie ma boîte de réception"),
        ]
        conversations = seed.map { Conversation(id: $0.0, title: $0.1, createdAt: $0.2, updatedAt: $0.2) }
        for (id, _, _, prompt) in seed {
            events[id] = [.userMessage(id: "\(id)-u", text: prompt), .agentText(id: "\(id)-a", text: MockBackend.sampleReply)]
        }
    }

    public func listConversations() async throws -> [Conversation] { conversations }

    public func createConversation(title: String) async throws -> Conversation {
        let c = Conversation(id: UUID().uuidString, title: title, createdAt: .now, updatedAt: .now)
        conversations.insert(c, at: 0)
        return c
    }

    public func deleteConversation(id: String) async throws {
        conversations.removeAll { $0.id == id }
        events[id] = nil
    }

    public func history(conversationID: String) async throws -> [AgentEvent] { events[conversationID] ?? [] }

    public nonisolated func send(_ text: String, conversationID: String) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let id = UUID().uuidString
                continuation.yield(.running)
                continuation.yield(.threadCreated(agentName: "Agent de tri"))
                continuation.yield(.delegated(toAgent: "Agent de tri"))
                try? await Task.sleep(for: .milliseconds(400))
                continuation.yield(.replied(fromAgent: "Agent de tri"))
                for word in MockBackend.sampleReply.split(separator: " ", omittingEmptySubsequences: false) {
                    continuation.yield(.agentText(id: id, text: word + " "))
                    try? await Task.sleep(for: .milliseconds(12))
                }
                continuation.yield(.idle)
                continuation.finish()
            }
        }
    }

    public static let sampleReply = """
    **8 mails reçus** — 3 à traiter en priorité, 2 spams supprimés.

    - Alice (Client SA) attend la validation du devis avant vendredi.
    - Le contrat RH doit être relu par un humain.
    - Deux relances fournisseurs sont restées sans réponse.

    ```pigeon-triage
    [
      {"id":"m1","from":"alice@client-sa.fr","subject":"Devis Q1 — validation","receivedAt":"2026-12-09T08:12:00Z",
       "snippet":"Pouvez-vous confirmer le devis avant vendredi ?","action":"reply","priority":3,
       "reason":"Le client attend une réponse avant vendredi","draftReply":"Bonjour Alice,\\n\\nJe vous confirme le devis Q1. Je vous envoie le bon de commande signé d'ici demain.\\n\\nBien à vous"},
      {"id":"m2","from":"marc@fournisseur.com","subject":"Re: Livraison décembre","receivedAt":"2026-12-08T16:40:00Z",
       "snippet":"La livraison est décalée au 18.","action":"reply","priority":2,
       "reason":"Décalage de livraison à confirmer","draftReply":"Bonjour Marc,\\n\\nC'est noté pour le 18. Merci de me confirmer l'heure.\\n\\nCordialement"},
      {"id":"m3","from":"rh@entreprise.fr","subject":"Contrat à signer","receivedAt":"2026-12-09T07:05:00Z",
       "snippet":"Merci de relire et signer l'avenant.","action":"review","priority":2,
       "reason":"Document juridique, lecture humaine requise"},
      {"id":"m4","from":"compta@entreprise.fr","subject":"Note de frais refusée","receivedAt":"2026-12-08T11:20:00Z",
       "snippet":"Justificatif manquant pour le 02/12.","action":"review","priority":1,
       "reason":"Vérifier le justificatif avant de répondre"},
      {"id":"m5","from":"newsletter@outil.io","subject":"Nouveautés de décembre","receivedAt":"2026-12-09T06:00:00Z",
       "action":"archive","priority":0,"reason":"Information sans action"},
      {"id":"m6","from":"noreply@banque.fr","subject":"Votre relevé est disponible","receivedAt":"2026-12-07T09:00:00Z",
       "action":"archive","priority":0,"reason":"Notification automatique"},
      {"id":"m7","from":"promo@cheap.biz","subject":"Vous avez gagné !!!","receivedAt":"2026-12-09T03:12:00Z",
       "action":"delete","priority":0,"reason":"Spam"},
      {"id":"m8","from":"support@paypa1-secure.com","subject":"Compte suspendu","receivedAt":"2026-12-08T22:47:00Z",
       "action":"delete","priority":0,"reason":"Hameçonnage : domaine falsifié"}
    ]
    ```
    """
}
