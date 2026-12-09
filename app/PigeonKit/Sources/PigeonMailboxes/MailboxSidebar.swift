import PigeonCore
import SwiftUI

/// Left column, like Mail's mailboxes list.
public struct MailboxSidebar: View {
    let model: AppModel

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        List(selection: selection) {
            Section("Pigeon") {
                row(.digest)
                row(.flagged)
                row(.needsReply)
                row(.approvals)
            }
            Section("Catégories") {
                ForEach(Category.allCases) { row(.category($0)) }
            }
            Section("Activité") {
                row(.actions)
            }
        }
        .listStyle(.sidebar)
        .task { await model.reload() }
    }

    private var selection: Binding<Mailbox?> {
        Binding(
            get: { model.mailbox },
            set: { box in
                guard let box, box != model.mailbox else { return }
                Task { await model.open(box) }
            }
        )
    }

    private func row(_ box: Mailbox) -> some View {
        Label {
            HStack {
                Text(MailboxFormatting.title(of: box))
                Spacer(minLength: 4)
                if let n = model.counts[box], n > 0 {
                    Text("\(n)")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: MailboxFormatting.symbol(of: box))
                .foregroundStyle(.secondary)
        }
        .tag(box)
    }
}

#Preview {
    NavigationSplitView {
        MailboxSidebar(model: AppModel(service: MockService()))
    } detail: {
        Text("Détail")
    }
    .frame(width: 800, height: 520)
}
