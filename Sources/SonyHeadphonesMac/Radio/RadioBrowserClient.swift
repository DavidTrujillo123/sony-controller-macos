import Foundation

/// Client for the free, keyless Radio Browser API (radio-browser.info) —
/// a community-maintained directory of internet radio stations.
///
/// Decoding is split into a pure `decodeStations(from:)` static function so
/// it can be tested against a real fixture response without a network call
/// (see `RadioBrowserClientTests`); `fetchRandomStation()` itself just
/// wires that up to a live request and isn't unit tested directly, same as
/// the other real-hardware/network-facing types in this codebase.
struct RadioBrowserClient: RadioStationProviding {
    enum RadioBrowserError: Error {
        case noStationFound
    }

    private let session: URLSession
    private let baseURL: URL

    init(
        session: URLSession = .shared,
        baseURL: URL = URL(string: "https://de1.api.radio-browser.info")!
    ) {
        self.session = session
        self.baseURL = baseURL
    }

    func fetchRandomStation() async throws -> RadioStation {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("json/stations/search"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "order", value: "random"),
            URLQueryItem(name: "limit", value: "1"),
            URLQueryItem(name: "hidebroken", value: "true"),
            // Without something that varies per call, an intermediate cache
            // (confirmed against the real API — identical requests kept
            // returning the exact same "random" station every time) just
            // serves the same cached response, so "random" never actually
            // changes. This nonce busts that.
            URLQueryItem(name: "_", value: UUID().uuidString),
        ]

        var request = URLRequest(url: components.url!)
        // The API asks clients to identify themselves via User-Agent
        // rather than requiring an API key.
        request.setValue("SonyHeadphonesMac/1.0", forHTTPHeaderField: "User-Agent")

        let (data, _) = try await session.data(for: request)
        let stations = try Self.decodeStations(from: data)
        guard let station = stations.first else {
            throw RadioBrowserError.noStationFound
        }
        return station
    }

    static func decodeStations(from data: Data) throws -> [RadioStation] {
        try JSONDecoder().decode([StationDTO].self, from: data).compactMap { $0.toStation() }
    }

    private struct StationDTO: Decodable {
        let stationuuid: String
        let name: String
        let country: String
        let url: String
        let urlResolved: String?

        enum CodingKeys: String, CodingKey {
            case stationuuid
            case name
            case country
            case url
            case urlResolved = "url_resolved"
        }

        func toStation() -> RadioStation? {
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let streamURLString = (urlResolved?.isEmpty == false ? urlResolved! : url)
            guard !trimmedName.isEmpty, let streamURL = URL(string: streamURLString) else { return nil }
            let displayCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
            return RadioStation(
                id: stationuuid,
                name: trimmedName,
                country: displayCountry.isEmpty ? "País desconocido" : displayCountry,
                streamURL: streamURL
            )
        }
    }
}
