import PigeonCore
import SwiftUI

/// Apple Mail–style message row.
struct MailRow: View {
    let mail: Mail

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Circle()
                .fill(.primary)
                .frame(width: 7, height: 7)
                .opacity(mail.decision?.flagToday == true ? 1 : 0)
                .padding(.top, 5)
                .frame(width: 12)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(mail.displaySender)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if (mail.decision?.priority ?? 0) >= 80 {
                        Image(systemName: "flag.fill")
                            .font(.caption2)
                            .foregroundStyle(.primary)
                    }
                    Text(MailboxFormatting.listDate(mail.date))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Text(mail.subject)
                    .font(.callout)
                    .lineLimit(1)
                Text(MailboxFormatting.preview(of: mail))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: false)
            }
        }
        .padding(.vertical, 8)
        .padding(.trailing, 12)
        .padding(.leading, 4)
        .contentShape(Rectangle())
    }
}

/// Mail rows with hairline separators and a subtle gray selection fill.
struct MailList: View {
    let mails: [Mail]
    let selectedID: String?
    let onSelect: (String) -> Void

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(mails) { mail in
                let selected = mail.id == selectedID
                VStack(spacing: 0) {
                    MailRow(mail: mail)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.secondary.opacity(selected ? 0.18 : 0))
                                .padding(.horizontal, 4)
                        )
                        .onTapGesture { onSelect(mail.id) }
                    Divider().padding(.leading, 22)
                }
                .id(mail.id)
            }
        }
    }
}
