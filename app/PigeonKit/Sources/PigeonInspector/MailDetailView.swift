import PigeonCore
import SwiftUI

struct MailDetailView: View {
    let model: AppModel
    let item: MailItem
    @State private var draft = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerFields
                if let snippet = item.snippet, !snippet.isEmpty {
                    section("Extrait") { Text(snippet).textSelection(.enabled) }
                }
                if let reason = item.reason, !reason.isEmpty {
                    section("Analyse de l'agent") {
                        Text(reason).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                if item.draftReply != nil {
                    section("Brouillon de réponse") {
                        TextEditor(text: $draft)
                            .font(.body)
                            .frame(minHeight: 140)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
                    }
                }
                actions
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: item.id) { draft = item.draftReply ?? "" }
    }

    private var headerFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                PriorityBadge(priority: item.priority)
                Label(item.action.label, systemImage: item.action.symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(item.subject).font(.title3.weight(.semibold)).textSelection(.enabled)
            LabeledContent("De") { Text(item.from).textSelection(.enabled) }
            if let date = item.receivedAt {
                LabeledContent("Reçu") { Text(date.formatted(date: .abbreviated, time: .shortened)) }
            }
        }
        .font(.callout)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if item.draftReply != nil {
                Button {
                    send(MailPrompts.sendReply(item, draft: draft))
                } label: {
                    Label("Envoyer la réponse", systemImage: "paperplane")
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack {
                Button {
                    send(MailPrompts.markDone(item))
                } label: {
                    Label("Marquer comme traité", systemImage: "checkmark.circle")
                }
                Button(role: .destructive) {
                    send(MailPrompts.delete(item))
                } label: {
                    Label("Supprimer", systemImage: "trash")
                }
                Menu {
                    ForEach(Priority.allCases.reversed(), id: \.self) { p in
                        Button(p.label) { send(MailPrompts.changePriority(item, to: p)) }
                            .disabled(p == item.priority)
                    }
                } label: {
                    Label("Changer la priorité", systemImage: "flag")
                }
                .fixedSize()
            }
            .buttonStyle(.bordered)
        }
        .disabled(model.isSending)
        .padding(.top, 4)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func send(_ prompt: String) {
        Task { await model.send(prompt) }
    }
}

/// Instructions sent to the coordinator for mail actions.
enum MailPrompts {
    static func sendReply(_ item: MailItem, draft: String) -> String {
        "Envoie la réponse suivante au mail \(item.id) (« \(item.subject) » de \(item.from)) :\n\n\(draft)"
    }

    static func markDone(_ item: MailItem) -> String {
        "Marque le mail \(item.id) (« \(item.subject) ») comme traité."
    }

    static func delete(_ item: MailItem) -> String {
        "Supprime le mail \(item.id) (« \(item.subject) »)."
    }

    static func changePriority(_ item: MailItem, to priority: Priority) -> String {
        "Change la priorité du mail \(item.id) (« \(item.subject) ») en \(priority.label)."
    }
}
