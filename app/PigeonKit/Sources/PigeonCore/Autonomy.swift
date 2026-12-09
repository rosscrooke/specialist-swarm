import Foundation

/// What Pigeon may do on its own, without asking. Set in Réglages → Autonomie.
/// The server already auto-unsubscribes when its 4 checks pass; this policy decides
/// which *pending approvals* the app resolves by itself.
public struct AutonomyPolicy: Codable, Hashable, Sendable {
    /// Approve delete proposals (Gmail Trash, recoverable 30 days) on its own.
    public var autoDelete: Bool
    /// Minimum ad confidence (0–1) to delete without asking.
    public var deleteThreshold: Double
    /// Approve unsubscribe proposals that the server's gate sent back for review.
    public var autoUnsubscribe: Bool
    public var unsubscribeThreshold: Double
    /// Never acted on automatically, whatever the confidence.
    public var protectedCategories: Set<Category>
    /// Mails at or above this priority (0–100) are never acted on automatically.
    public var protectedPriority: Int
    /// Ask the Reply Assistant for a draft on every mail that needs a reply (never sent).
    public var autoDrafts: Bool
    /// Run a triage periodically while the app is open.
    public var autoRun: AutoRunInterval
    /// false = dry run: the server decides but does not touch Gmail.
    public var applyToGmail: Bool

    public init(autoDelete: Bool = true, deleteThreshold: Double = 0.9, autoUnsubscribe: Bool = false,
                unsubscribeThreshold: Double = 0.95, protectedCategories: Set<Category> = [.personal, .work],
                protectedPriority: Int = 50, autoDrafts: Bool = false, autoRun: AutoRunInterval = .off,
                applyToGmail: Bool = false) {
        self.autoDelete = autoDelete; self.deleteThreshold = deleteThreshold
        self.autoUnsubscribe = autoUnsubscribe; self.unsubscribeThreshold = unsubscribeThreshold
        self.protectedCategories = protectedCategories; self.protectedPriority = protectedPriority
        self.autoDrafts = autoDrafts; self.autoRun = autoRun; self.applyToGmail = applyToGmail
    }

    /// Presets for the "Niveau d'autonomie" picker.
    public static let manual = AutonomyPolicy(autoDelete: false, autoUnsubscribe: false, autoDrafts: false)
    public static let assisted = AutonomyPolicy(applyToGmail: true)
    public static let autonomous = AutonomyPolicy(autoDelete: true, deleteThreshold: 0.9, autoUnsubscribe: true,
                                                  unsubscribeThreshold: 0.9, autoDrafts: true, autoRun: .hourly,
                                                  applyToGmail: true)

    /// Decides whether the app may resolve `approval` alone.
    public func verdict(for approval: Approval, mail: Mail?) -> AutoVerdict {
        let enabled = approval.kind == .delete ? autoDelete : autoUnsubscribe
        guard enabled else { return .ask("Action automatique désactivée") }
        // Approving executes in Gmail right away: never do it in dry-run mode.
        guard applyToGmail else { return .ask("Tri à blanc : Gmail n'est pas modifié") }
        guard let decision = mail?.decision else { return .ask("Mail non analysé") }
        if protectedCategories.contains(decision.category) { return .ask("Catégorie protégée : \(decision.category.label)") }
        if decision.flagToday || decision.needsReply || decision.priority >= protectedPriority {
            return .ask("Mail jugé important")
        }
        guard let confidence = Self.confidence(of: decision) else { return .ask("Aucun score de confiance") }
        let threshold = approval.kind == .delete ? deleteThreshold : unsubscribeThreshold
        guard confidence >= threshold else {
            return .ask("Confiance \(Self.percent(confidence)) sous le seuil de \(Self.percent(threshold))")
        }
        return .act(confidence: confidence)
    }

    /// Confidence that the mail is disposable: the lower of the two blind ad verdicts
    /// (Triage and Ad Verifier). nil when the swarm gave no ad score.
    public static func confidence(of decision: Decision) -> Double? {
        guard decision.triageAdConfidence > 0 || decision.verifierAdConfidence != nil else { return nil }
        return min(decision.triageAdConfidence, decision.verifierAdConfidence ?? decision.triageAdConfidence)
    }

    public static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) %" }
}

public enum AutoVerdict: Hashable, Sendable {
    case act(confidence: Double)
    case ask(String)
}

public enum AutoRunInterval: String, Codable, CaseIterable, Identifiable, Sendable {
    case off, hourly, every3Hours, daily
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .off: "Jamais"
        case .hourly: "Toutes les heures"
        case .every3Hours: "Toutes les 3 heures"
        case .daily: "Une fois par jour"
        }
    }

    public var seconds: Double? {
        switch self {
        case .off: nil
        case .hourly: 3_600
        case .every3Hours: 10_800
        case .daily: 86_400
        }
    }
}

/// One thing Pigeon did alone, shown in "Pigeon a agi pour vous".
public struct AutoAction: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case deleted, unsubscribed, drafted }
    public let id = UUID()
    public var kind: Kind
    public var mailID: String
    public var sender: String
    public var subject: String
    public var confidence: Double?
    public var at: Date

    public init(kind: Kind, mailID: String, sender: String, subject: String, confidence: Double?, at: Date = .now) {
        self.kind = kind; self.mailID = mailID; self.sender = sender; self.subject = subject
        self.confidence = confidence; self.at = at
    }
}
