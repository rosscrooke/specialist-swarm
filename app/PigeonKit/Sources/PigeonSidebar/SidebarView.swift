import SwiftUI
import PigeonCore

/// Left column: new discussion, summary entry, search, conversations grouped by recency.
public struct SidebarView: View {
    private enum Item: Hashable {
        case summary
        case conversation(String)
    }

    @Bindable private var model: AppModel
    @State private var query = ""
    @State private var isRefreshing = false
    @State private var pendingDeletion: Conversation?

    public init(model: AppModel) {
        self.model = model
    }

    private var selection: Binding<Item?> {
        Binding(
            get: { model.selectedConversationID.map(Item.conversation) ?? .summary },
            set: { newValue in
                switch newValue {
                case .summary, nil:
                    guard model.selectedConversationID != nil else { return }
                    Task { await model.select(nil) }
                case let .conversation(id):
                    guard id != model.selectedConversationID else { return }
                    Task { await model.select(id) }
                }
            }
        )
    }

    private var groups: [ConversationGroup] {
        ConversationGrouping.group(
            ConversationGrouping.filter(model.conversations, query: query),
            now: .now,
            calendar: .current
        )
    }

    public var body: some View {
        List(selection: selection) {
            Section {
                Button {
                    Task { await model.newConversation() }
                } label: {
                    Label("Nouvelle discussion", systemImage: "square.and.pencil")
                }
                .buttonStyle(.plain)

                Label("Résumé", systemImage: "tray.full")
                    .tag(Item.summary)
            }

            ForEach(groups) { group in
                Section(group.group.title) {
                    ForEach(group.conversations) { conversation in
                        Text(conversation.title)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .tag(Item.conversation(conversation.id))
                            .contextMenu {
                                Button("Supprimer", systemImage: "trash", role: .destructive) {
                                    pendingDeletion = conversation
                                }
                            }
                    }
                }
            }

            if groups.isEmpty, !query.isEmpty {
                Text("Aucune discussion")
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $query, placement: .sidebar, prompt: "Rechercher")
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await refresh() }
                } label: {
                    Label("Actualiser", systemImage: "arrow.clockwise")
                }
                .disabled(isRefreshing)
                .help("Actualiser les discussions")
            }
        }
        .onDeleteCommand {
            // ⌫ on the selected conversation, like Claude desktop
            pendingDeletion = model.conversations.first { $0.id == model.selectedConversationID }
        }
        .confirmationDialog(
            "Supprimer la discussion ?",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            presenting: pendingDeletion
        ) { conversation in
            Button("Supprimer", role: .destructive) {
                Task { await model.deleteConversation(conversation.id) }
            }
            Button("Annuler", role: .cancel) {}
        } message: { conversation in
            Text("« \(conversation.title) » sera définitivement supprimée.")
        }
        .refreshable { await refresh() }
        .task { await refresh() }
    }

    private func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        await model.refreshConversations()
    }
}

#Preview {
    NavigationSplitView {
        SidebarView(model: AppModel(backend: MockBackend()))
            .navigationSplitViewColumnWidth(min: 200, ideal: 240)
    } detail: {
        Text("Détail")
    }
    .frame(width: 700, height: 500)
}
