import SwiftUI
import PigeonCore
import PigeonAPI
import PigeonSidebar
import PigeonChat
import PigeonSummary
import PigeonInspector

@main
struct PigeonApp: App {
    @State private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            RootView(settings: settings)
                .id(settings.revision) // rebuild the model when credentials change
                .preferredColorScheme(settings.appearance.colorScheme)
                .tint(.primary) // monochrome: black in light mode, white in dark mode
        }
        .defaultSize(width: 1200, height: 780)

        Settings {
            SettingsView(settings: settings)
        }
    }
}

struct RootView: View {
    let settings: AppSettings
    @State private var model: AppModel

    init(settings: AppSettings) {
        self.settings = settings
        let model = AppModel(backend: settings.makeBackend())
        if !settings.isConfigured {
            // Demo mode: fill the summary tiles with the mock triage.
            model.lastTriage = TriageParser.mailItems(in: MockBackend.sampleReply)
        }
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            Group {
                if model.selectedConversationID == nil {
                    SummaryView(model: model)
                } else {
                    ChatView(model: model)
                }
            }
            .safeAreaInset(edge: .top) {
                if !settings.isConfigured {
                    Text("Mode démo : renseignez la clé API et le coordinateur dans Réglages (⌘,).")
                        .font(.callout)
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(.primary.opacity(0.06))
                }
            }
            .inspector(isPresented: $model.isInspectorOpen) {
                InspectorView(model: model)
                    .inspectorColumnWidth(min: 320, ideal: 420, max: 640)
            }
            .toolbar {
                ToolbarItem {
                    Button {
                        model.isInspectorOpen.toggle()
                    } label: {
                        Label("Visualiseur", systemImage: "sidebar.right")
                    }
                    .keyboardShortcut("i", modifiers: [.command, .option])
                }
            }
        }
    }
}
