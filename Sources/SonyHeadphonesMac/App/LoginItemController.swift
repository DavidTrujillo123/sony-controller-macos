import Foundation

@MainActor
final class LoginItemController: ObservableObject {
    @Published private(set) var isEnabled: Bool

    private let service: LoginItemRegistering

    init(service: LoginItemRegistering) {
        self.service = service
        self.isEnabled = Self.isEffectivelyEnabled(service.status)
    }

    /// Called once at app launch: silently registers as a login item if not
    /// already registered, so the app starts on its own next time without
    /// the user having to do anything.
    func ensureRegisteredAtLaunch() {
        if LoginItemDecision.shouldRegister(currentStatus: service.status) {
            try? service.register()
        }
        refreshStatus()
    }

    func toggle() {
        do {
            if isEnabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            // Registration is a convenience, not a critical path — ignore failures here.
        }
        refreshStatus()
    }

    private func refreshStatus() {
        isEnabled = Self.isEffectivelyEnabled(service.status)
    }

    private static func isEffectivelyEnabled(_ status: LoginItemStatus) -> Bool {
        status == .enabled || status == .requiresApproval
    }
}
