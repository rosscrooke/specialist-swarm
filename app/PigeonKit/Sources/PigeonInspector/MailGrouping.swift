import PigeonCore

/// One section of the mail list: every item sharing a triage action.
public struct MailGroup: Identifiable, Hashable, Sendable {
    public let action: TriageAction
    public let items: [MailItem]
    public var id: TriageAction { action }

    public init(action: TriageAction, items: [MailItem]) {
        self.action = action
        self.items = items
    }
}

public enum MailGrouping {
    /// Display order of the triage sections.
    public static let actionOrder: [TriageAction] = [.reply, .review, .archive, .delete, .other]

    /// Groups `items` by action in `actionOrder`, keeps only `filter` when given,
    /// sorts each group by priority (highest first), and drops empty groups.
    /// Items of equal priority keep their input order.
    public static func groups(_ items: [MailItem], filter: TriageAction? = nil) -> [MailGroup] {
        actionOrder.compactMap { action in
            guard filter == nil || filter == action else { return nil }
            let matching = items.enumerated()
                .filter { $0.element.action == action }
                .sorted { a, b in
                    a.element.priority != b.element.priority
                        ? a.element.priority > b.element.priority
                        : a.offset < b.offset
                }
                .map(\.element)
            return matching.isEmpty ? nil : MailGroup(action: action, items: matching)
        }
    }
}
