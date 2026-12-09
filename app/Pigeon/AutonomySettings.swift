import SwiftUI
import PigeonCore

/// Réglages → Autonomie: what Pigeon may do without asking.
struct AutonomySettings: View {
    @Binding var policy: AutonomyPolicy

    private enum Level: String, CaseIterable, Identifiable {
        case manual, assisted, autonomous, custom
        var id: String { rawValue }
        var label: String {
            switch self {
            case .manual: "Manuel"
            case .assisted: "Assisté"
            case .autonomous: "Autonome"
            case .custom: "Personnalisé"
            }
        }
    }

    private var level: Binding<Level> {
        Binding(
            get: {
                switch policy {
                case .manual: .manual
                case .assisted: .assisted
                case .autonomous: .autonomous
                default: .custom
                }
            },
            set: { level in
                switch level {
                case .manual: policy = .manual
                case .assisted: policy = .assisted
                case .autonomous: policy = .autonomous
                case .custom: break
                }
            }
        )
    }

    var body: some View {
        Form {
            Section {
                Picker("Niveau", selection: level) {
                    ForEach(Level.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Manuel : Pigeon propose, vous décidez. Assisté : il supprime seul la publicité sûre. Autonome : il trie, supprime, se désinscrit et prépare les brouillons tout seul.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Suppression") {
                Toggle("Supprimer sans demander", isOn: $policy.autoDelete)
                ThresholdSlider(title: "Seuil de confiance", value: $policy.deleteThreshold)
                    .disabled(!policy.autoDelete)
            }

            Section("Désinscription") {
                Toggle("Se désinscrire sans demander", isOn: $policy.autoUnsubscribe)
                ThresholdSlider(title: "Seuil de confiance", value: $policy.unsubscribeThreshold)
                    .disabled(!policy.autoUnsubscribe)
            }

            Section {
                ForEach(Category.allCases) { category in
                    Toggle(category.label, isOn: Binding(
                        get: { policy.protectedCategories.contains(category) },
                        set: { on in
                            if on { policy.protectedCategories.insert(category) } else { policy.protectedCategories.remove(category) }
                        }
                    ))
                }
                Stepper("Priorité protégée à partir de \(policy.protectedPriority)/100",
                        value: $policy.protectedPriority, in: 0...100, step: 10)
            } header: {
                Text("Jamais sans vous")
            } footer: {
                Text("Les mails de ces catégories, importants aujourd'hui ou en attente de réponse ne sont jamais traités automatiquement.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Réponses") {
                Toggle("Préparer un brouillon pour chaque mail à répondre", isOn: $policy.autoDrafts)
                Text("Les brouillons préparés automatiquement ne partent jamais sans vous.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Tri") {
                Picker("Trier automatiquement", selection: $policy.autoRun) {
                    ForEach(AutoRunInterval.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Appliquer les actions dans Gmail", isOn: $policy.applyToGmail)
                if !policy.applyToGmail {
                    Text("Tri à blanc : Pigeon décide mais ne modifie pas Gmail.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 560)
    }
}

private struct ThresholdSlider: View {
    let title: String
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(AutonomyPolicy.percent(value)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: $value, in: 0.5...1, step: 0.05)
        }
    }
}
