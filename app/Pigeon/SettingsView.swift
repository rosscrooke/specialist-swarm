import SwiftUI

struct SettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        TabView {
            Tab("Général", systemImage: "gearshape") {
                Form {
                    Picker("Apparence", selection: $settings.appearance) {
                        ForEach(Appearance.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                .formStyle(.grouped)
                .padding()
            }
            Tab("Autonomie", systemImage: "wand.and.stars") {
                AutonomySettings(policy: $settings.policy)
            }
            Tab("Serveur", systemImage: "server.rack") {
                Form {
                    Section {
                        Toggle("Utiliser des données fictives", isOn: $settings.useMockData)
                        TextField("Adresse du serveur", text: $settings.serverURL, prompt: Text(AppSettings.defaultServerURL))
                            .disabled(settings.useMockData)
                    } footer: {
                        Text("Lancez le serveur avec `uv run pigeon serve`. Le jeton Gmail et la clé Anthropic restent sur le serveur.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Spacer()
                        Button("Enregistrer") { settings.save() }
                            .keyboardShortcut(.defaultAction)
                            .disabled(!settings.useMockData && !settings.isServerURLValid)
                    }
                }
                .formStyle(.grouped)
                .padding()
            }
        }
        .frame(width: 500)
        .preferredColorScheme(settings.appearance.colorScheme)
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "Système"
        case .light: "Clair"
        case .dark: "Sombre"
        }
    }

    /// nil = follow macOS.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
