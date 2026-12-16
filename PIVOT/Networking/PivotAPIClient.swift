import Foundation
import CoreFoundation

enum NativeHorrorHouseFeed {
    static let parkEntityID = "eb3f4560-2383-4a36-9152-6b3e5ed6bc57"
    static let url = URL(string: "https://api.themeparks.wiki/v1/entity/\(parkEntityID)/live")!

    static func houses(from data: Data, observedAt: Date) throws -> [HorrorHouse] {
        guard let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              payload["id"] as? String == parkEntityID,
              let rows = payload["liveData"] as? [[String: Any]] else { throw PivotAPIError.invalidResponse }
        var seen = Set<String>()
        var houses: [HorrorHouse] = []
        for row in rows {
            guard row["entityType"] as? String == "ATTRACTION",
                  let externalID = row["externalId"] as? String,
                  externalID.hasPrefix("uor.usf.rides.hhn_"),
                  row["parkId"] == nil || row["parkId"] as? String == parkEntityID,
                  let rawID = row["id"] as? String, let rawName = row["name"] as? String else { continue }
            let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !name.isEmpty else { continue }
            guard seen.insert(id).inserted else { throw PivotAPIError.invalidResponse }
            guard let timestamp = row["lastUpdated"] as? String,
                  let encoded = try? JSONEncoder().encode(timestamp),
                  let sourceAt = try? PivotAPIClient.makeDecoder().decode(Date.self, from: encoded) else { continue }
            let sourceUsable = HorrorNightPresentation.sourceVersionIsUsable(sourceAt, now: observedAt)
            let status: String
            switch sourceUsable ? row["status"] as? String : nil {
            case "OPERATING": status = "OPEN"
            case "DOWN": status = "DOWN"
            case "CLOSED", "REFURBISHMENT": status = "CLOSED"
            default: status = "UNAVAILABLE"
            }
            let queue = row["queue"] as? [String: Any]
            let standby = queue?["STANDBY"] as? [String: Any]
            let paid = queue?["PAID_STANDBY"] as? [String: Any]
            let values = [standby?["waitTime"], paid?["waitTime"], row["waitTime"]]
            let rawWait = values.compactMap { $0 }.first { !($0 is NSNull) }
            var wait: Int?
            if status == "OPEN", let value = rawWait as? NSNumber,
               CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite,
               let minutes = Int(exactly: value.doubleValue), minutes >= 0 { wait = minutes }
            houses.append(HorrorHouse(id: id, name: name, status: status, waitTime: wait, sourceUpdatedAt: sourceAt))
        }
        return houses
    }
}

enum PivotAPIError: LocalizedError, Equatable {
    case invalidURL
    case invalidResponse
    case server(status: Int, message: String)
    case wrongPark(expected: Int, received: Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "PIVOT could not create the live-data request."
        case .invalidResponse:
            "PIVOT received an invalid response."
        case .server(_, let message):
            message
        case .wrongPark:
            "A late response from another park was ignored."
        }
    }
}
actor PivotAPIClient {
    static let shared: PivotAPIClient = {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--map-refresh-network-test") {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [MapRefreshTestURLProtocol.self]
            return PivotAPIClient(baseURL: URL(string: "https://map-refresh-test.invalid")!,
                session: URLSession(configuration: config))
        }
#endif
        return PivotAPIClient()
    }()

    private let baseURL: URL
    private let session: URLSession
    private let horrorHouseURL: URL
    private var horrorHouseObservation: (at: Date, houses: [HorrorHouse])?
    private var horrorHouseAttemptAt: Date?

    init(
        baseURL: URL = URL(string: "https://pivot-reopen-radar.akpotato.chatgpt.site")!,
        session: URLSession = .shared,
        horrorHouseURL: URL = NativeHorrorHouseFeed.url
    ) {
        self.baseURL = baseURL
        self.session = session
        self.horrorHouseURL = horrorHouseURL
    }

    func snapshot(for park: FloridaPark) async throws -> LiveParkSnapshot {
        let endpoint = baseURL.appendingPathComponent("api/live")
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw PivotAPIError.invalidURL
        }
        components.queryItems = [URLQueryItem(name: "park", value: String(park.rawValue))]
        guard let url = components.url else { throw PivotAPIError.invalidURL }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("PIVOT-iOS/1.3", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw PivotAPIError.invalidResponse
        }

        guard (200..<300).contains(http.statusCode) else {
            let envelope = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data)
            throw PivotAPIError.server(
                status: http.statusCode,
                message: envelope?.error ?? "Live ride data is temporarily unavailable."
            )
        }

        var snapshot = try Self.makeDecoder().decode(LiveParkSnapshot.self, from: data)
        guard snapshot.parkId == park.rawValue else {
            throw PivotAPIError.wrongPark(expected: park.rawValue, received: snapshot.parkId)
        }
        if park == .universalStudiosFlorida, let event = snapshot.halloweenHorrorNights {
            snapshot.halloweenHorrorNights = await refreshingHorrorHouses(event, now: Date())
        }
        return NativeOpeningEligibility.applying(to: NativeRetiredAttractions.applying(to: snapshot))
    }

    private func refreshingHorrorHouses(_ event: HorrorNightSnapshot, now: Date) async -> HorrorNightSnapshot {
        guard HorrorNightPresentation.phase(for: event, at: now) != .hidden,
              now >= event.night.openingTime else { return event }
        let needsObservation = !HorrorNightPresentation.isFresh(event.fetchedAt, now: now, maximumAge: 900) ||
            event.houses.isEmpty || event.houses.contains {
                !HorrorNightPresentation.isFresh($0.sourceUpdatedAt, now: now, maximumAge: 900) ||
                    ($0.status == "OPEN" && $0.waitTime == nil) || $0.status == "UNAVAILABLE"
            }
        guard needsObservation else { return event }
        if let observation = horrorHouseObservation,
           HorrorNightPresentation.isFresh(observation.at, now: now, maximumAge: 60) {
            return HorrorNightSnapshot(night: event.night, scheduleCheckedAt: event.scheduleCheckedAt,
                                       fetchedAt: observation.at, houses: observation.houses)
        }
        // Bound provider requests, including retries, across rapid foreground polls.
        if let attempt = horrorHouseAttemptAt, now.timeIntervalSince(attempt) >= 0,
           now.timeIntervalSince(attempt) < 30 { return event }
        horrorHouseAttemptAt = now
        var request = URLRequest(url: horrorHouseURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        do {
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return event }
            let observedAt = Date()
            let houses = try NativeHorrorHouseFeed.houses(from: data, observedAt: observedAt)
            horrorHouseObservation = (observedAt, houses)
            return HorrorNightSnapshot(night: event.night, scheduleCheckedAt: event.scheduleCheckedAt,
                                       fetchedAt: observedAt, houses: houses)
        } catch {
            // Preserve the server observation's original age and health on failure.
            return event
        }
    }

    func floridaRideDirectory() async throws -> FloridaRideDirectory {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--directory-live-ui-test") {
            let now = Date()
            return FloridaRideDirectory(checkedAt: now, parks: [
                .init(id: 5, rides: [.init(id: 159, name: "Spaceship Earth", confirmedReopenings: 0,
                                           profile: nil, status: "DOWN", reported: true, checkedAt: now)])
            ])
        }
        if ProcessInfo.processInfo.arguments.contains("--saved-records-ui-test") {
            return FloridaRideDirectory(checkedAt: Date(), parks: [
                .init(id: 5, rides: [.init(id: 10916, name: "Guardians of the Galaxy: Cosmic Rewind",
                                         confirmedReopenings: 1, profile: nil)])
            ])
        }
#endif
        let data = try await historyResponse(url: baseURL.appendingPathComponent("api/reopening-profiles"))
        let directory = try Self.makeDecoder().decode(FloridaRideDirectory.self, from: data)
        try directory.validate(at: Date())
        return directory
    }

    // Keep these reads independent of the selected park and its alert state.
    // Use at most two simultaneous requests and isolate failures by park.
    func interruptionSnapshots(for parks: [FloridaPark]) async -> [Int: LiveParkSnapshot] {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--directory-live-ui-test") {
            return [5: ReferenceParkUITestFixture.snapshot(for: .epcot)]
        }
#endif
        return await withTaskGroup(of: LiveParkSnapshot?.self) { group in
            var queue = parks.makeIterator()
            var results = [Int: LiveParkSnapshot]()
            for _ in 0..<2 {
                guard !Task.isCancelled, let park = queue.next() else { break }
                group.addTask { try? await self.snapshot(for: park) }
            }
            for await result in group {
                if let result { results[result.parkId] = result }
                if !Task.isCancelled, let park = queue.next() {
                    group.addTask { try? await self.snapshot(for: park) }
                }
            }
            return results
        }
    }

    private func recordedData(park: FloridaPark, ride: Int, query: RideRecordRequest) async throws -> Data {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--saved-records-ui-test") {
            return try query.fixture(park: park.id, ride: ride)
        }
#endif
        let url = try query.url(base: baseURL, park: park.id, ride: ride)
        return try await historyResponse(url: url)
    }

    private func historyResponse(url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host == baseURL.host, data.count <= 1_000_000 else { throw PivotAPIError.invalidResponse }
        return data
    }

    func rideRecords(park: FloridaPark, ride: Int, query: RideRecordRequest) async throws -> RideRecordPage {
        let data = try await recordedData(park: park, ride: ride, query: query)
        let page = try Self.makeDecoder().decode(RideRecordPage.self, from: data)
        try page.validate(parkID: park.id, rideID: ride, now: Date())
        return page
    }

    func rideReadings(park: FloridaPark, ride: Int, day: String) async throws -> RideRecordLog {
        let data = try await recordedData(park: park, ride: ride, query: .readings(day))
        let log = try Self.makeDecoder().decode(RideRecordLog.self, from: data)
        try log.validate(parkID: park.id, rideID: ride, requestedDay: day, now: Date())
        return log
    }

    func parkHours(for park: FloridaPark) async throws -> ParkHoursSnapshot? {
        let endpoint = baseURL.appendingPathComponent("api/hours")
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw PivotAPIError.invalidURL
        }
        components.queryItems = [URLQueryItem(name: "park", value: String(park.rawValue))]
        guard let url = components.url else { throw PivotAPIError.invalidURL }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("PIVOT-iOS/1.3", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw PivotAPIError.invalidResponse
        }

        guard (200..<300).contains(http.statusCode) else {
            let envelope = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data)
            throw PivotAPIError.server(
                status: http.statusCode,
                message: envelope?.error ?? "Park hours are temporarily unavailable."
            )
        }

        let envelope = try Self.makeDecoder().decode(ParkHoursEnvelope.self, from: data)
        guard envelope.parkId == park.rawValue else {
            throw PivotAPIError.wrongPark(expected: park.rawValue, received: envelope.parkId)
        }
        return envelope.parkHours
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        // Reuse parsers within one decode, not across concurrent decoders.
        // Large live responses contain hundreds of repeated timestamp fields.
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)

            if let date = fractional.date(from: value) { return date }

            if let date = standard.date(from: value) { return date }

            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported ISO-8601 date: \(value)"
            )
        }
        return decoder
    }
}

#if DEBUG
/// Deterministic HTTP responses for the real RootView → DashboardStore → API
/// refresh journey. No synthetic transport or payload is compiled into Release.
final class MapRefreshTestURLProtocol: URLProtocol, @unchecked Sendable {
    @MainActor private static var requestCount = 0
    @MainActor private static var heldParkResponse: (owner: MapRefreshTestURLProtocol, finish: () -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            do {
                guard let url = request.url, url.path == "/api/live" else { throw URLError(.badURL) }
                Self.requestCount += 1
                let count = Self.requestCount
                let parkID = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .first(where: { $0.name == "park" })?.value.flatMap(Int.init) ?? 6
                let manual = ProcessInfo.processInfo.arguments.contains("--map-refresh-manual-test")
                let slowSwitch = ProcessInfo.processInfo.arguments.contains("--slow-park-switch")
                let status = manual && !slowSwitch && count == 3 ? 503 : 200
                let data: Data
                if status == 503 { data = Data(#"{"error":"Synthetic refresh outage"}"#.utf8) }
                else if manual && count == 7 { data = Data("invalid JSON".utf8) }
                else {
                    let now = Date()
                    let base = parkID == 6 ? NativeParkMapUITestScreen.rootSnapshot(at: now)
                        : ReferenceParkUITestFixture.snapshot(for: FloridaPark(rawValue: parkID)!, at: now)
                    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
                    var payload = try JSONSerialization.jsonObject(with: encoder.encode(base)) as! [String: Any]
                    let formatter = ISO8601DateFormatter()
                    let changedAt = formatter.string(from: now.addingTimeInterval(-3600))
                    let providerAt = formatter.string(from: now.addingTimeInterval(manual && count == 5 ? -901 : 0))
                    payload["themeParksWiki"] = ["available": true, "cacheStale": false,
                        "fetchedAt": providerAt, "sourceUpdatedAt": changedAt,
                        "matchedRideCount": 3, "unmatchedRides": [], "usedForWaitTimes": true,
                        "role": "PRIMARY", "statusSemantics": "Synthetic current provider status",
                        "usedForOperationalTraining": false,
                        "source": ["name": "Synthetic map transport", "label": "Synthetic map transport",
                            "url": "https://example.invalid", "termsUrl": "https://example.invalid", "updateCadenceMinutes": 5]]
                    let wait = slowSwitch ? (parkID == 6 ? 35 : 12) : manual ? (count == 1 ? 35 : count == 2 ? 5 : count == 4 ? 0 : 15) : 35 + count
                    payload["rides"] = (payload["rides"] as! [[String: Any]]).map { original in
                        var row = original
                        row["status"] = "OPEN"; row["isOpen"] = true; row["waitTime"] = wait
                        row["lastUpdated"] = changedAt
                        row["themeParksWikiStatus"] = ["entityId": "synthetic-\(row["id"]!)",
                            "entityName": row["name"]!, "status": "OPERATING",
                            "sourceUpdatedAt": changedAt, "matchedBy": "ID", "sourceAgeSeconds": 3600]
                        return row
                    }
                    data = try JSONSerialization.data(withJSONObject: payload)
                }
                print("MAP_REFRESH_SYNTHETIC request=\(count) park=\(parkID) http=\(status) bytes=\(data.count)")
                let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"])!
                func finish() {
                    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: data)
                    client?.urlProtocolDidFinishLoading(self)
                }
                if slowSwitch && parkID == 6 && count == 2 {
                    Self.heldParkResponse = (self, finish)
                    return
                }
                finish()
                if slowSwitch && parkID == 5, let held = Self.heldParkResponse {
                    Self.heldParkResponse = nil
                    held.finish()
                }
            } catch { client?.urlProtocol(self, didFailWithError: error) }
        }
    }
    override func stopLoading() {
        Task { @MainActor in
            if Self.heldParkResponse?.owner === self { Self.heldParkResponse = nil }
        }
    }
}
#endif
