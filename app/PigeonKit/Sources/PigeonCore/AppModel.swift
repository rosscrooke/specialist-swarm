import Foundation
import Observation

/// Shared UI state. Every section reads/writes this; only the app shell creates it.
@MainActor
@Observable
public final class AppModel {
    public let service: PigeonService

    // Navigation (Mail-like: mailbox → list → message)
    public var mailbox: Mailbox = .digest
    public var selectedMailID: String?

    // Data
    public var digest: Digest?
    public var mails: [Mail] = []
    /// Full mail (with body) of the selection.
    public var selectedMail: Mail?
    public var approvals: [Approval] = []
    public var actions: [ActionRecord] = []
    /// Badge counts for the sidebar.
    public var counts: [Mailbox: Int] = [:]

    // Status
    public var isLoading = false
    public var isRunning = false
    public var isResolvingBatch = false
    public var lastRun: RunSummary?
    public var lastError: String?

    // Assistant (right-hand panel): general conversation, or the Reply Assistant of one mail
    public enum ChatScope: Hashable, Sendable { case general, mail }
    public var chatScope: ChatScope = .general
    public var generalChat: [ChatTurn] = []
    /// Every mail, for the assistant's cards (independent of the open mailbox).
    public var allMails: [Mail] = []
    public var isReplyPanelOpen = true
    public var chat: [String: [ChatTurn]] = [:]
    public var drafts: [String: String] = [:]
    public var isChatting = false
    public var savedDraftID: [String: String] = [:]
    /// Replies waiting out the undo window, by mail id → send time.
    public var pendingSends: [String: Date] = [:]
    public var sentMessageID: [String: String] = [:]
    /// Like Mail's "Annuler l'envoi". Tests set it to zero.
    public var undoSendDelay: Duration = .seconds(5)
    private var sendTasks: [String: Task<Void, Never>] = [:]

    // Autopilot
    public var policy: AutonomyPolicy
    /// What Pigeon did alone during this session, newest first.
    public var autoLog: [AutoAction] = []

    public init(service: PigeonService, policy: AutonomyPolicy = .assisted) {
        self.service = service
        self.policy = policy
    }

    // MARK: Loading

    /// Reloads the current mailbox and the sidebar counts.
    public func reload() async {
        isLoading = true
        defer { isLoading = false }
        do {
            switch mailbox {
            case .digest: digest = try await service.digestToday()
            case .flagged: mails = try await service.mails(flagged: true, category: nil)
            case .needsReply: mails = try await service.mails(flagged: nil, category: nil).filter { $0.decision?.needsReply == true }
            case .category(let c): mails = try await service.mails(flagged: nil, category: c)
            case .approvals:
                approvals = try await service.approvals()
                // Approval rows show the mail's sender and subject.
                mails = try await service.mails(flagged: nil, category: nil)
            case .actions: actions = try await service.actions(limit: 200)
            }
            try await refreshCounts()
        } catch { lastError = error.localizedDescription }
    }

    private func refreshCounts() async throws {
        let all = try await service.mails(flagged: nil, category: nil)
        var c: [Mailbox: Int] = [
            .flagged: all.filter { $0.decision?.flagToday == true }.count,
            .needsReply: all.filter { $0.decision?.needsReply == true }.count,
            .approvals: try await service.approvals().count,
        ]
        for cat in Category.allCases { c[.category(cat)] = all.filter { $0.decision?.category == cat }.count }
        counts = c
    }

    public func open(_ box: Mailbox) async {
        mailbox = box
        selectedMailID = nil
        selectedMail = nil
        await reload()
    }

    public func select(mailID: String?) async {
        selectedMailID = mailID
        selectedMail = nil
        guard let mailID else { return }
        do { selectedMail = try await service.mail(id: mailID) }
        catch { lastError = error.localizedDescription }
    }

    // MARK: Actions

    public func resolve(_ approval: Approval, approve: Bool) async {
        do {
            _ = try await service.resolveApproval(id: approval.id, approve: approve)
            approvals.removeAll { $0.id == approval.id }
            counts[.approvals] = approvals.count
        } catch { lastError = error.localizedDescription }
    }

    /// Batch approve/reject. The API has no batch endpoint: one request per approval, run concurrently.
    /// Successes leave the list; failures stay and are reported in `lastError`.
    public func resolve(batch: [Approval], approve: Bool) async {
        guard !batch.isEmpty else { return }
        isResolvingBatch = true
        defer { isResolvingBatch = false }
        let service = service
        let results = await withTaskGroup(of: (Int, Bool).self) { group in
            for approval in batch {
                group.addTask {
                    do { _ = try await service.resolveApproval(id: approval.id, approve: approve); return (approval.id, true) }
                    catch { return (approval.id, false) }
                }
            }
            var collected: [(Int, Bool)] = []
            for await result in group { collected.append(result) }
            return collected
        }
        let done = Set(results.filter(\.1).map(\.0))
        approvals.removeAll { done.contains($0.id) }
        counts[.approvals] = approvals.count
        let failed = results.count - done.count
        if failed > 0 { lastError = "\(failed) décision(s) sur \(results.count) n'ont pas pu être appliquées." }
    }

    public func runTriage(dryRun: Bool) async {
        isRunning = true
        defer { isRunning = false }
        do {
            lastRun = try await service.startRun(dryRun: dryRun)
            await autopilot()
            await reload()
        } catch { lastError = error.localizedDescription }
    }

    /// Resolves every pending approval the policy allows, then prepares drafts if enabled.
    /// Everything it does lands in `autoLog`; the rest stays in "À approuver".
    public func autopilot() async {
        do {
            let pending = try await service.approvals()
            let all = try await service.mails(flagged: nil, category: nil)
            let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var accepted: [(Approval, Double)] = []
            for approval in pending {
                if case let .act(confidence) = policy.verdict(for: approval, mail: byID[approval.mailID]) {
                    accepted.append((approval, confidence))
                }
            }
            approvals = pending
            await resolve(batch: accepted.map(\.0), approve: true)
            let resolved = Set(pending.map(\.id)).subtracting(approvals.map(\.id))
            for (approval, confidence) in accepted where resolved.contains(approval.id) {
                let mail = byID[approval.mailID]
                autoLog.insert(AutoAction(kind: approval.kind == .delete ? .deleted : .unsubscribed, mailID: approval.mailID,
                                          sender: mail?.displaySender ?? approval.mailID, subject: mail?.subject ?? "",
                                          confidence: confidence), at: 0)
            }
            if policy.autoDrafts {
                for mail in all where mail.decision?.needsReply == true && drafts[mail.id] == nil {
                    await sendChat("Propose une réponse à ce mail.", mailID: mail.id)
                    if drafts[mail.id] != nil {
                        autoLog.insert(AutoAction(kind: .drafted, mailID: mail.id, sender: mail.displaySender,
                                                  subject: mail.subject, confidence: nil), at: 0)
                    }
                }
            }
        } catch { lastError = error.localizedDescription }
    }

    // MARK: Reply Assistant

    public func sendChat(_ message: String, mailID: String) async {
        isChatting = true
        defer { isChatting = false }
        chat[mailID, default: []].append(ChatTurn(role: .user, text: message))
        let reply = ChatTurn(role: .assistant, text: "")
        chat[mailID, default: []].append(reply)
        do {
            for try await chunk in service.chat(mailID: mailID, message: message) {
                guard let i = chat[mailID]?.firstIndex(where: { $0.id == reply.id }) else { break }
                chat[mailID]?[i].text += chunk
            }
            if let text = chat[mailID]?.last?.text, let draft = DraftExtractor.lastDraft(in: text) {
                drafts[mailID] = draft
            }
        } catch { lastError = error.localizedDescription }
    }

    /// Schedules the reply; it leaves after `undoSendDelay` unless `cancelSend` is called.
    public func send(mailID: String) {
        guard let body = drafts[mailID]?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty,
              pendingSends[mailID] == nil, sentMessageID[mailID] == nil else { return }
        let delay = undoSendDelay
        pendingSends[mailID] = .now.addingTimeInterval(Double(delay.components.seconds))
        sendTasks[mailID] = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            await self.deliver(mailID: mailID, body: body)
        }
    }

    public func cancelSend(mailID: String) {
        sendTasks[mailID]?.cancel()
        sendTasks[mailID] = nil
        pendingSends[mailID] = nil
    }

    /// Waits for a scheduled send to finish (tests, app shutdown).
    public func waitForSend(mailID: String) async {
        await sendTasks[mailID]?.value
    }

    private func deliver(mailID: String, body: String) async {
        defer {
            pendingSends[mailID] = nil
            sendTasks[mailID] = nil
        }
        do { sentMessageID[mailID] = try await service.sendReply(mailID: mailID, body: body) }
        catch { lastError = error.localizedDescription }
    }

    /// General question to Pigeon (summary, trash, what to delete or answer).
    public func ask(_ message: String) async {
        isChatting = true
        defer { isChatting = false }
        generalChat.append(ChatTurn(role: .user, text: message))
        let reply = ChatTurn(role: .assistant, text: "")
        generalChat.append(reply)
        do {
            for try await chunk in service.ask(message, mailID: nil) {
                guard let i = generalChat.firstIndex(where: { $0.id == reply.id }) else { break }
                generalChat[i].text += chunk
            }
            // Cards reference approvals and mails: make sure they are loaded.
            approvals = try await service.approvals()
            allMails = try await service.mails(flagged: nil, category: nil)
        } catch { lastError = error.localizedDescription }
    }

    /// From a card: open the mail and ask its Reply Assistant for a draft.
    public func replyFromAssistant(mailID: String) async {
        await select(mailID: mailID)
        chatScope = .mail
        isReplyPanelOpen = true
        if drafts[mailID] == nil { await sendChat("Propose une réponse à ce mail.", mailID: mailID) }
    }

    public func saveDraft(mailID: String) async {
        guard let body = drafts[mailID], !body.isEmpty else { return }
        do { savedDraftID[mailID] = try await service.saveDraft(mailID: mailID, body: body) }
        catch { lastError = error.localizedDescription }
    }
}
