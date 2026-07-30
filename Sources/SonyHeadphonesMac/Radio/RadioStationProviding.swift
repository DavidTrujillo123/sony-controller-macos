import Foundation

/// Abstracts "give me a random playable station" so `RadioController` can
/// be tested without a real network call.
protocol RadioStationProviding {
    func fetchRandomStation() async throws -> RadioStation
}
