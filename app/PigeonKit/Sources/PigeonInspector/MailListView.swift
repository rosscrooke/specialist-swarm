import PigeonCore
import SwiftUI

struct MailListView: View {
    let items: [MailItem]
    let onSelect: (MailItem) -> Void
    @State private var filter: TriageAction?

    var body: some View {
        VStack(spacing: 0) {
            chips
            Divider()
            let groups = MailGrouping.groups(items, filter: filter)
            if groups.isEmpty {
                ContentUnavailableView("Aucun mail", systemImage: "tray")
            } else {
                List {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.items) { item in
                                Button { onSelect(item) } label: { MailRow(item: item) }
                                    .buttonStyle(.plain)
                            }
                        } header: {
                            Label("\(group.action.label) · \(group.items.count)", systemImage: group.action.symbol)
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("Tous", count: items.count, isOn: filter == nil) { filter = nil }
                ForEach(MailGrouping.actionOrder, id: \.self) { action in
                    let count = items.filter { $0.action == action }.count
                    if count > 0 {
                        chip(action.label, count: count, isOn: filter == action) {
                            filter = filter == action ? nil : action
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private func chip(_ title: String, count: Int, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("\(title) \(count)")
                .font(.caption)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .foregroundStyle(isOn ? Color(nsColor: .windowBackgroundColor) : Color.primary)
                .background(isOn ? Color.primary : Color.secondary.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct MailRow: View {
    let item: MailItem

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                PriorityBadge(priority: item.priority)
                Text(item.from)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Text(item.subject)
                .font(.subheadline)
                .lineLimit(1)
            if let reason = item.reason, !reason.isEmpty {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
