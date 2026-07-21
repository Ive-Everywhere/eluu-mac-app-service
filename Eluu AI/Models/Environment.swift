import Foundation
import Observation

enum AppEnvironment: String, CaseIterable {
    case production
    case preprod
    case staging
    case local
    case onPrem

    /// Only show `local` in debug builds; archive/release hides it from the picker.
    static var allCases: [AppEnvironment] {
        #if DEBUG
        [.production, .preprod, .staging, .local, .onPrem]
        #else
        [.production, .preprod, .staging, .onPrem]
        #endif
    }

    /// On-prem deployment token (e.g. "testmu" → testmu-api.eluu.ai / testmu-app.eluu.ai).
    /// Persists across sign-out only as a pre-fill; it has no effect on URLs
    /// unless the current environment is `.onPrem`.
    static let onPremTokenKey = "eluu_onprem_token"

    static var onPremToken: String? {
        guard let token = UserDefaults.standard.string(forKey: onPremTokenKey),
              !token.isEmpty else { return nil }
        return token
    }

    /// DNS-label rules: lowercase alphanumerics, hyphens only in the middle.
    static func isValidOnPremToken(_ token: String) -> Bool {
        token.range(of: "^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", options: .regularExpression) != nil
    }

    var apiBaseURL: String {
        switch self {
        case .production: return "https://api.eluu.ai"
        case .preprod: return "https://preprod-api.eluu.ai"
        case .staging: return "https://staging-api.eluu.ai"
        case .local: return "http://localhost:3001"
        case .onPrem:
            guard let token = Self.onPremToken else { return AppEnvironment.production.apiBaseURL }
            return "https://\(token)-api.eluu.ai"
        }
    }

    var webBaseURL: String {
        switch self {
        case .production: return "https://app.eluu.ai"
        case .preprod: return "https://preprod-app.eluu.ai"
        case .staging: return "https://staging-app.eluu.ai"
        case .local: return "https://localhost:3000"
        case .onPrem:
            guard let token = Self.onPremToken else { return AppEnvironment.production.webBaseURL }
            return "https://\(token)-app.eluu.ai"
        }
    }

    var displayName: String {
        switch self {
        case .production: return "Production"
        case .preprod: return "Pre-Prod"
        case .staging: return "Staging"
        case .local: return "Local"
        case .onPrem: return "On-Prem"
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

    static var defaultEnvironment: AppEnvironment {
        #if DEBUG
        .staging
        #else
        .production
        #endif
    }

    private init() {
        if let saved = UserDefaults.standard.string(forKey: Self.userDefaultsKey),
           let env = AppEnvironment(rawValue: saved),
           AppEnvironment.allCases.contains(env),
           !(env == .onPrem && AppEnvironment.onPremToken == nil) {
            self.current = env
        } else {
            self.current = Self.defaultEnvironment
        }
    }

    var apiBaseURL: String { current.apiBaseURL }
    var webBaseURL: String { current.webBaseURL }

    /// Save the token and switch to the on-prem environment.
    func activateOnPrem(token: String) {
        UserDefaults.standard.set(token, forKey: AppEnvironment.onPremTokenKey)
        current = .onPrem
    }

    /// After sign-out the app must not stay pinned to an on-prem deployment;
    /// the saved token remains only as a pre-fill for the next sign-in.
    func resetIfOnPrem() {
        if current == .onPrem {
            current = Self.defaultEnvironment
        }
    }
}
