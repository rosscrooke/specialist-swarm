import PigeonCore
import SwiftUI

/// Right-hand panel content (the shell hosts it with `.inspector(isPresented:)`).
public struct InspectorView: View {
    @Bindable private var model: AppModel
    /// Mail opened from the list (in-panel navigation).
    @State private var drilledMail: MailItem?

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: model.inspectorContent) { drilledMail = nil }
    }

    private var title: String {
        if let drilledMail { return drilledMail.subject }
        switch model.inspectorContent {
        case .mailList(let items): return "Tri des mails (\(items.count))"
        case .mail(let item): return item.subject
        case .markdown(let title, _): return title
        case nil: return "Aperçu"
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if drilledMail != nil {
                Button {
                    drilledMail = nil
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.borderless)
                .help("Retour à la liste")
            }
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Button {
                model.isInspectorOpen = false
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.cancelAction)
            .help("Fermer")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var content: some View {
        if let drilledMail {
            MailDetailView(model: model, item: drilledMail)
        } else {
            switch model.inspectorContent {
            case .mailList(let items):
                MailListView(items: items) { drilledMail = $0 }
            case .mail(let item):
                MailDetailView(model: model, item: item)
            case .markdown(_, let body):
                MarkdownView(markdown: body)
            case nil:
                ContentUnavailableView("Rien à afficher", systemImage: "sidebar.right")
            }
        }
    }
}

#Preview("Liste") {
    let model = AppModel(backend: MockBackend())
    model.openInspector(.mailList(TriageParser.mailItems(in: MockBackend.sampleReply)))
    return InspectorView(model: model).frame(width: 380, height: 640)
}

#Preview("Mail") {
    let model = AppModel(backend: MockBackend())
    if let first = TriageParser.mailItems(in: MockBackend.sampleReply).first {
        model.openInspector(.mail(first))
    }
    return InspectorView(model: model).frame(width: 380, height: 640)
}

#Preview("Markdown") {
    let model = AppModel(backend: MockBackend())
    model.openInspector(.markdown(title: "Résumé du jour", body: "# Résumé\n\n- **3** mails à répondre\n- 1 mail *urgent*\n\nVoir [le détail](https://example.com)."))
    return InspectorView(model: model).frame(width: 380, height: 640)
}

#Preview("Vide") {
    InspectorView(model: AppModel(backend: MockBackend())).frame(width: 380, height: 640)
}
