import SwiftUI
import PigeonCore

/// Claude-desktop-style composer: Return sends, Shift+Return inserts a newline.
public struct ComposerView: View {
    private let model: AppModel
    private let placeholder: String
    @State private var text = ""
    @FocusState private var focused: Bool

    public init(model: AppModel, placeholder: String = "Répondre à Pigeon…") {
        self.model = model
        self.placeholder = placeholder
    }

    private var canSend: Bool {
        !model.isSending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.body)
                .lineLimit(1...10)
                .focused($focused)
                .onKeyPress(.return, phases: .down) { press in
                    if press.modifiers.contains(.shift) || press.modifiers.contains(.option) {
                        text += "\n"
                        return .handled
                    }
                    submit()
                    return .handled
                }
                .padding(.vertical, 6)

            Button(action: submit) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 28, height: 28)
                    .foregroundStyle(canSend ? Color(nsColor: .windowBackgroundColor) : Color.secondary)
                    .background(canSend ? Color.primary : Color.secondary.opacity(0.2), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .help("Envoyer (↩)")
            .accessibilityLabel("Envoyer")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color(nsColor: .separatorColor)))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onAppear { focused = true }
    }

    private func submit() {
        guard canSend else { return }
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        Task { await model.send(message) }
    }
}
