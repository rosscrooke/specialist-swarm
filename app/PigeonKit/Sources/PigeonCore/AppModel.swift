import Foundation
import Observation

/// Shared UI state. Every section reads/writes this; only the app shell creates it.
@MainActor
@Observable
public final class AppModel {
    public let backend: AgentBackend

    public var conversations: [Conversation] = []
    public var selectedConversationID: String?
    /// Messages of the selected conversation.
    public var messages: [ChatMessage] = []
    /// Live sub-agent activity for the current turn ("Triage Agent running…").
    public var activity: [String] = []
    public var isSending = false
    public var lastError: String?

    /// Latest triage received in any conversation; feeds the summary home tiles.
    public var lastTriage: [MailItem] = []

    public var isInspectorOpen = false
    public var inspectorContent: InspectorContent?

    public init(backend: AgentBackend) {
        self.backend = backend
    }

    public func openInspector(_ content: InspectorContent) {
        inspectorContent = content
        isInspectorOpen = true
    }

    public func refreshConversations() async {
        do { conversations = try await backend.listConversations() }
        catch { lastError = error.localizedDescription }
    }

    public func select(_ id: String?) async {
        selectedConversationID = id
        messages = []
        activity = []
        guard let id else { return }
        do {
            let events = try await backend.history(conversationID: id)
            var reducer = EventReducer()
            for e in events { reducer.apply(e) }
            messages = reducer.messages
        } catch { lastError = error.localizedDescription }
    }

    public func newConversation(title: String = "Nouvelle discussion") async {
        do {
            let c = try await backend.createConversation(title: title)
            conversations.insert(c, at: 0)
            await select(c.id)
        } catch { lastError = error.localizedDescription }
    }

    public func deleteConversation(_ id: String) async {
        do {
            try await backend.deleteConversation(id: id)
            conversations.removeAll { $0.id == id }
            if selectedConversationID == id { await select(nil) }
        } catch { lastError = error.localizedDescription }
    }

    /// Sends `text` in the selected conversation (creates one if none) and streams the reply.
    public func send(_ text: String) async {
        if selectedConversationID == nil { await newConversation(title: String(text.prefix(60))) }
        guard let id = selectedConversationID else { return }
        isSending = true
        activity = []
        defer { isSending = false }
        var reducer = EventReducer(messages: messages)
        reducer.appendUser(text)
        messages = reducer.messages
        do {
            for try await event in backend.send(text, conversationID: id) {
                reducer.apply(event)
                messages = reducer.messages
                activity = reducer.activity
                if case .idle = event { break }
            }
            let items = messages.last(where: { $0.role == .agent }).map { TriageParser.mailItems(in: $0.text) } ?? []
            if !items.isEmpty {
                lastTriage = items
                openInspector(.mailList(items))
            }
        } catch {
            lastError = error.localizedDescription
        }
    }
}

/// Folds AgentEvents into chat messages.
public struct EventReducer: Sendable {
    public private(set) var messages: [ChatMessage]
    public private(set) var activity: [String] = []

    public init(messages: [ChatMessage] = []) { self.messages = messages }

    public mutating func appendUser(_ text: String) {
        messages.append(ChatMessage(role: .user, text: text))
    }

    public mutating func apply(_ event: AgentEvent) {
        switch event {
        case let .userMessage(id, text):
            messages.append(ChatMessage(id: id, role: .user, text: text))
        case let .agentText(id, text):
            if let last = messages.last, last.role == .agent, last.id == id {
                messages[messages.count - 1].text += text
            } else {
                messages.append(ChatMessage(id: id, role: .agent, text: text))
            }
        case let .threadCreated(name): activity.append("\(name) lancé")
        case let .delegated(to): activity.append("→ \(to)")
        case let .replied(from): activity.append("← \(from)")
        case let .toolUse(name): activity.append("outil : \(name)")
        case let .error(message):
            messages.append(ChatMessage(role: .system, text: message))
        case .running, .idle, .other: break
        }
    }
}
