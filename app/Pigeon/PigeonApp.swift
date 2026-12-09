import SwiftUI
import PigeonCore
import PigeonHTTP
import PigeonMailboxes
import PigeonMessage

@main
struct PigeonApp: App {
    @State private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            RootView(settings: settings)
                .id(settings.revision) // rebuild the model when the server settings change
                .preferredColorScheme(settings.appearance.colorScheme)
                .tint(.primary) // monochrome: black in light mode, white in dark mode
        }
        .defaultSize(width: 1440, height: 860)

        Settings {
            SettingsView(settings: settings)
        }
    }
}

/// Apple Mail layout: mailboxes | list | message, with the Reply Assistant as a right-hand inspector.
struct RootView: View {
    let settings: AppSettings
    @State private var model: AppModel

    init(settings: AppSettings) {
        self.settings = settings
        _model = State(initialValue: AppModel(service: settings.makeService(), policy: settings.policy))
    }

    var body: some View {
        NavigationSplitView {
            MailboxSidebar(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    // Status line at the bottom of the sidebar, like Mail's activity area.
                    if settings.useMockData {
                        Label("Données fictives", systemImage: "circle.dashed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .help("Connectez le serveur Pigeon dans Réglages (⌘,)")
                    }
                }
        } content: {
            MailboxContent(model: model)
                .navigationSplitViewColumnWidth(min: 300, ideal: 340)
        } detail: {
            MessageView(model: model)
                .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom, spacing: 0) { ChatBar(model: model) }
                .inspector(isPresented: $model.isReplyPanelOpen) {
                    ReplyPanel(model: model)
                        .inspectorColumnWidth(min: 300, ideal: 340, max: 520)
                }
        }
        .onChange(of: settings.policy) { model.policy = settings.policy }
        .task {
            // Act on what is already pending as soon as the app opens.
            await model.autopilot()
            await model.reload()
        }
        .task(id: settings.policy.autoRun) {
            // Periodic triage while the app is open.
            guard let interval = settings.policy.autoRun.seconds else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                if Task.isCancelled { break }
                await model.runTriage(dryRun: settings.dryRun)
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button {
                    Task { await model.runTriage(dryRun: settings.dryRun) }
                } label: {
                    if model.isRunning {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(settings.dryRun ? "Trier (à blanc)" : "Trier", systemImage: "wand.and.stars")
                    }
                }
                .disabled(model.isRunning)
                .help(settings.dryRun ? "Lancer un tri sans toucher à Gmail" : "Lancer un tri et appliquer les actions dans Gmail")

                Button {
                    Task { await model.reload() }
                } label: {
                    Label("Actualiser", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r")

                Button {
                    model.isReplyPanelOpen.toggle()
                } label: {
                    Label("Assistant de réponse", systemImage: "sidebar.right")
                }
                .disabled(model.selectedMailID == nil)
            }
        }
    }
}
