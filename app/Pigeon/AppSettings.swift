import Foundation
import Observation
import Security
import PigeonCore
import PigeonAPI

/// Credentials for the Managed Agents API. Temporary: the BFF will own them later.
@MainActor
@Observable
final class AppSettings {
    private static let keychainService = "pigeon.anthropic-api-key"
    private let defaults = UserDefaults.standard

    var apiKey: String
    var coordinatorID: String
    var environmentID: String
    /// Applied live, no save needed.
    var appearance: Appearance {
        didSet { defaults.set(appearance.rawValue, forKey: "appearance") }
    }
    /// Bumped on save so the window rebuilds its AppModel.
    private(set) var revision = 0

    init() {
        apiKey = Keychain.read(service: Self.keychainService) ?? ""
        coordinatorID = defaults.string(forKey: "coordinatorID") ?? ""
        environmentID = defaults.string(forKey: "environmentID") ?? ""
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
    }

    var isConfigured: Bool { !apiKey.isEmpty && !coordinatorID.isEmpty && !environmentID.isEmpty }

    func save() {
        Keychain.write(apiKey, service: Self.keychainService)
        defaults.set(coordinatorID, forKey: "coordinatorID")
        defaults.set(environmentID, forKey: "environmentID")
        revision += 1
    }

    func makeBackend() -> AgentBackend {
        guard isConfigured else { return MockBackend() }
        return ManagedAgentsBackend(config: ManagedAgentsConfig(
            apiKey: apiKey, coordinatorID: coordinatorID, environmentID: environmentID))
    }
}

enum Keychain {
    static func read(service: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, service: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}
