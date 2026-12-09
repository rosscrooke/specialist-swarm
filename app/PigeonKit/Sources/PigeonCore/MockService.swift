import Foundation

/// In-memory back end shaped like the back team's fixture (tests/fixtures/inbox.json, ≈12 mails:
/// 2 VIP work mails needing replies, 1 personal, 2 receipts, 2 notifications, 1 newsletter, 3 ads,
/// 1 ad from a sender the user has written to).
public actor MockService: PigeonService {
    private var mailsByID: [String: Mail]
    private var pendingApprovals: [Approval]
    private var log: [ActionRecord]

    public init(now: Date = .now) {
        let all = MockService.fixture(now: now)
        mailsByID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        pendingApprovals = [
            Approval(id: 1, mailID: "m10", kind: .unsubscribe,
                     reasons: ["Lien de désinscription GET uniquement (pas de one-click)"], createdAt: now.addingTimeInterval(-3_000)),
            Approval(id: 2, mailID: "m12", kind: .unsubscribe,
                     reasons: ["Vous avez déjà écrit à cet expéditeur"], createdAt: now.addingTimeInterval(-3_000)),
            Approval(id: 3, mailID: "m11", kind: .delete,
                     reasons: ["Promotion expirée, aucune valeur"], createdAt: now.addingTimeInterval(-3_000)),
        ]
        log = [
            ActionRecord(id: 1, mailID: "m1", action: "flag_important", status: .ok, createdAt: now.addingTimeInterval(-3_100)),
            ActionRecord(id: 2, mailID: "m2", action: "flag_important", status: .ok, createdAt: now.addingTimeInterval(-3_090)),
            ActionRecord(id: 3, mailID: "m9", action: "unsubscribe", status: .ok, detail: "one-click POST", createdAt: now.addingTimeInterval(-3_080)),
            ActionRecord(id: 4, mailID: "m8", action: "label_category", status: .ok, detail: "Pigeon/Newsletter", createdAt: now.addingTimeInterval(-3_070)),
            ActionRecord(id: 5, mailID: "m11", action: "unsubscribe", status: .failed, detail: "mailto: send failed (HttpError 500)", createdAt: now.addingTimeInterval(-3_060)),
        ]
    }

    public func digestToday() async throws -> Digest? {
        let flagged = sorted(mailsByID.values.filter { $0.decision?.flagToday == true })
        return Digest(runID: "run-mock", finishedAt: .now.addingTimeInterval(-3_000), digest: MockService.digestText, flagged: flagged)
    }

    public func mails(flagged: Bool?, category: Category?) async throws -> [Mail] {
        sorted(mailsByID.values.filter { m in
            (flagged == nil || m.decision?.flagToday == flagged) && (category == nil || m.decision?.category == category)
        }).map { var m = $0; m.body = nil; return m }
    }

    public func mail(id: String) async throws -> Mail {
        guard let m = mailsByID[id] else { throw URLError(.fileDoesNotExist) }
        return m
    }

    public func approvals() async throws -> [Approval] { pendingApprovals }

    public func resolveApproval(id: Int, approve: Bool) async throws -> Approval {
        guard let i = pendingApprovals.firstIndex(where: { $0.id == id }) else { throw URLError(.fileDoesNotExist) }
        var a = pendingApprovals.remove(at: i)
        a.status = approve ? .done : .rejected
        a.resolvedAt = .now
        log.insert(ActionRecord(id: log.count + 1, mailID: a.mailID, action: approve ? (a.kind == .delete ? "trash" : "unsubscribe") : "reject",
                                status: .ok, createdAt: .now), at: 0)
        return a
    }

    public func actions(limit: Int) async throws -> [ActionRecord] {
        Array(log.sorted { $0.createdAt > $1.createdAt }.prefix(limit))
    }

    public func startRun(dryRun: Bool) async throws -> RunSummary {
        try await Task.sleep(for: .seconds(1.5))
        return RunSummary(runID: "run-\(Int(Date().timeIntervalSince1970))", processed: 0, flagged: 0, autoUnsubscribed: 0,
                          approvalsAdded: 0, undecided: 0, digest: "Aucun nouveau mail depuis le dernier tri.")
    }

    public nonisolated func chat(mailID: String, message: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let text = """
                Voici une proposition de réponse, courte et cordiale. Dites-moi si vous voulez changer le ton.

                <draft>
                Bonjour,

                Merci pour votre message. C'est bien noté, je reviens vers vous d'ici demain avec une réponse complète.

                Bien à vous
                </draft>
                """
                for word in text.split(separator: " ", omittingEmptySubsequences: false) {
                    continuation.yield(word + " ")
                    try? await Task.sleep(for: .milliseconds(12))
                }
                continuation.finish()
            }
        }
    }

    public func saveDraft(mailID: String, body: String) async throws -> String { "draft-\(mailID)" }

    /// Keyword-based stand-in for the server's general assistant, answering from the fixture.
    public nonisolated func ask(_ message: String, mailID: String?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let text = await self.answer(message)
                for word in text.split(separator: " ", omittingEmptySubsequences: false) {
                    continuation.yield(word + " ")
                    try? await Task.sleep(for: .milliseconds(8))
                }
                continuation.finish()
            }
        }
    }

    func answer(_ message: String) -> String {
        let q = message.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let all = sorted(mailsByID.values)
        func line(_ m: Mail) -> String { "- **\(m.displaySender)** — \(m.subject)" }
        if q.contains("corbeille") || q.contains("supprime") && !q.contains("a supprimer") {
            let trashed = log.filter { $0.action == "trash" }.compactMap { $0.mailID.flatMap { mailsByID[$0] } }
            let pendingDeletes = pendingApprovals.filter { $0.kind == .delete }
            var text = trashed.isEmpty ? "La corbeille ne contient aucun mail supprimé par Pigeon aujourd'hui."
                                       : "Dans la corbeille (récupérables 30 jours) :\n" + trashed.map(line).joined(separator: "\n")
            if !pendingDeletes.isEmpty { text += "\n\n\(pendingDeletes.count) suppression(s) attendent votre accord." }
            return text + "\n\n" + AssistantCards(mailIDs: trashed.map(\.id), approvalIDs: pendingDeletes.map(\.id)).rendered()
        }
        if q.contains("supprimer") || q.contains("spam") || q.contains("pub") || q.contains("approuv") {
            let ads = all.filter { $0.decision?.category == .ad }
            return "\(pendingApprovals.count) décision(s) attendent votre accord, et \(ads.count) publicités ont été repérées :\n"
                + ads.map(line).joined(separator: "\n")
                + "\n\n" + AssistantCards(mailIDs: [], approvalIDs: pendingApprovals.map(\.id)).rendered()
        }
        if q.contains("repond") || q.contains("reponse") {
            let toAnswer = all.filter { $0.decision?.needsReply == true }
            return "\(toAnswer.count) mails attendent une réponse :\n" + toAnswer.map(line).joined(separator: "\n")
                + "\n\nJe peux préparer un brouillon pour chacun."
                + "\n\n" + AssistantCards(mailIDs: toAnswer.map(\.id)).rendered()
        }
        if q.contains("resume") || q.contains("bilan") || q.contains("journee") || q.contains("aujourd") {
            let flagged = all.filter { $0.decision?.flagToday == true }
            return MockService.digestText + "\n\n" + AssistantCards(mailIDs: flagged.map(\.id)).rendered()
        }
        return "Je peux vous faire un résumé, lister la corbeille, ce qu'il faut supprimer ou ce qui attend une réponse. "
            + "Essayez « Qu'est-ce qui attend une réponse ? »."
    }

    public func sendReply(mailID: String, body: String) async throws -> String {
        log.insert(ActionRecord(id: log.count + 1, mailID: mailID, action: "send_reply", status: .ok, createdAt: .now), at: 0)
        return "msg-\(mailID)"
    }

    private func sorted(_ mails: some Sequence<Mail>) -> [Mail] {
        mails.sorted { ($0.decision?.priority ?? -1) > ($1.decision?.priority ?? -1) }
    }

    // MARK: Fixture

    static let digestText = """
    **12 mails triés** ce matin : 3 importants, 2 réponses attendues, 1 désinscription automatique.

    - **Claire Martin** attend votre validation du budget Q1 avant 17 h.
    - **Thomas Leroy** demande un créneau pour la revue d'architecture.
    - 3 décisions attendent votre approbation (2 désinscriptions, 1 suppression).
    """

    static func fixture(now: Date) -> [Mail] {
        func ago(_ h: Double) -> Date { now.addingTimeInterval(-h * 3_600) }
        func mail(_ id: String, _ name: String, _ addr: String, _ subject: String, _ hours: Double, _ snippet: String,
                  _ body: String, _ d: Decision) -> Mail {
            Mail(id: id, threadID: "t-\(id)", fromName: name, fromAddr: addr, to: ["moi@exemple.fr"], subject: subject,
                 date: ago(hours), snippet: snippet, labels: ["INBOX"], body: body, decision: d)
        }
        return [
            mail("m1", "Claire Martin", "claire.martin@client-sa.fr", "Validation budget Q1", 1,
                 "Pouvez-vous valider le budget avant 17 h ?",
                 "Bonjour,\n\nPouvez-vous valider le budget Q1 avant 17 h ? Le comité se réunit demain matin.\n\nMerci,\nClaire",
                 Decision(mailID: "m1", category: .work, priority: 95, flagToday: true, needsReply: true,
                          priorityReason: "Client clé, échéance aujourd'hui", summary: "Validation du budget Q1 attendue avant 17 h.")),
            mail("m2", "Thomas Leroy", "thomas.leroy@entreprise.fr", "Revue d'architecture", 3,
                 "Tu as un créneau jeudi ou vendredi ?",
                 "Salut,\n\nTu aurais un créneau jeudi ou vendredi pour la revue d'architecture ?\n\nThomas",
                 Decision(mailID: "m2", category: .work, priority: 82, flagToday: true, needsReply: true,
                          priorityReason: "Vous échangez souvent, demande directe", summary: "Demande un créneau jeudi ou vendredi.")),
            mail("m3", "Maman", "maman@famille.fr", "Dimanche midi", 5,
                 "Tu viens déjeuner dimanche ?", "Coucou, tu viens déjeuner dimanche ? Bisous",
                 Decision(mailID: "m3", category: .personal, priority: 70, flagToday: true, needsReply: false,
                          priorityReason: "Contact personnel proche", summary: "Invitation à déjeuner dimanche.")),
            mail("m4", "SNCF Connect", "noreply@sncf-connect.com", "Votre e-billet Paris → Grenoble", 7,
                 "Départ le 12/12 à 08:41.", "Votre e-billet est disponible. Départ le 12/12 à 08:41, voiture 14, place 62.",
                 Decision(mailID: "m4", category: .transactional, priority: 55, flagToday: false, needsReply: false,
                          priorityReason: "Voyage dans 3 jours", summary: "E-billet pour le 12/12.")),
            mail("m5", "Decathlon", "commande@decathlon.fr", "Votre facture est disponible", 26,
                 "Facture FR631K8VG66W disponible.", "Votre facture FR631K8VG66W est disponible dans votre espace client.",
                 Decision(mailID: "m5", category: .transactional, priority: 30, flagToday: false, needsReply: false,
                          priorityReason: "Reçu, à archiver", summary: "Facture de commande.")),
            mail("m6", "GitHub", "notifications@github.com", "[pigeon-delivery] PR #1 merged", 2,
                 "Merged into main.", "Pull request #1 was merged into main.",
                 Decision(mailID: "m6", category: .notification, priority: 40, flagToday: false, needsReply: false,
                          priorityReason: "Notification de votre projet", summary: "PR #1 fusionnée.")),
            mail("m7", "Google", "no-reply@accounts.google.com", "Nouvelle connexion sur Mac", 9,
                 "Nouvelle connexion détectée.", "Une nouvelle connexion à votre compte a été détectée depuis un Mac.",
                 Decision(mailID: "m7", category: .notification, priority: 45, flagToday: false, needsReply: false,
                          priorityReason: "Alerte de sécurité, sans action si c'est vous", summary: "Alerte de connexion.")),
            mail("m8", "The Pragmatic Engineer", "newsletter@pragmaticengineer.com", "The state of AI tooling", 11,
                 "This week: AI tooling in 2026.", "This week we look at the state of AI tooling in 2026…",
                 Decision(mailID: "m8", category: .newsletter, priority: 20, flagToday: false, needsReply: false,
                          priorityReason: "Lecture optionnelle", summary: "Newsletter hebdomadaire.")),
            mail("m9", "Cheap Deals", "promo@cheapdeals.biz", "-70 % ce week-end seulement !!!", 4,
                 "Profitez de nos offres.", "Profitez de -70 % sur tout le site ce week-end.",
                 Decision(mailID: "m9", category: .ad, priority: 2, flagToday: false, needsReply: false,
                          priorityReason: "Publicité non sollicitée", summary: "Promotion. Désinscrit automatiquement.",
                          triageAdConfidence: 0.98, verifierAdConfidence: 0.97)),
            mail("m10", "MegaStore", "news@megastore.com", "Nos nouveautés de décembre", 6,
                 "Découvrez la collection.", "Découvrez notre nouvelle collection de décembre.",
                 Decision(mailID: "m10", category: .ad, priority: 3, flagToday: false, needsReply: false,
                          priorityReason: "Publicité", summary: "Catalogue promotionnel.",
                          triageAdConfidence: 0.95, verifierAdConfidence: 0.93)),
            mail("m11", "Vente Flash", "offres@venteflash.fr", "Dernière chance", 30,
                 "L'offre expire ce soir.", "L'offre expire ce soir à minuit.",
                 Decision(mailID: "m11", category: .ad, priority: 1, flagToday: false, needsReply: false,
                          priorityReason: "Publicité expirée", summary: "Offre expirée.",
                          triageAdConfidence: 0.92, verifierAdConfidence: 0.9, deleteCandidate: true,
                          deleteReason: "Promotion expirée, aucune valeur")),
            mail("m12", "Studio Yoga", "contact@studioyoga.fr", "Planning de janvier", 8,
                 "Nouveaux cours en janvier.", "Découvrez le planning des cours de janvier.",
                 Decision(mailID: "m12", category: .ad, priority: 12, flagToday: false, needsReply: false,
                          priorityReason: "Marketing d'un expéditeur connu", summary: "Planning promotionnel.",
                          triageAdConfidence: 0.91, verifierAdConfidence: 0.88)),
        ]
    }
}
