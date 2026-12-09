import PigeonCore
import SwiftUI

/// "Pigeon a agi pour vous": what the autopilot did alone, and what is left to the user.
struct AutopilotSummary: View {
    let model: AppModel

    private var pending: Int { model.counts[.approvals] ?? model.approvals.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Pigeon a agi pour vous")
                .font(.headline)
                .padding(.top, 6)
            Divider()
            if model.autoLog.isEmpty {
                Text(model.policy.autoDelete || model.policy.autoUnsubscribe || model.policy.autoDrafts
                     ? "Rien à faire seul pour l'instant."
                     : "Mode manuel : Pigeon ne fait rien sans vous. Réglages → Autonomie.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Text(AutopilotSummary.headline(model.autoLog))
                    .font(.callout.weight(.medium))
                ForEach(model.autoLog.prefix(8)) { action in
                    HStack(spacing: 8) {
                        Image(systemName: AutopilotSummary.symbol(action.kind))
                            .frame(width: 18)
                            .foregroundStyle(.secondary)
                        Text(action.sender).font(.callout).lineLimit(1)
                        Text(action.subject).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 6)
                        if let c = action.confidence {
                            Text(AutonomyPolicy.percent(c)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                if model.autoLog.contains(where: { $0.kind == .deleted }) {
                    Text("Les mails supprimés restent 30 jours dans la corbeille Gmail.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            if pending > 0 {
                Button {
                    Task { await model.open(.approvals) }
                } label: {
                    HStack {
                        Image(systemName: "hand.raised")
                        Text(pending == 1 ? "1 décision attend votre avis" : "\(pending) décisions attendent votre avis")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .font(.callout)
                    .padding(10)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.35), lineWidth: 0.75))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
    }

    static func symbol(_ kind: AutoAction.Kind) -> String {
        switch kind {
        case .deleted: "trash"
        case .unsubscribed: "envelope.badge.minus"
        case .drafted: "doc.text"
        }
    }

    /// "3 supprimés · 1 désinscription · 2 brouillons prêts"
    static func headline(_ log: [AutoAction]) -> String {
        let d = log.filter { $0.kind == .deleted }.count
        let u = log.filter { $0.kind == .unsubscribed }.count
        let r = log.filter { $0.kind == .drafted }.count
        var parts: [String] = []
        if d > 0 { parts.append(d == 1 ? "1 supprimé" : "\(d) supprimés") }
        if u > 0 { parts.append(u == 1 ? "1 désinscription" : "\(u) désinscriptions") }
        if r > 0 { parts.append(r == 1 ? "1 brouillon prêt" : "\(r) brouillons prêts") }
        return parts.joined(separator: " · ")
    }
}
