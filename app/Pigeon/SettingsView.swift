import SwiftUI

struct SettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        TabView {
            Tab("Général", systemImage: "gearshape") {
                GeneralSettings(settings: settings)
            }
            Tab("Connexion", systemImage: "network") {
                ConnectionSettings(settings: settings)
            }
        }
        .frame(width: 500)
        .preferredColorScheme(settings.appearance.colorScheme)
    }
}

private struct GeneralSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Picker("Apparence", selection: $settings.appearance) {
                ForEach(Appearance.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        .formStyle(.grouped)
        .padding()
    }
}

private struct ConnectionSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section("Claude Managed Agents") {
                SecureField("Clé API", text: $settings.apiKey)
                TextField("ID du coordinateur (.coordinator_id)", text: $settings.coordinatorID)
                TextField("ID de l'environnement (.environment_id)", text: $settings.environmentID)
            }
            Text("Sans ces trois valeurs, l'app tourne en mode démo avec des données fictives.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Enregistrer") { settings.save() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .padding()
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
