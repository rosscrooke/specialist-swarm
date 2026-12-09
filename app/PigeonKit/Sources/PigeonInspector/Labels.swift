import PigeonCore
import SwiftUI

extension TriageAction {
    var label: String {
        switch self {
        case .reply: "À répondre"
        case .review: "À relire"
        case .archive: "Archiver"
        case .delete: "Supprimer"
        case .other: "Autre"
        }
    }

    var symbol: String {
        switch self {
        case .reply: "arrowshape.turn.up.left"
        case .review: "eye"
        case .archive: "archivebox"
        case .delete: "trash"
        case .other: "tray"
        }
    }
}

extension Priority {
    var label: String {
        switch self {
        case .urgent: "Urgent"
        case .high: "Haute"
        case .normal: "Normale"
        case .low: "Basse"
        }
    }

    var color: Color {
        switch self {
        case .urgent: .primary
        case .high: .primary.opacity(0.75)
        case .normal: .primary.opacity(0.5)
        case .low: .primary.opacity(0.35)
        }
    }
}

struct PriorityBadge: View {
    let priority: Priority

    var body: some View {
        Text(priority.label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(priority.color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(priority.color.opacity(0.15), in: Capsule())
            .fixedSize()
    }
}
