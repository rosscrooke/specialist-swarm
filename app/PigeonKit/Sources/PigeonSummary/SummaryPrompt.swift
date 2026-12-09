import Foundation
import PigeonCore

extension SummaryPeriod {
    /// Segmented-picker label.
    public var label: String {
        switch self {
        case .daily: "Quotidien"
        case .weekly: "Hebdo"
        case .monthly: "Mensuel"
        }
    }

    /// Length of the period looked back from `now`.
    public var interval: TimeInterval {
        switch self {
        case .daily: 86_400
        case .weekly: 7 * 86_400
        case .monthly: 30 * 86_400
        }
    }

    var spanDescription: String {
        switch self {
        case .daily: "des dernières 24 heures"
        case .weekly: "des 7 derniers jours"
        case .monthly: "des 30 derniers jours"
        }
    }
}

/// Builds the prompts the summary screen sends to the coordinator.
public enum SummaryPrompt {
    static let triageFormat = """
    Ajoute à la fin de ta réponse le résultat du tri dans un bloc ```pigeon-triage contenant un tableau JSON. \
    Chaque élément suit ce schéma : \
    {"id": string, "from": string, "subject": string, "receivedAt": date ISO 8601, "snippet": string, \
    "action": "reply" | "review" | "archive" | "delete" | "other", "priority": 0 | 1 | 2 | 3 (0 = basse, 3 = urgente), \
    "reason": string, "draftReply": string (brouillon de réponse, seulement si action = "reply")}.
    """

    /// Digest request for `period`, ending at `now`.
    public static func make(period: SummaryPeriod, now: Date = .now) -> String {
        let formatter = ISO8601DateFormatter()
        let start = formatter.string(from: now.addingTimeInterval(-period.interval))
        let end = formatter.string(from: now)
        return """
        Fais-moi le résumé \(period.spanDescription) (du \(start) au \(end)) de mes mails. \
        Trie chaque mail : à répondre, à relire par un humain, à archiver ou à supprimer (spam), avec une priorité. \
        Commence par une synthèse courte des points importants et des actions à mener, par ordre de priorité.

        \(triageFormat)
        """
    }

    /// Canned prompts behind the quick-action chips.
    public enum QuickAction: String, CaseIterable, Identifiable, Sendable {
        case toReply, toReview, spam, pendingTasks
        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .toReply: "Mails auxquels répondre"
            case .toReview: "À relire"
            case .spam: "Spams à supprimer"
            case .pendingTasks: "Tâches en attente"
            }
        }

        public var systemImage: String {
            switch self {
            case .toReply: "arrowshape.turn.up.left"
            case .toReview: "eye"
            case .spam: "trash"
            case .pendingTasks: "checklist"
            }
        }

        public var prompt: String {
            let ask = switch self {
            case .toReply:
                "Liste les mails auxquels je dois répondre, du plus urgent au moins urgent, avec un brouillon de réponse pour chacun."
            case .toReview:
                "Liste les mails qui demandent une relecture humaine (documents juridiques, décisions, sujets sensibles) et explique pourquoi."
            case .spam:
                "Liste les mails identifiés comme spam ou bruit, que je peux supprimer."
            case .pendingTasks:
                "Quelles tâches restent en attente dans mes mails (réponses non envoyées, demandes non traitées, échéances) ? Classe-les par priorité."
            }
            return ask + "\n\n" + SummaryPrompt.triageFormat
        }
    }
}
