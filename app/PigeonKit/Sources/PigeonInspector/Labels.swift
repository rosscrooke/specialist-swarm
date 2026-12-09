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

    /// Mail-style marker: only urgent/high get a visible flag.
    var isFlagged: Bool { self >= .high }
}

/// Initials in a thin gray circle, like Apple Mail without contact photos.
struct SenderAvatar: View {
    let sender: String
    var size: CGFloat = 32

    private var initials: String {
        let name = sender.split(separator: "@").first.map(String.init) ?? sender
        let parts = name.split(whereSeparator: { ".-_ ".contains($0) })
        return parts.prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
    }

    var body: some View {
        Text(initials.isEmpty ? "?" : initials)
            .font(.system(size: size * 0.38, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 0.75))
    }
}
