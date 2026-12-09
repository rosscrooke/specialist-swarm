import PigeonCore
import SwiftUI

/// Apple Mail–style message view: icon toolbar, sender header, hairlines, black/gray only.
struct MailDetailView: View {
    let model: AppModel
    let item: MailItem
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    Divider().padding(.vertical, 12)
                    if let snippet = item.snippet, !snippet.isEmpty {
                        Text(snippet)
                            .textSelection(.enabled)
                            .padding(.bottom, 16)
                    }
                    if let reason = item.reason, !reason.isEmpty {
                        analysis(reason)
                    }
                    if item.draftReply != nil {
                        draftEditor
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: item.id) { draft = item.draftReply ?? "" }
    }

    // MARK: Toolbar (icons only, like Mail)

    private var toolbar: some View {
        HStack(spacing: 2) {
            toolButton("checkmark.circle", help: "Marquer comme traité") { send(MailPrompts.markDone(item)) }
            toolButton("trash", help: "Supprimer") { send(MailPrompts.delete(item)) }
            Divider().frame(height: 16).padding(.horizontal, 4)
            Menu {
                ForEach(Priority.allCases.reversed(), id: \.self) { p in
                    Button(p.label) { send(MailPrompts.changePriority(item, to: p)) }
                        .disabled(p == item.priority)
                }
            } label: {
                Image(systemName: item.priority.isFlagged ? "flag.fill" : "flag")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Changer la priorité")
            Spacer()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .disabled(model.isSending)
    }

    private func toolButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 28, height: 24)
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            SenderAvatar(sender: item.from, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.from).font(.body.weight(.semibold)).textSelection(.enabled)
                    Spacer(minLength: 6)
                    if let date = item.receivedAt {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(item.subject).font(.callout).textSelection(.enabled)
                Text("\(item.action.label) · Priorité \(item.priority.label.lowercased())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Body

    /// Agent reasoning as a quoted block with a thin gray rule, like a quoted reply in Mail.
    private func analysis(_ reason: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: 1.5)
            VStack(alignment: .leading, spacing: 2) {
                Text("Analyse de Pigeon").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(reason).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 16)
    }

    private var draftEditor: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Réponse").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    send(MailPrompts.sendReply(item, draft: draft))
                } label: {
                    Image(systemName: "paperplane")
                }
                .buttonStyle(.borderless)
                .help("Envoyer la réponse")
                .disabled(model.isSending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            Divider()
            TextEditor(text: $draft)
                .font(.body)
                .frame(minHeight: 160)
                .scrollContentBackground(.hidden)
                .padding(8)
        }
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.35), lineWidth: 0.75))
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
