import PigeonCore
import SwiftUI

/// Middle column: content of the selected mailbox.
public struct MailboxContent: View {
    let model: AppModel

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        Group {
            switch model.mailbox {
            case .digest: DigestPane(model: model)
            case .approvals: ApprovalsPane(model: model)
            case .actions: ActionsPane(model: model)
            case .flagged, .needsReply, .category: MailListPane(model: model)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .overlay {
            if model.isLoading && isEmpty { ProgressView().controlSize(.small) }
        }
    }

    private var isEmpty: Bool {
        switch model.mailbox {
        case .digest: model.digest == nil
        case .approvals: model.approvals.isEmpty
        case .actions: model.actions.isEmpty
        case .flagged, .needsReply, .category: model.mails.isEmpty
        }
    }
}

// MARK: Header

struct PaneHeader: View {
    let title: String
    let subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.title3.weight(.semibold))
            if let subtitle {
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }
}

// MARK: Mail list

struct MailListPane: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: MailboxFormatting.title(of: model.mailbox),
                       subtitle: MailboxFormatting.messageCount(model.mails.count))
            Divider()
            if model.mails.isEmpty && !model.isLoading {
                ContentUnavailableView("Aucun message", systemImage: "tray")
            } else {
                ScrollView {
                    MailList(mails: model.mails, selectedID: model.selectedMailID) { id in
                        Task { await model.select(mailID: id) }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }
}

// MARK: Digest

struct DigestPane: View {
    let model: AppModel

    var body: some View {
        if let digest = model.digest {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Résumé du jour").font(.title2.weight(.semibold))
                        if let finished = digest.finishedAt {
                            Text("Tri effectué à \(MailboxFormatting.time(finished))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(MailboxFormatting.blocks(fromMarkdown: digest.digest).enumerated()), id: \.offset) { _, block in
                            blockView(block)
                        }
                    }
                    .textSelection(.enabled)
                    AutopilotSummary(model: model)
                    if !digest.flagged.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Importants aujourd'hui")
                                .font(.headline)
                                .padding(.top, 6)
                            Divider()
                            MailList(mails: digest.flagged, selectedID: model.selectedMailID) { id in
                                Task { await model.select(mailID: id) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        } else if !model.isLoading {
            ContentUnavailableView("Aucun tri pour l'instant", systemImage: "sun.horizon",
                                   description: Text("Lancez un tri pour obtenir le résumé du jour."))
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private func blockView(_ block: MailboxFormatting.Block) -> some View {
        switch block {
        case .paragraph(let s):
            Text(MailboxFormatting.attributed(s)).lineSpacing(2)
        case .heading(let s):
            Text(MailboxFormatting.attributed(s)).font(.headline)
        case .bullet(let s):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(.secondary)
                Text(MailboxFormatting.attributed(s)).lineSpacing(2)
            }
        }
    }
}

// MARK: Approvals

struct ApprovalsPane: View {
    let model: AppModel
    @State private var selection: Set<Int> = []

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "À approuver", subtitle: approvalCount)
            Divider()
            if model.approvals.isEmpty && !model.isLoading {
                ContentUnavailableView("Rien à approuver", systemImage: "checkmark.seal")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                        ForEach(ApprovalBatches.groups(model.approvals), id: \.kind) { group in
                            Section {
                                ForEach(group.items) { approval in
                                    ApprovalRow(
                                        approval: approval,
                                        mail: model.mails.first { $0.id == approval.mailID },
                                        autoReason: autoReason(approval),
                                        isSelected: selection.contains(approval.id),
                                        onToggle: { toggle(approval.id) }
                                    ) { approve in
                                        selection.remove(approval.id)
                                        Task { await model.resolve(approval, approve: approve) }
                                    }
                                    Divider().padding(.leading, 44)
                                }
                            } header: {
                                batchHeader(group)
                            }
                        }
                    }
                }
                if !selection.isEmpty { selectionBar }
            }
        }
        .disabled(model.isResolvingBatch)
        .onChange(of: model.approvals) { selection.formIntersection(model.approvals.map(\.id)) }
    }

    /// Section header with one-click batch actions, e.g. "Suppressions · 5   Tout refuser  Tout approuver".
    private func batchHeader(_ group: ApprovalBatches.Group) -> some View {
        HStack(spacing: 10) {
            Button { toggleAll(group) } label: {
                Image(systemName: group.items.allSatisfy { selection.contains($0.id) } ? "checkmark.circle.fill" : "circle")
            }
            .buttonStyle(.plain)
            .help("Tout sélectionner")
            Text("\(ApprovalBatches.title(group.kind)) · \(group.items.count)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Tout refuser") { resolve(group.items, approve: false) }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button { resolve(group.items, approve: true) } label: {
                InvertedCapsule(text: "Tout approuver")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.background)
        .overlay(alignment: .bottom) { Divider() }
    }

    /// Bottom bar for an arbitrary selection, like Mail's multi-selection.
    private var selectionBar: some View {
        let selected = model.approvals.filter { selection.contains($0.id) }
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                if model.isResolvingBatch { ProgressView().controlSize(.small) }
                Text(selected.count == 1 ? "1 sélectionnée" : "\(selected.count) sélectionnées")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Désélectionner") { selection.removeAll() }
                    .buttonStyle(.borderless)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Refuser") { resolve(selected, approve: false) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                Button { resolve(selected, approve: true) } label: {
                    InvertedCapsule(text: "Approuver la sélection")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(.background)
    }

    /// Why the autopilot left this one to the user (nil if it would act).
    private func autoReason(_ approval: Approval) -> String? {
        if case let .ask(reason) = model.policy.verdict(for: approval, mail: model.mails.first { $0.id == approval.mailID }) {
            return reason
        }
        return nil
    }

    private func toggle(_ id: Int) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    private func toggleAll(_ group: ApprovalBatches.Group) {
        let ids = Set(group.items.map(\.id))
        if ids.isSubset(of: selection) { selection.subtract(ids) } else { selection.formUnion(ids) }
    }

    private func resolve(_ batch: [Approval], approve: Bool) {
        selection.subtract(batch.map(\.id))
        Task { await model.resolve(batch: batch, approve: approve) }
    }

    private var approvalCount: String {
        let n = model.approvals.count
        return n == 1 ? "1 décision en attente" : "\(n) décisions en attente"
    }
}

/// Groups pending approvals into batches by kind (deletes first).
public enum ApprovalBatches {
    public struct Group: Sendable {
        public let kind: Approval.Kind
        public let items: [Approval]
    }

    public static func groups(_ approvals: [Approval]) -> [Group] {
        [Approval.Kind.delete, .unsubscribe].compactMap { kind in
            let items = approvals.filter { $0.kind == kind }
            return items.isEmpty ? nil : Group(kind: kind, items: items)
        }
    }

    public static func title(_ kind: Approval.Kind) -> String {
        kind == .delete ? "Suppressions" : "Désinscriptions"
    }
}

struct InvertedCapsule: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(.primary))
    }
}

struct ApprovalRow: View {
    let approval: Approval
    let mail: Mail?
    let autoReason: String?
    let isSelected: Bool
    let onToggle: () -> Void
    let onResolve: (Bool) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: onToggle) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(isSelected ? .primary : .tertiary)
            }
            .buttonStyle(.plain)
            .frame(width: 22)
            .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(approval.kind == .delete ? "Supprimer" : "Se désinscrire")
                    .font(.body.weight(.semibold))
                if let mail {
                    Text(mail.displaySender).font(.callout).lineLimit(1)
                    Text(mail.subject).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text(approval.mailID).font(.callout.monospaced()).foregroundStyle(.secondary)
                }
                ForEach(approval.reasons, id: \.self) { reason in
                    Text(reason).font(.caption).foregroundStyle(.secondary)
                }
                if let decision = mail?.decision, let confidence = AutonomyPolicy.confidence(of: decision) {
                    Text("Confiance \(AutonomyPolicy.percent(confidence))")
                        .font(.caption.weight(.medium))
                }
                if let autoReason {
                    Label("Laissé à votre avis : \(autoReason)", systemImage: "hand.raised")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                Button("Refuser") { onResolve(false) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                Button { onResolve(true) } label: {
                    InvertedCapsule(text: "Approuver")
                }
                .buttonStyle(.plain)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: Journal

struct ActionsPane: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "Journal", subtitle: nil)
            Divider()
            if model.actions.isEmpty && !model.isLoading {
                ContentUnavailableView("Aucune action", systemImage: "list.bullet.rectangle")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.actions) { record in
                            ActionRow(record: record)
                            Divider().padding(.leading, 14)
                        }
                    }
                }
            }
        }
    }
}

struct ActionRow: View {
    let record: ActionRecord

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(MailboxFormatting.time(record.createdAt))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(MailboxFormatting.humanize(action: record.action)).font(.callout)
                if !record.detail.isEmpty {
                    Text(record.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            statusGlyph
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var statusGlyph: some View {
        switch record.status {
        case .ok: Image(systemName: "checkmark").foregroundStyle(.secondary)
        case .failed: Image(systemName: "exclamationmark.triangle").foregroundStyle(.primary)
        case .skipped: Image(systemName: "minus").foregroundStyle(.tertiary)
        }
    }
}

#Preview("Importants") {
    let model = AppModel(service: MockService())
    NavigationSplitView {
        MailboxSidebar(model: model)
    } content: {
        MailboxContent(model: model)
    } detail: {
        Text("Message")
    }
    .task { await model.open(.flagged) }
    .frame(width: 1000, height: 600)
}

#Preview("Résumé") {
    let model = AppModel(service: MockService())
    NavigationSplitView {
        MailboxSidebar(model: model)
    } content: {
        MailboxContent(model: model)
    } detail: {
        Text("Message")
    }
    .frame(width: 1000, height: 600)
}
