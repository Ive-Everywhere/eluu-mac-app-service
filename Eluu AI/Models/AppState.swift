import SwiftUI
import Observation

enum AppState: Equatable {
    case notSignedIn
    case noClaudeCode
    case keychainDenied
    case syncing
    case connected(email: String?, expiresAt: Date, lastSynced: Date)
    case tokenExpired
    case authError
    case networkError(failureCount: Int)

    static func == (lhs: AppState, rhs: AppState) -> Bool {
        switch (lhs, rhs) {
        case (.notSignedIn, .notSignedIn),
             (.noClaudeCode, .noClaudeCode),
             (.keychainDenied, .keychainDenied),
             (.syncing, .syncing),
             (.tokenExpired, .tokenExpired),
             (.authError, .authError):
            return true
        case (.connected(let e1, let d1, let s1), .connected(let e2, let d2, let s2)):
            return e1 == e2 && d1 == d2 && s1 == s2
        case (.networkError(let c1), .networkError(let c2)):
            return c1 == c2
        default:
            return false
        }
    }
}

@MainActor
@Observable
final class AppViewModel {
    var state: AppState = .notSignedIn
    var serverRefreshEnabled = false

    var menuBarIcon: String {
        switch state {
        case .connected: return "checkmark.circle.fill"
        case .syncing: return "arrow.triangle.2.circlepath"
        case .tokenExpired, .networkError: return "exclamationmark.triangle.fill"
        case .authError, .keychainDenied: return "xmark.circle.fill"
        default: return "arrow.triangle.2.circlepath"
        }
    }
}
