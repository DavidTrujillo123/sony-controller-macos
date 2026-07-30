import Foundation

/// Pure decision logic over login-item status, kept separate from the
/// ServiceManagement-backed implementation so it is unit-testable without
/// touching the real login item registry.
enum LoginItemDecision {
    static func shouldRegister(currentStatus: LoginItemStatus) -> Bool {
        switch currentStatus {
        case .notRegistered, .notFound:
            return true
        case .enabled, .requiresApproval:
            return false
        }
    }
}
