import SwiftUI
import PigeonCore

/// Home screen shown when no conversation is selected: greeting, digest generation, quick actions, triage stats.
public struct SummaryView: View {
    private let model: AppModel
    @State private var period: SummaryPeriod = .daily

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                header
                generateButton
                chips
                stats
            }
            .frame(maxWidth: 720)
            .padding(.horizontal, 32)
            .padding(.vertical, 56)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "envelope.badge")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.primary)
                Text(Self.greeting(at: .now))
                    .font(.system(size: 34, weight: .regular, design: .serif))
            }
            Picker("Période", selection: $period) {
                ForEach(SummaryPeriod.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 320)
        }
    }

    static func greeting(at date: Date) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        return (5..<18).contains(hour) ? "Bonjour" : "Bonsoir"
    }

    // MARK: Actions

    private var generateButton: some View {
        Button {
            let prompt = SummaryPrompt.make(period: period, now: .now)
            Task { await model.send(prompt) }
        } label: {
            HStack(spacing: 8) {
                if model.isSending {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "sparkles")
                }
                Text("Générer le résumé")
            }
            .font(.body.weight(.medium))
            .foregroundStyle(Color(nsColor: .windowBackgroundColor)) // inverted: white on black, black on white
            .frame(minWidth: 200)
            .padding(.vertical, 10)
            .padding(.horizontal, 20)
            .background(Color.primary.opacity(model.isSending ? 0.4 : 1), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(model.isSending)
    }

    private var chips: some View {
        HStack(spacing: 8) {
            ForEach(SummaryPrompt.QuickAction.allCases) { action in
                Button {
                    Task { await model.send(action.prompt) }
                } label: {
                    Label(action.title, systemImage: action.systemImage)
                        .font(.callout)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            Capsule().strokeBorder(Color.secondary.opacity(0.25))
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(model.isSending)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Stats

    private var latestTriage: [MailItem]? {
        model.lastTriage.isEmpty ? nil : model.lastTriage
    }

    private var stats: some View {
        let triage = latestTriage
        return HStack(spacing: 12) {
            ForEach(StatKind.allCases) { kind in
                StatTile(kind: kind, items: triage?.filter { $0.action == kind.action }) { filtered in
                    model.openInspector(.mailList(filtered))
                }
            }
        }
    }
}

enum StatKind: CaseIterable, Identifiable {
    case reply, review, archive, delete
    var id: Self { self }

    var action: TriageAction {
        switch self {
        case .reply: .reply
        case .review: .review
        case .archive: .archive
        case .delete: .delete
        }
    }

    var title: String {
        switch self {
        case .reply: "À répondre"
        case .review: "À relire"
        case .archive: "Archivés"
        case .delete: "Supprimés"
        }
    }

    var systemImage: String {
        switch self {
        case .reply: "arrowshape.turn.up.left"
        case .review: "eye"
        case .archive: "archivebox"
        case .delete: "trash"
        }
    }

    var tint: Color {
        switch self {
        case .reply: .primary
        case .review: .primary.opacity(0.75)
        case .archive: .primary.opacity(0.5)
        case .delete: .primary.opacity(0.35)
        }
    }
}

private struct StatTile: View {
    let kind: StatKind
    /// `nil` when no triage is available yet.
    let items: [MailItem]?
    let open: ([MailItem]) -> Void

    var body: some View {
        Button {
            if let items { open(items) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Label(kind.title, systemImage: kind.systemImage)
                    .font(.callout)
                    .foregroundStyle(kind.tint)
                Text(items.map { String($0.count) } ?? "—")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.secondary.opacity(0.15))
            )
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(items == nil)
        .help(items == nil ? "Générez un résumé pour voir le tri" : "Afficher les mails")
    }
}

#Preview {
    SummaryView(model: AppModel(backend: MockBackend()))
        .frame(width: 900, height: 640)
}
