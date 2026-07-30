import Foundation

@MainActor
protocol LoginItemRegistering: AnyObject {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
}
