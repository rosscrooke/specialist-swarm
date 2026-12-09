import Foundation
import PigeonCore

/// Recency buckets shown in the sidebar, in display order.
public enum RecencyGroup: Int, CaseIterable, Identifiable, Sendable {
    case today, yesterday, lastSevenDays, older

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .today: "Aujourd'hui"
        case .yesterday: "Hier"
        case .lastSevenDays: "7 derniers jours"
        case .older: "Plus ancien"
        }
    }
}

public struct ConversationGroup: Identifiable, Hashable, Sendable {
    public let group: RecencyGroup
    public let conversations: [Conversation]
    public var id: Int { group.id }

    public init(group: RecencyGroup, conversations: [Conversation]) {
        self.group = group
        self.conversations = conversations
    }
}

public enum ConversationGrouping {
    /// Buckets conversations by `updatedAt` relative to `now`.
    /// Returns non-empty groups in display order, each sorted newest first.
    public static func group(_ conversations: [Conversation], now: Date, calendar: Calendar) -> [ConversationGroup] {
        let startOfToday = calendar.startOfDay(for: now)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
        let startOfWeek = calendar.date(byAdding: .day, value: -7, to: startOfToday) ?? startOfYesterday

        var buckets: [RecencyGroup: [Conversation]] = [:]
        for c in conversations {
            let g: RecencyGroup
            if c.updatedAt >= startOfToday { g = .today }
            else if c.updatedAt >= startOfYesterday { g = .yesterday }
            else if c.updatedAt >= startOfWeek { g = .lastSevenDays }
            else { g = .older }
            buckets[g, default: []].append(c)
        }
        return RecencyGroup.allCases.compactMap { g in
            guard let items = buckets[g], !items.isEmpty else { return nil }
            return ConversationGroup(group: g, conversations: items.sorted { $0.updatedAt > $1.updatedAt })
        }
    }

    /// Case- and diacritic-insensitive title filter; empty query keeps everything.
    public static func filter(_ conversations: [Conversation], query: String) -> [Conversation] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return conversations }
        return conversations.filter {
            $0.title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}
