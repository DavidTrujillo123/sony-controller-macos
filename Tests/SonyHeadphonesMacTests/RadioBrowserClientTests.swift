import XCTest
@testable import SonyHeadphonesMac

final class RadioBrowserClientTests: XCTestCase {
    /// Trimmed real response captured from the live API (2026-07-30), kept
    /// intact enough to exercise the fields we actually read.
    private let sampleResponseJSON = """
    [
      {
        "stationuuid": "4f1fb5fa-8a10-4d72-b247-21d831272373",
        "name": "Radio GÖD",
        "url": "https://radiogoed.securestream.kapper.net/stream",
        "url_resolved": "https://radiogoed.securestream.kapper.net/stream",
        "country": "Austria",
        "countrycode": "AT",
        "codec": "MP3",
        "bitrate": 128
      }
    ]
    """

    func testDecodesStationFieldsFromRealResponseShape() throws {
        let stations = try RadioBrowserClient.decodeStations(from: Data(sampleResponseJSON.utf8))

        XCTAssertEqual(stations.count, 1)
        let station = try XCTUnwrap(stations.first)
        XCTAssertEqual(station.id, "4f1fb5fa-8a10-4d72-b247-21d831272373")
        XCTAssertEqual(station.name, "Radio GÖD")
        XCTAssertEqual(station.country, "Austria")
        XCTAssertEqual(station.streamURL, URL(string: "https://radiogoed.securestream.kapper.net/stream"))
    }

    func testFallsBackToRawURLWhenResolvedURLIsMissing() throws {
        let json = """
        [{"stationuuid":"1","name":"No Resolved","url":"https://example.com/raw","url_resolved":"","country":"Chile"}]
        """
        let stations = try RadioBrowserClient.decodeStations(from: Data(json.utf8))

        XCTAssertEqual(stations.first?.streamURL, URL(string: "https://example.com/raw"))
    }

    func testFillsInPlaceholderForMissingCountry() throws {
        let json = """
        [{"stationuuid":"1","name":"Mystery Station","url":"https://example.com/raw","url_resolved":"","country":""}]
        """
        let stations = try RadioBrowserClient.decodeStations(from: Data(json.utf8))

        XCTAssertEqual(stations.first?.country, "País desconocido")
    }

    func testSkipsEntriesWithNoUsableNameOrURL() throws {
        let json = """
        [
          {"stationuuid":"1","name":"","url":"https://example.com/raw","url_resolved":"","country":"Chile"},
          {"stationuuid":"2","name":"Valid","url":"","url_resolved":"","country":"Chile"}
        ]
        """
        let stations = try RadioBrowserClient.decodeStations(from: Data(json.utf8))

        XCTAssertTrue(stations.isEmpty)
    }

    func testDecodesEmptyArrayWithoutThrowing() throws {
        let stations = try RadioBrowserClient.decodeStations(from: Data("[]".utf8))
        XCTAssertTrue(stations.isEmpty)
    }
}
