import SwiftUI
import PigeonCore

/// General conversation with Pigeon about the whole mailbox. Answers can carry action cards
/// (pending approvals to resolve, mails to open or answer) so the user acts without leaving the panel.
struct GeneralConversation: View {
    let model: AppModel

    static let suggestions = [
        "Fais-moi le résumé de la journée",
        "Qu'est-ce qui attend une réponse ?",
        "Que puis-je supprimer ?",
        "Qu'y a-t-il dans la corbeille ?",
    ]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if model.generalChat.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Posez une question sur vos mails").font(.system(size: 11)).foregroundStyle(.secondary)
                            ForEach(Self.suggestions, id: \.self) { s in
                                Button(s) { Task { await model.ask(s) } }
                                    .buttonStyle(OutlinedButtonStyle())
                                    .font(.system(size: 12))
                            }
                        }
                    }
                    ForEach(model.generalChat) { turn in
                        if turn.role == .assistant {
                            let (text, cards) = AssistantCards.split(turn.text)
                            TurnView(turn: ChatTurn(id: turn.id, role: .assistant, text: text))
                            if !cards.isEmpty { CardsView(model: model, cards: cards) }
                        } else {
                            TurnView(turn: turn)
                        }
                    }
                    if model.isChatting && model.generalChat.last?.text.isEmpty != false {
                        ProgressView().controlSize(.small)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(14)
            }
            .onChange(of: model.generalChat.last?.text) { proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }
}

/// Approvals to resolve and mails to open or answer, right inside the answer.
private struct CardsView: View {
    let model: AppModel
    let cards: AssistantCards

    private var approvals: [Approval] { model.approvals.filter { cards.approvalIDs.contains($0.id) } }
    private var mails: [Mail] { cards.mailIDs.compactMap { id in model.allMails.first { $0.id == id } } }

    private func mail(_ id: String) -> Mail? { model.allMails.first { $0.id == id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !approvals.isEmpty {
                ForEach(approvals) { approval in
                    row(icon: approval.kind == .delete ? "trash" : "envelope.badge.minus",
                        title: mail(approval.mailID)?.displaySender ?? approval.mailID,
                        subtitle: (approval.kind == .delete ? "Supprimer · " : "Se désinscrire · ")
                            + (mail(approval.mailID)?.subject ?? "")) {
                        Button("Refuser") { Task { await model.resolve(approval, approve: false) } }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                        Button("Approuver") { Task { await model.resolve(approval, approve: true) } }
                            .buttonStyle(InvertedButtonStyle())
                    }
                    Divider()
                }
                if approvals.count > 1 {
                    HStack {
                        Spacer()
                        Button("Tout refuser") { Task { await model.resolve(batch: approvals, approve: false) } }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                        Button("Tout approuver (\(approvals.count))") {
                            Task { await model.resolve(batch: approvals, approve: true) }
                        }
                        .buttonStyle(InvertedButtonStyle())
                    }
                    .padding(10)
                    Divider()
                }
            }
            ForEach(mails) { m in
                row(icon: m.decision?.needsReply == true ? "arrowshape.turn.up.left" : "envelope",
                    title: m.displaySender, subtitle: m.subject) {
                    Button("Ouvrir") {
                        Task {
                            await model.select(mailID: m.id)
                        }
                    }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                    Button("Répondre") { Task { await model.replyFromAssistant(mailID: m.id) } }
                        .buttonStyle(OutlinedButtonStyle())
                }
                Divider()
            }
        }
        .font(.system(size: 12))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.35), lineWidth: 0.75))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .disabled(model.isResolvingBatch)
    }

    private func row<Actions: View>(icon: String, title: String, subtitle: String,
                                    @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(subtitle).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            actions()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }
}
