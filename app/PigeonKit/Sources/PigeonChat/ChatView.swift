import SwiftUI
import PigeonCore

/// Center column: transcript, live activity, error banner and composer.
public struct ChatView: View {
    private let model: AppModel
    private static let maxWidth: CGFloat = 720
    private static let bottomID = "chat-bottom"

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        ForEach(model.messages) { message in
                            MessageRow(message: message, model: model)
                        }
                        if model.isSending { ActivityLine(activity: model.activity.last) }
                        Color.clear.frame(height: 1).id(Self.bottomID)
                    }
                    .frame(maxWidth: Self.maxWidth)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: model.messages.last?.text) { scrollToBottom(proxy) }
                .onChange(of: model.messages.count) { scrollToBottom(proxy) }
                .onChange(of: model.isSending) { scrollToBottom(proxy) }
            }

            VStack(spacing: 8) {
                if let error = model.lastError {
                    ErrorBanner(message: error) { model.lastError = nil }
                }
                ComposerView(model: model)
            }
            .frame(maxWidth: Self.maxWidth)
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
    }
}

struct MessageRow: View {
    let message: ChatMessage
    let model: AppModel

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 80)
                Text(message.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            }
        case .agent:
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(ChatSegmenter.segments(of: message.text).enumerated()), id: \.offset) { _, segment in
                    switch segment {
                    case let .markdown(text): MarkdownView(text: text)
                    case let .triage(items):
                        TriageCard(items: items) { model.openInspector(.mailList(items)) }
                    case .triagePending:
                        Label("Tri en cours…", systemImage: "tray.full").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .system:
            Text(message.text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

struct TriageCard: View {
    let items: [MailItem]
    let open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "tray.full")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text("Tri des mails").font(.headline)
                Text(ChatSegmenter.summary(of: items))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Ouvrir", action: open)
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor)))
    }
}

struct ActivityLine: View {
    let activity: String?

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(activity ?? "Pigeon réfléchit…")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.primary)
            Text(message).font(.callout).textSelection(.enabled)
            Spacer(minLength: 8)
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("Fermer")
                .accessibilityLabel("Fermer")
        }
        .padding(10)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

#Preview("Conversation") {
    @Previewable @State var model = AppModel(backend: MockBackend())
    ChatView(model: model)
        .frame(width: 800, height: 700)
        .task { await model.select("mock-1") }
}

#Preview("Composer") {
    ComposerView(model: AppModel(backend: MockBackend()))
        .padding()
        .frame(width: 600)
}
