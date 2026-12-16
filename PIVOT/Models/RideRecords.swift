import Foundation

/// A directory entry is a history summary. It does not assert current service
/// or supply a live ETA, which always needs a matching, fresh park snapshot.
struct FloridaRideDirectory: Decodable, Sendable {
    struct Ride: Decodable, Identifiable, Sendable {
        let id: Int
        let name: String
        let confirmedReopenings: Int
        let profile: RideRecoveryProfile?
    }

    struct Park: Decodable, Identifiable, Sendable {
        let id: Int
        let rides: [Ride]
    }

    struct Group: Identifiable {
        let park: FloridaPark
        let rides: [Ride]
        var id: Int { park.id }
    }

    let checkedAt: Date
    let parks: [Park]

    func validate(at now: Date) throws {
        guard checkedAt.timeIntervalSince1970 > 0, checkedAt <= now.addingTimeInterval(120),
              !parks.isEmpty, parks.count <= 100, Set(parks.map(\.id)).count == parks.count
        else { throw PivotAPIError.invalidResponse }
        for group in parks {
            guard !group.rides.isEmpty, group.rides.count <= 500,
                  Set(group.rides.map(\.id)).count == group.rides.count else { throw PivotAPIError.invalidResponse }
            for ride in group.rides {
                guard ride.id > 0, !ride.name.isEmpty, ride.confirmedReopenings >= 0 else {
                    throw PivotAPIError.invalidResponse
                }
                if let profile = ride.profile {
                    guard profile.parkId == group.id, profile.rideId == ride.id else {
                        throw PivotAPIError.invalidResponse
                    }
                }
            }
        }
    }

    // Searching across resorts must never change the park used for alerts.
    func matching(_ query: String, preferred: FloridaPark?) -> [Group] {
        func terms(_ value: String) -> [String] {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
                .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let words = terms(query)
        return parks.compactMap { group -> Group? in
            guard let park = FloridaPark(rawValue: group.id), park.region == "FL" else { return nil }
            let rides = group.rides.filter { ride in
                if words.isEmpty { return true }
                let index = terms(park.name + " " + park.destination + " " + ride.name).joined(separator: " ")
                return words.allSatisfy { index.contains($0) }
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return rides.isEmpty ? nil : Group(park: park, rides: rides)
        }.sorted { a, b in
            if a.park == preferred || b.park == preferred { return a.park == preferred && b.park != preferred }
            return a.park.name.localizedStandardCompare(b.park.name) == .orderedAscending
        }
    }
}

/// Read-only PIVOT records. A ride and its operating day always belong to a
/// specific park, even when the phone is in a different time zone.
enum RideRecordRequest: Equatable, Sendable {
    case recent
    case olderDays(String)
    case olderOpenings(String)
    case olderInterruptions(String)
    case olderMaintenance(String)
    case readings(String)

    func url(base: URL, park: Int, ride: Int) throws -> URL {
        let path = base.appendingPathComponent("api/ride-history")
        guard var parts = URLComponents(url: path, resolvingAgainstBaseURL: false) else { throw PivotAPIError.invalidURL }
        var items = [URLQueryItem(name: "park", value: String(park)), URLQueryItem(name: "ride", value: String(ride))]
        switch self {
        case .recent: break
        case .olderDays(let day): items.append(URLQueryItem(name: "beforeDay", value: day))
        case .olderOpenings(let date): items.append(URLQueryItem(name: "before", value: date))
        case .olderInterruptions(let date): items.append(URLQueryItem(name: "beforeInterruption", value: date))
        case .olderMaintenance(let date): items.append(URLQueryItem(name: "beforeMaintenance", value: date))
        case .readings(let day): items.append(URLQueryItem(name: "day", value: day))
        }
        parts.queryItems = items
        guard let url = parts.url else { throw PivotAPIError.invalidURL }
        return url
    }
}

struct RideRecordPage: Decodable, Sendable {
    struct Low: Decodable, Sendable {
        let minutes: Int
        let observedAt: Date
    }
    struct Comparison: Decodable, Sendable {
        let predictedHour, observedHour, comparedHours: Int
        let extraMinutes: Double
    }
    struct Day: Decodable, Identifiable, Sendable {
        let day: String
        let samples: Int
        let recordedSamples: Int?
        let lowestPostedWait: Low?
        let lowestHourComparison: Comparison?
        var id: String { day }
    }
    struct Estimate: Decodable, Sendable {
        let issuedAt, windowStart, windowEnd: Date
        let estimatedAt: Date?
        let signedErrorMinutes: Int?
        let outcome: String
    }
    struct Interruption: Decodable, Identifiable, Sendable {
        let firstDownAt, lastDownAt: Date
        let startedAt, resolvedAt, firstOpenObservedAt: Date?
        let downReports: Int
        let kind, status, signal: String
        var id: Date { firstDownAt }

        var title: String {
            if signal == "HISTORY_DOWN" || signal == "HISTORY_CLOSED" {
                return "Earlier status change · return unconfirmed"
            }
            switch status {
            case "DOWN": return "Down at last check"
            case "PENDING": return "Open once · awaiting confirmation"
            case "GAP": return "Updates stopped"
            case "SCHEDULE": return "Operating period ended"
            default: return "Observation ended"
            }
        }
    }
    struct Opening: Decodable, Identifiable, Sendable {
        let reopenedAt, confirmedAt: Date
        let startedAt, firstDownAt, lastDownAt: Date?
        let downReports: Int?
        let kind: String?
        let firstOpenObservedAt: Date?
        let verified: Bool
        let source: String
        let earliestScoredForecast: Estimate?
        var id: Date { reopenedAt }
    }
    struct PlannedReturn: Decodable, Identifiable, Sendable {
        let scheduledReopenAt, providerOperatingAt: Date
        var id: Date { scheduledReopenAt }
    }
    struct Maintenance: Decodable, Identifiable, Sendable {
        let firstSeenAt, lastNoticeAt: Date
        let firstOpenObservedAt, confirmedAt: Date?
        let kind, source: String
        let expectedDate: String?
        let reports: Int
        var id: Date { firstSeenAt }
        var title: String { kind == "EXTENDED" ? "Extended closure" : "Refurbishment" }

        func valid(at checked: Date) -> Bool {
            guard ["EXTENDED", "REFURBISHMENT"].contains(kind), !source.isEmpty, reports > 0,
                  firstSeenAt <= lastNoticeAt, lastNoticeAt <= checked else { return false }
            if let date = expectedDate {
                let parser = ISO8601DateFormatter()
                parser.formatOptions = [.withFullDate]
                guard let parsed = parser.date(from: date), parser.string(from: parsed) == date else { return false }
            }
            if let first = firstOpenObservedAt {
                guard first > lastNoticeAt, first <= checked else { return false }
            }
            if let confirmed = confirmedAt {
                guard let first = firstOpenObservedAt, first < confirmed, confirmed <= checked else { return false }
            }
            return true
        }
    }
    let park, ride: Int
    let checkedAt: Date
    let currentDay: Day?
    let days: [Day]
    let reopenings, otherOpenings: [Opening]
    let refurbishmentReturns: [PlannedReturn]
    let nextBefore, nextDayBefore: String?
    let recoveryProfile: RideRecoveryProfile?
    let interruptions: [Interruption]?
    let nextInterruptionBefore: String?
    let maintenance: [Maintenance]?
    let nextMaintenanceBefore: String?

    func validate(parkID: Int, rideID: Int, now: Date) throws {
        let notices = maintenance ?? []
        guard notices.count <= 50, Set(notices.map(\.id)).count == notices.count,
              notices.allSatisfy({ $0.valid(at: checkedAt) }) else { throw PivotAPIError.invalidResponse }
        if let cursor = nextMaintenanceBefore {
            let parser = ISO8601DateFormatter()
            parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard notices.count == 50, let last = notices.last, let before = parser.date(from: cursor),
                  abs(before.timeIntervalSince(last.firstSeenAt)) < 0.001 else { throw PivotAPIError.invalidResponse }
        }
        let stops = interruptions ?? []
        guard stops.count <= 50, Set(stops.map(\.id)).count == stops.count,
              stops.allSatisfy({ item in
                  item.downReports > 0 && item.firstDownAt <= item.lastDownAt && item.lastDownAt <= checkedAt &&
                  (item.resolvedAt ?? checkedAt) >= item.lastDownAt && (item.resolvedAt ?? checkedAt) <= checkedAt &&
                  ["DOWN", "PENDING", "GAP", "SCHEDULE", "RESET"].contains(item.status)
              }) else { throw PivotAPIError.invalidResponse }
        guard park == parkID, ride == rideID, checkedAt <= now.addingTimeInterval(120),
              days.count <= 14, reopenings.count + otherOpenings.count <= 50,
              Set(days.map(\.day)).count == days.count,
              Set((reopenings + otherOpenings).map(\.reopenedAt)).count == reopenings.count + otherOpenings.count,
              reopenings.allSatisfy(\.verified), otherOpenings.allSatisfy({ !$0.verified }),
              refurbishmentReturns.allSatisfy({ $0.scheduledReopenAt <= $0.providerOperatingAt && $0.providerOperatingAt <= checkedAt })
        else { throw PivotAPIError.invalidResponse }
        for item in days + [currentDay].compactMap({ $0 }) {
            guard item.day.count == 10, item.samples >= 0, (item.recordedSamples ?? item.samples) >= item.samples,
                  (item.lowestPostedWait != nil) == (item.samples > 0) else { throw PivotAPIError.invalidResponse }
            if let low = item.lowestPostedWait {
                guard low.observedAt <= checkedAt, (0...1440).contains(low.minutes) else { throw PivotAPIError.invalidResponse }
            }
            if let check = item.lowestHourComparison {
                guard (0...23).contains(check.predictedHour), (0...23).contains(check.observedHour),
                      (2...24).contains(check.comparedHours), (0...1440).contains(check.extraMinutes)
                else { throw PivotAPIError.invalidResponse }
            }
        }
        for event in reopenings + otherOpenings {
            guard event.reopenedAt <= event.confirmedAt, event.confirmedAt <= checkedAt else { throw PivotAPIError.invalidResponse }
            if let first = event.firstOpenObservedAt {
                guard event.reopenedAt <= first, first <= event.confirmedAt else { throw PivotAPIError.invalidResponse }
            }
            if let estimate = event.earliestScoredForecast {
                guard estimate.issuedAt < event.reopenedAt, estimate.windowStart <= estimate.windowEnd,
                      ["EARLY", "IN_WINDOW", "LATE"].contains(estimate.outcome) else { throw PivotAPIError.invalidResponse }
            }
        }
    }
}

struct RideRecordLog: Decodable, Sendable {
    struct Reading: Decodable, Identifiable, Sendable {
        let observedAt: Date
        let minutes: Int
        let legacy, pendingReopening: Bool?
        var id: Date { observedAt }
    }
    struct Review: Decodable, Sendable {
        let openingTime, closingTime: Date?
        let excluded: Int
    }
    let park, ride: Int
    let day: String
    let checkedAt: Date
    let readings, otherReadings: [Reading]
    let legacyReview: Review?
    let matchesCompletedDay: Bool?

    func excluded(_ row: Reading) -> Bool {
        if row.pendingReopening != nil { return true }
        guard row.legacy == true, let review = legacyReview else { return false }
        guard let open = review.openingTime, let close = review.closingTime else { return true }
        return row.observedAt < open || row.observedAt >= close
    }

    func validate(parkID: Int, rideID: Int, requestedDay: String, now: Date) throws {
        let all = readings + otherReadings
        guard park == parkID, ride == rideID, day == requestedDay, checkedAt <= now.addingTimeInterval(120),
              Set(all.map(\.observedAt)).count == all.count,
              all.allSatisfy({ $0.observedAt <= checkedAt && (0...1440).contains($0.minutes) }),
              readings.allSatisfy({ $0.legacy != nil && $0.pendingReopening == nil }),
              otherReadings.allSatisfy({ $0.pendingReopening != nil })
        else { throw PivotAPIError.invalidResponse }
        if let review = legacyReview {
            guard review.excluded == readings.filter(excluded).count else { throw PivotAPIError.invalidResponse }
        }
    }
}

#if DEBUG
extension RideRecordRequest {
    func fixture(park: Int, ride: Int) throws -> Data {
        var data: [String: Any] = ["park": park, "ride": ride, "checkedAt": "2026-10-14T14:00:00.000Z"]
        let day = "2026-10-13"
        switch self {
        case .readings(let requestedDay):
            data["day"] = requestedDay
            data["readings"] = [
                ["observedAt": "2026-10-13T15:05:00.000Z", "minutes": 25, "legacy": false],
                ["observedAt": "2026-10-13T15:25:00.000Z", "minutes": 25, "legacy": false],
                ["observedAt": "2026-10-13T16:05:00.000Z", "minutes": 0, "legacy": false],
                ["observedAt": "2026-10-13T16:25:00.000Z", "minutes": 0, "legacy": false],
            ]
            data["otherReadings"] = [["observedAt": "2026-10-13T15:42:00.000Z", "minutes": 5, "pendingReopening": true]]
            data["matchesCompletedDay"] = true
        default:
            let low: [String: Any] = ["minutes": 0, "observedAt": "2026-10-13T16:05:00.000Z"]
            let check = ["predictedHour": 11, "observedHour": 12, "comparedHours": 2, "extraMinutes": 25]
            let returnTime: [String: Any] = ["reopenedAt": "2026-10-13T15:41:00.000Z", "verified": true,
                "firstOpenObservedAt": "2026-10-13T15:42:00.000Z", "confirmedAt": "2026-10-13T15:48:00.000Z",
                "source": "PROVIDER", "earliestScoredForecast": ["issuedAt": "2026-10-13T15:10:00.000Z",
                "windowStart": "2026-10-13T15:30:00.000Z", "windowEnd": "2026-10-13T15:55:00.000Z", "outcome": "IN_WINDOW"]]
            data["days"] = [["day": day, "samples": 4, "recordedSamples": 4, "lowestPostedWait": low,
                             "lowestHourComparison": check] as [String: Any]]
            data["reopenings"] = [returnTime]
            data["otherOpenings"] = []
            data["refurbishmentReturns"] = []
        }
        return try JSONSerialization.data(withJSONObject: data)
    }
}
#endif
