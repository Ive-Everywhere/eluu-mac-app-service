import Foundation
import Observation

enum AppEnvironment: String, CaseIterable {
    case production
    case preprod
    case staging
    case local

    /// Only show `local` in debug builds; archive/release hides it from the picker.
    static var allCases: [AppEnvironment] {
        #if DEBUG
        [.production, .preprod, .staging, .local]
        #else
        [.production, .preprod, .staging]
        #endif
    }

    var apiBaseURL: String {
        switch self {
        case .production: return "https://api.eluu.ai"
        case .preprod: return "https://preprod-api.eluu.ai"
        case .staging: return "https://staging-api.eluu.ai"
        case .local: return "http://localhost:3001"
        }
    }

    var webBaseURL: String {
        switch self {
        case .production: return "https://app.eluu.ai"
        case .preprod: return "https://preprod-app.eluu.ai"
        case .staging: return "https://staging-app.eluu.ai"
        case .local: return "https://localhost:3000"
        }
    }

    var displayName: String {
        switch self {
        case .production: return "Production"
        case .preprod: return "Pre-Prod"
        case .staging: return "Staging"
        case .local: return "Local"
        }
    }
}

@MainActor
@Observable
final class EnvironmentManager {
    static let shared = EnvironmentManager()

    private static let userDefaultsKey = "eluu_app_environment"

    var current: AppEnvironment {
        didSet {
            UserDefaults.standard.set(current.rawValue, forKey: Self.userDefaultsKey)
        }
    }

    private init() {
        if let saved = UserDefaults.standard.string(forKey: Self.userDefaultsKey),
           let env = AppEnvironment(rawValue: saved),
           AppEnvironment.allCases.contains(env) {
            self.current = env
        } else {
            #if DEBUG
            self.current = .staging
            #else
            self.current = .production
            #endif
        }
    }

    var apiBaseURL: String { current.apiBaseURL }
    var webBaseURL: String { current.webBaseURL }
}
