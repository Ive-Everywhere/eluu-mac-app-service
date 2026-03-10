import SwiftUI
import Observation

enum AppState: Equatable {
    case notSignedIn
    case noClaudeCode
    case syncing
    case connected(email: String?, subscription: String?, expiresAt: Date, lastSynced: Date)
    case tokenExpired
    case authError
    case networkError(failureCount: Int)
    case serverManaged(email: String?)
    case serverNeedsRecovery(email: String?)

    static func == (lhs: AppState, rhs: AppState) -> Bool {
        switch (lhs, rhs) {
        case (.notSignedIn, .notSignedIn),
             (.noClaudeCode, .noClaudeCode),
             (.syncing, .syncing),
             (.tokenExpired, .tokenExpired),
             (.authError, .authError):
            return true
        case (.connected(let e1, let s1, let d1, let ls1), .connected(let e2, let s2, let d2, let ls2)):
            return e1 == e2 && s1 == s2 && d1 == d2 && ls1 == ls2
        case (.networkError(let c1), .networkError(let c2)):
            return c1 == c2
        case (.serverManaged(let e1), .serverManaged(let e2)):
            return e1 == e2
        case (.serverNeedsRecovery(let e1), .serverNeedsRecovery(let e2)):
            return e1 == e2
        default:
            return false
        }
    }
}

@MainActor
@Observable
final class AppViewModel {
    var state: AppState = .notSignedIn

    var menuBarIcon: String {
        switch state {
        case .connected, .serverManaged: return "checkmark.circle.fill"
        case .syncing: return "arrow.triangle.2.circlepath"
        case .tokenExpired, .networkError: return "exclamationmark.triangle.fill"
        case .serverNeedsRecovery: return "exclamationmark.triangle.fill"
        case .authError: return "xmark.circle.fill"
        default: return "arrow.triangle.2.circlepath"
        }
    }
}
