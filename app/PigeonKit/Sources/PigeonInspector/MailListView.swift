import PigeonCore
import SwiftUI

/// Apple Mail–style list: plain rows, hairline separators, black/gray only.
struct MailListView: View {
    let items: [MailItem]
    let onSelect: (MailItem) -> Void
    @State private var filter: TriageAction?

    var body: some View {
        VStack(spacing: 0) {
            filters
            Divider()
            let groups = MailGrouping.groups(items, filter: filter)
            if groups.isEmpty {
                ContentUnavailableView("Aucun mail", systemImage: "tray")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                        ForEach(groups) { group in
                            Section {
                                ForEach(group.items) { item in
                                    Button { onSelect(item) } label: { MailRow(item: item) }
                                        .buttonStyle(.plain)
                                    Divider().padding(.leading, 56)
                                }
                            } header: {
                                sectionHeader(group)
                            }
                        }
                    }
                }
            }
        }
    }

    private func sectionHeader(_ group: MailGroup) -> some View {
        HStack {
            Text(group.action.label)
            Spacer()
            Text("\(group.items.count)")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .background(.background)
    }

    /// Icon filters, like Mail's category buttons: outlined, selected one filled black.
    private var filters: some View {
        HStack(spacing: 6) {
            filterButton(symbol: "tray.full", help: "Tous", isOn: filter == nil) { filter = nil }
            ForEach(MailGrouping.actionOrder, id: \.self) { action in
                if items.contains(where: { $0.action == action }) {
                    filterButton(symbol: action.symbol, help: action.label, isOn: filter == action) {
                        filter = filter == action ? nil : action
                    }
                }
            }
            Spacer()
            Text("\(items.count) messages")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func filterButton(symbol: String, help: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .frame(width: 34, height: 24)
                .foregroundStyle(isOn ? Color(nsColor: .windowBackgroundColor) : Color.secondary)
                .background(isOn ? Color.primary : Color.clear, in: Capsule())
                .overlay(Capsule().stroke(Color.secondary.opacity(isOn ? 0 : 0.35), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct MailRow: View {
    let item: MailItem

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Leading marker column: black dot for high/urgent, like Mail's unread dot.
            Circle()
                .fill(item.priority.isFlagged ? Color.primary : Color.clear)
                .frame(width: 6, height: 6)
                .padding(.top, 13)
            SenderAvatar(sender: item.from)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.from)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if let date = item.receivedAt {
                        Text(MailDate.short(date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(item.subject)
                    .font(.callout)
                    .lineLimit(1)
                if let preview = item.snippet ?? item.reason, !preview.isEmpty {
                    Text(preview)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

/// "14:53", "hier", "05/12/2026" — Mail's list date format.
enum MailDate {
    static func short(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(date) { return "hier" }
        return date.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year())
    }
}
