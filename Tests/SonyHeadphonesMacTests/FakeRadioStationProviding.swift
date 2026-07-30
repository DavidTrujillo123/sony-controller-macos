import Foundation
@testable import SonyHeadphonesMac

@MainActor
final class FakeRadioStationProviding: RadioStationProviding {
    enum QueuedResult {
        case success(RadioStation)
        case failure(Error)
    }

    struct SimpleError: Error {}

    var resultsQueue: [QueuedResult] = []
    private(set) var callCount = 0

    func fetchRandomStation() async throws -> RadioStation {
        callCount += 1
        guard !resultsQueue.isEmpty else { throw SimpleError() }
        switch resultsQueue.removeFirst() {
        case .success(let station): return station
        case .failure(let error): throw error
        }
    }
}
