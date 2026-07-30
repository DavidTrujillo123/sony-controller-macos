import Foundation
import ServiceManagement

/// Real login-item registration backed by ServiceManagement. Not unit
/// tested directly — it talks to a system daemon (`SMAppService`) that
/// isn't available in the test sandbox. Covered by `LoginItemDecision`
/// (the logic it delegates to) and by manual verification (see README).
@MainActor
final class SMAppServiceLoginItem: LoginItemRegistering {
    var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .notRegistered: return .notRegistered
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .notFound
        @unknown default: return .notRegistered
        }
    }

    func register() throws {
        try SMAppService.mainApp.register()
    }

    func unregister() throws {
        try SMAppService.mainApp.unregister()
    }
}
