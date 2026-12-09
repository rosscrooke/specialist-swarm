import SwiftUI
import PigeonCore

/// Inspector content, always available: the general assistant (summary, trash, what to delete or answer,
/// with action cards) or the Reply Assistant of the selected mail, whose draft shows under the mail.
public struct ReplyPanel: View {
    let model: AppModel

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.chatScope == .mail, let mailID = model.selectedMailID {
                ReplyConversation(model: model, mailID: mailID)
            } else {
                GeneralConversation(model: model)
            }
            ChatBar(model: model)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Picker("Sujet", selection: scope) {
                Text("Général").tag(AppModel.ChatScope.general)
                Text("Ce mail").tag(AppModel.ChatScope.mail)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if model.chatScope == .mail, let subject = model.selectedMail?.subject {
                Text(subject).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button {
                model.isReplyPanelOpen = false
            } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Fermer l'assistant")
            .accessibilityLabel("Fermer")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// "Ce mail" only makes sense with a selection.
    private var scope: Binding<AppModel.ChatScope> {
        Binding(get: { model.selectedMailID == nil ? .general : model.chatScope },
                set: { model.chatScope = model.selectedMailID == nil ? .general : $0 })
    }
}

private struct ReplyConversation: View {
    let model: AppModel
    let mailID: String

    private var turns: [ChatTurn] { model.chat[mailID] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if turns.isEmpty {
                            SuggestionChips { send($0) }
                        }
                        ForEach(turns) { TurnView(turn: $0) }
                        if model.isChatting && turns.last?.text.isEmpty != false {
                            TypingIndicator()
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(14)
                }
                .onChange(of: turns.last?.text) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            if let error = model.lastError {
                ErrorBanner(message: error) { model.lastError = nil }
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }
        }
    }

    private func send(_ raw: String) {
        guard !model.isChatting, let text = MessageFormatting.sendableText(raw) else { return }
        Task { await model.sendChat(text, mailID: mailID) }
    }
}

struct TurnView: View {
    let turn: ChatTurn

    var body: some View {
        switch turn.role {
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(turn.text)
                    .font(.system(size: 12.5))
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.secondary.opacity(0.12)))
            }
        case .assistant:
            let text = DraftExtractor.stripDrafts(from: turn.text)
            if !text.isEmpty {
                Text(text)
                    .font(.system(size: 12.5))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct TypingIndicator: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.3)) { context in
            let step = Int(context.date.timeIntervalSinceReferenceDate / 0.3) % 3
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(Color.secondary.opacity(i == step ? 0.8 : 0.3)).frame(width: 5, height: 5)
                }
            }
        }
        .accessibilityLabel("Pigeon écrit…")
    }
}

private struct SuggestionChips: View {
    let pick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Suggestions").font(.system(size: 11)).foregroundStyle(.secondary)
            ForEach(MessageFormatting.suggestions, id: \.self) { s in
                Button(s) { pick(s) }
                    .buttonStyle(OutlinedButtonStyle())
                    .font(.system(size: 12))
            }
        }
    }
}

/// Reply being written, shown under the original mail in the message column (Mail-style inline reply).
struct DraftSection: View {
    let model: AppModel
    let mailID: String

    private var canSend: Bool { MessageFormatting.sendableText(model.drafts[mailID] ?? "") != nil }

    private var draft: Binding<String> {
        Binding(get: { model.drafts[mailID] ?? "" }, set: { model.drafts[mailID] = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "arrowshape.turn.up.left").foregroundStyle(.secondary)
                Text(model.selectedMail.map { "Réponse à \($0.displaySender)" } ?? "Réponse")
                    .font(.system(size: 12, weight: .semibold))
                Text("· proposée par Pigeon").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            TextEditor(text: draft)
                .disabled(model.pendingSends[mailID] != nil || model.sentMessageID[mailID] != nil)
                .font(.system(size: 12.5))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 200)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.4), lineWidth: 0.75))
            if let sendAt = model.pendingSends[mailID] {
                // Mail-style undo window.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Envoi dans \(max(0, Int(sendAt.timeIntervalSince(context.date).rounded(.up)))) s…")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Annuler l'envoi") { model.cancelSend(mailID: mailID) }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                            .keyboardShortcut("z", modifiers: .command)
                    }
                }
            } else if model.sentMessageID[mailID] != nil {
                Label("Réponse envoyée", systemImage: "checkmark")
                    .font(.system(size: 12, weight: .medium))
            } else {
                HStack(spacing: 10) {
                    if model.savedDraftID[mailID] != nil {
                        Label("Brouillon enregistré", systemImage: "checkmark")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Enregistrer en brouillon") {
                        Task { await model.saveDraft(mailID: mailID) }
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .disabled(!canSend)
                    Button {
                        model.send(mailID: mailID)
                    } label: {
                        Label("Envoyer", systemImage: "paperplane")
                    }
                    .buttonStyle(InvertedButtonStyle())
                    .font(.system(size: 12, weight: .medium))
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                    .help("Envoyer la réponse (⇧⌘↩). Vous aurez 5 s pour annuler.")
                    .disabled(!canSend)
                }
            }
        }
    }
}

private struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(.secondary)
            Text(message).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
            Spacer(minLength: 4)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Masquer l'erreur")
        }
        .padding(8)
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.4), lineWidth: 0.75))
    }
}

/// Composer at the bottom of the Reply Assistant panel, like Claude desktop's.
/// It talks to the Reply Assistant of the selected mail.
public struct ChatBar: View {
    let model: AppModel
    @State private var input = ""
    @FocusState private var focused: Bool

    public init(model: AppModel) { self.model = model }

    private var onMail: Bool { model.chatScope == .mail && model.selectedMailID != nil }

    private var placeholder: String {
        onMail ? "Demandez à Pigeon à propos de ce mail…" : "Demandez à Pigeon…"
    }

    public var body: some View {
        Composer(text: $input, placeholder: placeholder, isBusy: model.isChatting) { raw in
            guard let text = MessageFormatting.sendableText(raw) else { return }
            input = ""
            if onMail, let mailID = model.selectedMailID {
                Task { await model.sendChat(text, mailID: mailID) }
            } else {
                Task { await model.ask(text) }
            }
        }
        .focused($focused)
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .background {
            // ⌘L focuses the bar from anywhere.
            Button("") { focused = true }.keyboardShortcut("l").hidden()
        }
    }
}

struct Composer: View {
    @Binding var text: String
    var placeholder = "Demandez à Pigeon…"
    let isBusy: Bool
    let send: (String) -> Void

    private var canSend: Bool { !isBusy && MessageFormatting.sendableText(text) != nil }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .lineLimit(1...6)
                .onKeyPress(.return, phases: .down) { press in
                    if press.modifiers.contains(.shift) {
                        text += "\n"
                    } else if canSend {
                        send(text)
                    }
                    return .handled
                }
            Button { send(text) } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.primary.opacity(canSend ? 1 : 0.25)))
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("Demander à Pigeon")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.secondary.opacity(0.45), lineWidth: 0.75))
    }
}

#Preview("Assistant") {
    let model = AppModel(service: MockService())
    ReplyPanel(model: model)
        .frame(width: 340, height: 640)
        .task { await model.select(mailID: "m1") }
}
