import Foundation
import Observation
import PigeonCore
import PigeonHTTP

/// App preferences. The Gmail token and the Anthropic key live on the Pigeon server, never in the app.
@MainActor
@Observable
final class AppSettings {
    static let defaultServerURL = "http://127.0.0.1:8000"
    private let defaults = UserDefaults.standard

    var serverURL: String
    /// Until the back team ships the server, the app runs on fixture data.
    var useMockData: Bool
    /// Applied live.
    var appearance: Appearance {
        didSet { defaults.set(appearance.rawValue, forKey: "appearance") }
    }
    /// What Pigeon may do alone (Réglages → Autonomie). Applied live.
    var policy: AutonomyPolicy {
        didSet { defaults.set(try? JSONEncoder().encode(policy), forKey: "autonomyPolicy") }
    }
    /// `POST /runs {dry_run}`.
    var dryRun: Bool { !policy.applyToGmail }
    /// Bumped on save so the window rebuilds its AppModel.
    private(set) var revision = 0

    init() {
        serverURL = defaults.string(forKey: "serverURL") ?? Self.defaultServerURL
        useMockData = defaults.object(forKey: "useMockData") as? Bool ?? true
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        policy = defaults.data(forKey: "autonomyPolicy").flatMap { try? JSONDecoder().decode(AutonomyPolicy.self, from: $0) }
            ?? .assisted
    }

    var isServerURLValid: Bool { URL(string: serverURL)?.scheme?.hasPrefix("http") == true }

    func save() {
        defaults.set(serverURL, forKey: "serverURL")
        defaults.set(useMockData, forKey: "useMockData")
        revision += 1
    }

    func makeService() -> PigeonService {
        guard !useMockData, let url = URL(string: serverURL), isServerURLValid else { return MockService() }
        return PigeonHTTPService(baseURL: url)
    }
}
