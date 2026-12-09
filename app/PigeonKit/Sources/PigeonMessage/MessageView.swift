import SwiftUI
import PigeonCore

/// Detail column of the Mail layout: the selected message, Apple Mail style, monochrome.
public struct MessageView: View {
    let model: AppModel

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        Group {
            if let mail = model.selectedMail {
                MessageContent(model: model, mail: mail)
            } else if model.selectedMailID != nil {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("Aucun message sélectionné", systemImage: "envelope")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct MessageContent: View {
    let model: AppModel
    let mail: Mail

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MessageHeader(mail: mail)
                    .padding(.horizontal, 24)
                    .padding(.top, 20)
                    .padding(.bottom, 14)
                Divider()
                VStack(alignment: .leading, spacing: 20) {
                    if let decision = mail.decision {
                        AnalysisBlock(decision: decision)
                    }
                    Text(mail.body ?? mail.snippet)
                        .font(.system(size: 13))
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if model.drafts[mail.id] != nil {
                        Divider()
                        DraftSection(model: model, mailID: mail.id)
                            .id("draft")
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: model.drafts[mail.id] != nil) { _, hasDraft in
            if hasDraft { withAnimation { proxy.scrollTo("draft", anchor: .bottom) } }
        }
        }
    }
}

private struct MessageHeader: View {
    let mail: Mail

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            InitialsAvatar(initials: MessageFormatting.initials(name: mail.fromName, address: mail.fromAddr))
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(mail.displaySender)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    Text(MessageFormatting.headerDate(mail.date))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize()
                }
                if !mail.fromName.isEmpty {
                    Text(mail.fromAddr).font(.system(size: 12)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Text(mail.subject).font(.system(size: 15, weight: .semibold))
                    .padding(.top, 4)
                if let to = MessageFormatting.recipientsLine(mail.to) {
                    Text(to).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .textSelection(.enabled)
    }
}

private struct InitialsAvatar: View {
    let initials: String

    var body: some View {
        Text(initials)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 40, height: 40)
            .background(Circle().fill(Color.secondary.opacity(0.08)))
            .overlay(Circle().strokeBorder(Color.secondary.opacity(0.4), lineWidth: 0.75))
    }
}

private struct AnalysisBlock: View {
    let decision: Decision

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Rectangle().fill(Color.secondary.opacity(0.45)).frame(width: 1.5)
            VStack(alignment: .leading, spacing: 8) {
                Text("Analyse Pigeon")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        categoryLabel
                        Text("·").foregroundStyle(.tertiary)
                        priority
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        categoryLabel
                        priority
                    }
                }
                .font(.system(size: 12))
                let flags = MessageFormatting.flagLabels(for: decision)
                if !flags.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { ForEach(flags, id: \.self) { FlagCapsule(text: $0) } }
                        VStack(alignment: .leading, spacing: 4) { ForEach(flags, id: \.self) { FlagCapsule(text: $0) } }
                    }
                }
                if !decision.priorityReason.isEmpty {
                    Text(decision.priorityReason).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if !decision.summary.isEmpty {
                    Text(decision.summary).font(.system(size: 12.5)).lineSpacing(3)
                }
            }
            .textSelection(.enabled)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 2)
    }

    private var categoryLabel: some View {
        Label(decision.category.label, systemImage: decision.category.symbol).fixedSize()
    }

    private var priority: some View {
        HStack(spacing: 6) {
            Text("Priorité \(decision.priority)/100").monospacedDigit().fixedSize()
            PriorityBar(fraction: MessageFormatting.priorityFraction(decision.priority))
                .frame(width: 60)
        }
    }
}

struct PriorityBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                Capsule().fill(Color.primary).frame(width: geo.size.width * fraction)
            }
        }
        .frame(height: 3)
        .accessibilityLabel("Priorité")
        .accessibilityValue("\(Int(fraction * 100)) sur 100")
    }
}

private struct FlagCapsule: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.5), lineWidth: 0.75))
    }
}

/// Thin gray outline, primary label: the quiet secondary button of the app.
struct OutlinedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.secondary.opacity(configuration.isPressed ? 0.15 : 0)))
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.5), lineWidth: 0.75))
            .contentShape(Capsule())
    }
}

/// Primary fill, window-background label: the inverted black/white button.
struct InvertedButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.primary.opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.3)))
            .contentShape(Capsule())
    }
}

#Preview("Message") {
    let model = AppModel(service: MockService())
    MessageView(model: model)
        .frame(width: 720, height: 640)
        .task { await model.select(mailID: "m1") }
}

#Preview("Vide") {
    MessageView(model: AppModel(service: MockService()))
        .frame(width: 720, height: 480)
}
