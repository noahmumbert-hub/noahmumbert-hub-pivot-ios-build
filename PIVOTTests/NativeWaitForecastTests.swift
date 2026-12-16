import XCTest
@testable import PIVOT

final class NativeWaitForecastTests: XCTestCase {
    private let park = FloridaPark.magicKingdom
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private var now: Date { date("2026-10-13T14:30:00Z") }

    func testOvernightServiceUsesOnlyAnActiveVerifiedWindow() throws {
        let midnight = date("2027-01-01T05:30:00Z")
        var schedule = hours(open: "2027-01-01T14:00:00Z", close: "2027-01-02T03:00:00Z", at: midnight)
        let previous = ParkHoursPeriod(openingTime: date("2026-12-31T14:00:00Z"),
            closingTime: date("2027-01-01T06:00:00Z"), label: "Park hours", type: "OPERATING")
        schedule.continuingRegular = previous
        XCTAssertEqual(WaitLearningHistory.interval(schedule, park: park, now: midnight)?.openingTime, previous.openingTime)
        XCTAssertEqual(WaitLearningHistory.interval(schedule, park: park, now: previous.closingTime)?.openingTime, schedule.regular?.openingTime)
        schedule.continuingRegular = ParkHoursPeriod(openingTime: previous.openingTime, closingTime: previous.closingTime,
            label: "Event", type: "TICKETED_EVENT")
        XCTAssertEqual(WaitLearningHistory.interval(schedule, park: park, now: midnight)?.openingTime, schedule.regular?.openingTime)
    }

    func testDirectoryGroupsByParkAndFindsRidesWithoutLiveReadings() throws {
        let json = """
        {"checkedAt":"2026-10-13T14:29:00.000Z","parks":[
          {"id":1101,"rides":[{"id":164280134837040,"name":"Galacticoaster","confirmedReopenings":0,"profile":null}]},
          {"id":5,"rides":[{"id":160,"name":"Test Track","confirmedReopenings":13}]},
          {"id":1103,"rides":[{"id":228404367803254,"name":"Summit Plummet","confirmedReopenings":0}]}]}
        """
        let decoder = PivotAPIClient.makeDecoder()
        let directory = try decoder.decode(FloridaRideDirectory.self, from: Data(json.utf8))
        try directory.validate(at: now)
        XCTAssertEqual(directory.matching("", preferred: .legolandFlorida).first?.park, .legolandFlorida)
        XCTAssertEqual(directory.matching("EPcot track", preferred: .blizzardBeach).first?.rides.first?.id, 160)
        let result = try XCTUnwrap(directory.matching("disney's plumm", preferred: .epcot).first)
        XCTAssertNil(result.rides.first?.profile)
        XCTAssertEqual(result.park, .blizzardBeach)
        XCTAssertTrue(directory.matching("nonexistent", preferred: nil).isEmpty)
        let duplicate = FloridaRideDirectory(checkedAt: now, parks: directory.parks + directory.parks)
        XCTAssertThrowsError(try duplicate.validate(at: now))
        XCTAssertThrowsError(try directory.validate(at: now.addingTimeInterval(-3600)))
    }

    func testRecordedWaitPagesKeepTheRideAndCursorsSeparate() throws {
        let base = try XCTUnwrap(URL(string: "https://example.invalid"))
        let when = "2026-10-12T16:05:00.321Z"
        for (query, name, value) in [(RideRecordRequest.olderDays("2026-10-12"),"beforeDay","2026-10-12"),
                                      (.olderInterruptions(when),"beforeInterruption",when),
                                      (.olderMaintenance(when),"beforeMaintenance",when),
                                      (.olderOpenings(when),"before",when),(.readings("2026-10-10"),"day","2026-10-10")] {
            let url = try query.url(base: base, park: 5, ride: 10916)
            XCTAssertEqual(url.path, "/api/ride-history")
            let fields = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            XCTAssertEqual(fields, [.init(name: "park", value: "5"), .init(name: "ride", value: "10916"), .init(name: name, value: value)])
        }
        let data = try RideRecordRequest.recent.fixture(park: 5, ride: 10916)
        let decoder = PivotAPIClient.makeDecoder()
        let page = try decoder.decode(RideRecordPage.self, from: data)
        let check = date("2026-10-14T14:00:00Z")
        try page.validate(parkID: 5, rideID: 10916, now: check)
        XCTAssertEqual(page.days.first?.lowestPostedWait?.minutes,0)
        XCTAssertEqual(page.days.first?.lowestHourComparison?.extraMinutes,25)
        XCTAssertEqual(page.reopenings.first?.earliestScoredForecast?.outcome,"IN_WINDOW")
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let interruption: [String: Any] = ["firstDownAt": "2026-10-13T17:00:00Z", "lastDownAt": "2026-10-13T17:15:00Z",
            "resolvedAt": "2026-10-13T17:30:00Z", "downReports": 3, "status": "GAP", "kind": "OPERATIONAL", "signal": "DOWN"]
        payload["interruptions"] = [interruption]
        let withGap = try decoder.decode(RideRecordPage.self, from: JSONSerialization.data(withJSONObject: payload))
        try withGap.validate(parkID: 5, rideID: 10916, now: check)
        XCTAssertEqual(withGap.interruptions?.first?.title, "Updates stopped")
        XCTAssertEqual(withGap.reopenings.count, 1)
        XCTAssertNil(withGap.interruptions?.first?.firstEstimate(checkedAt: check))
        var recorded = interruption
        recorded["forecastDueAt"] = "2026-10-13T17:00:00Z"
        recorded["firstSavedEstimate"] = ["issuedAt": "2026-10-13T17:00:25Z",
            "windowStart": "2026-10-13T17:00:25Z", "estimatedAt": "2026-10-13T17:30:25Z",
            "windowEnd": "2026-10-13T18:20:25Z"]
        func initial(_ record: [String: Any]) throws -> RideRecordPage.SavedEstimate? {
            let item = try decoder.decode(RideRecordPage.Interruption.self, from: JSONSerialization.data(withJSONObject: record))
            return item.firstEstimate(checkedAt: check)
        }
        XCTAssertEqual(try initial(recorded)?.estimatedAt, date("2026-10-13T17:30:25Z"))
        recorded["firstOpenObservedAt"] = "2026-10-13T17:00:20Z"
        XCTAssertNil(try initial(recorded))
        recorded["firstOpenObservedAt"] = NSNull()
        recorded["forecastDueAt"] = "2026-10-13T17:01:00Z"
        XCTAssertNil(try initial(recorded))
        recorded["forecastDueAt"] = "2026-10-13T17:00:00Z"
        recorded["firstSavedEstimate"] = ["issuedAt": "2026-10-13T17:00:25Z",
            "windowStart": "2026-10-13T17:00:25Z", "estimatedAt": "2026-10-13T18:20:25Z",
            "windowEnd": "2026-10-13T18:20:25Z"]
        XCTAssertNil(try initial(recorded))
        var earlier = interruption
        earlier["signal"] = "HISTORY_CLOSED"
        payload["interruptions"] = [earlier]
        let historical = try decoder.decode(RideRecordPage.self, from: JSONSerialization.data(withJSONObject: payload))
        try historical.validate(parkID: 5, rideID: 10916, now: check)
        XCTAssertEqual(historical.interruptions?.first?.title, "Earlier status change · return unconfirmed")
        payload["interruptions"] = [interruption, interruption]
        let duplicate = try decoder.decode(RideRecordPage.self, from: JSONSerialization.data(withJSONObject: payload))
        XCTAssertThrowsError(try duplicate.validate(parkID: 5, rideID: 10916, now: check))
        XCTAssertThrowsError(try page.validate(parkID: 6, rideID: 10916, now: check))
        XCTAssertThrowsError(try page.validate(parkID: 5, rideID: 1, now: check))
        XCTAssertThrowsError(try page.validate(parkID: 5, rideID: 10916, now: check.addingTimeInterval(-3600)))
        let json = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "15:10:00.000Z", with: "15:44:00.000Z")
        let invalid = try decoder.decode(RideRecordPage.self, from: Data(json.utf8))
        XCTAssertThrowsError(try invalid.validate(parkID: 5, rideID: 10916, now: check))
    }

    func testMaintenanceNoticesRequireTwoDistinctOpenChecksAndStaySeparateFromReopenings() throws {
        let decoder = PivotAPIClient.makeDecoder()
        let data = try RideRecordRequest.recent.fixture(park: 64, ride: 5994)
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        payload["reopenings"] = []
        let notice: [String: Any] = [
            "kind": "REFURBISHMENT", "source": "Operator", "reports": 2,
            "firstSeenAt": "2026-10-13T14:00:00.000Z", "lastNoticeAt": "2026-10-13T14:05:00.000Z",
            "expectedDate": "2026-10-14", "firstOpenObservedAt": "2026-10-14T13:50:00.000Z",
            "confirmedAt": "2026-10-14T13:55:00.000Z"
        ]
        let check = date("2026-10-14T14:00:00Z")
        func page(_ rows: [[String: Any]]) throws -> RideRecordPage {
            payload["maintenance"] = rows
            let result = try decoder.decode(RideRecordPage.self, from: JSONSerialization.data(withJSONObject: payload))
            try result.validate(parkID: 64, rideID: 5994, now: check)
            return result
        }
        let confirmed = try page([notice])
        XCTAssertEqual(confirmed.maintenance?.first?.title, "Refurbishment")
        XCTAssertTrue(confirmed.reopenings.isEmpty)
        XCTAssertThrowsError(try page([notice, notice]))
        var changed = notice
        changed["firstOpenObservedAt"] = nil
        XCTAssertThrowsError(try page([changed]))
        changed["confirmedAt"] = nil
        changed["kind"] = "EXTENDED"
        changed["expectedDate"] = nil
        XCTAssertEqual(try page([changed]).maintenance?.first?.title, "Extended closure")
        changed["reports"] = 0
        XCTAssertThrowsError(try page([changed]))
        changed = notice
        changed["expectedDate"] = "2026-02-31"
        XCTAssertThrowsError(try page([changed]))
    }

    func testRecordedWaitLogExcludesEarlyEntryAndUnconfirmedOpeningsAndKeepsZero() throws {
        let day = "2026-10-13"
        let json = """
        {"park":6,"ride":138,"day":"2026-10-13","checkedAt":"2026-10-14T10:34:00Z","matchesCompletedDay":true,
        "legacyReview":{"openingTime":"2026-10-13T13:00:00Z","closingTime":"2026-10-14T00:00:00Z","excluded":1},
        "readings":[{"observedAt":"2026-10-13T12:55:00Z","minutes":0,"legacy":true},
                    {"observedAt":"2026-10-13T13:00:00Z","minutes":0,"legacy":true},
                    {"observedAt":"2026-10-13T14:00:00Z","minutes":20,"legacy":false}],
        "otherReadings":[{"observedAt":"2026-10-13T13:55:00Z","minutes":5,"pendingReopening":true}]}
        """
        let log = try PivotAPIClient.makeDecoder().decode(RideRecordLog.self, from: Data(json.utf8))
        let checked = date("2026-10-14T10:35:00Z")
        try log.validate(parkID: 6, rideID: 138, requestedDay: day, now: checked)
        XCTAssertEqual(log.readings.filter { !log.excluded($0) }.map(\.minutes),[0,20])
        XCTAssertEqual((log.readings + log.otherReadings).filter(log.excluded).map(\.minutes),[0,5])
        XCTAssertThrowsError(try log.validate(parkID: 6, rideID: 138, requestedDay: "2026-10-14", now: checked))
    }

    func hours(open: String = "2026-10-13T13:00:00Z", close: String = "2026-10-13T23:00:00Z", at: Date? = nil) -> ParkHoursSnapshot {
        ParkHoursSnapshot(parkId: 6, parkName: park.name, timezone: park.timeZoneIdentifier,
            date: "2026-10-13", fetchedAt: at ?? now, sourceUpdatedAt: at ?? now, cacheAgeSeconds: 0, cacheHit: false,
            stale: false, warning: nil, regular: ParkHoursPeriod(openingTime: date(open), closingTime: date(close), label: "Regular", type: "OPERATING"),
            earlyEntry: nil, source: ThemeParksWikiAttribution(name: "ThemeParks.wiki", label: "Schedule", url: "https://themeparks.wiki", termsUrl: "https://themeparks.wiki", updateCadenceMinutes: 60))
    }

    private func seeded(days: [String] = ["2026-10-06", "2026-09-29", "2026-09-22"], parkID: Int = 6, waits: [Int: Double] = [10: 40, 11: 20, 12: 60]) -> WaitLearningHistory {
        var history = WaitLearningHistory()
        for day in days {
            let at = date("\(day)T20:00:00Z")
            let weekday = WaitLearningHistory.calendar(for: park).component(.weekday, from: at)
            for ride in 1...6 {
                for (hour, wait) in waits {
                    history.bins["\(parkID):\(ride):\(day):\(hour)"] = WaitLearningBin(parkID: parkID, rideID: ride, day: day,
                        weekday: weekday, hour: hour, quarters: [0: wait, 1: wait], lastSeen: at)
                    history.eligibleCounts["\(parkID):\(day):\(hour)"] = 6
                }
            }
        }
        return history
    }

    @MainActor
    private func liveSnapshot(edit: (inout [String: Any]) -> Void = { _ in }) throws -> LiveParkSnapshot {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(NativeParkMapUITestScreen.rootSnapshot())) as? [String: Any])
        json["fetchedAt"] = now.timeIntervalSince1970
        json["rides"] = [["id": 1, "name": "Test Ride", "land": "Test", "status": "OPEN", "isOpen": true,
                           "waitTime": 20, "lastUpdated": now.timeIntervalSince1970, "weatherExposure": "INDOOR",
                           "radarEligible": true, "radarCategory": "RIDE", "reopenPending": false, "trend": []]]
        edit(&json)
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testHourlyPatternAndLowestRemainingHourUseSameWeekdayDays() {
        let points = seeded().forecast(rideID: 1, park: park, hours: hours(), snapshot: nil, failed: false, now: now)
        XCTAssertEqual(points.map(\.minutes), [40, 20, 60])
        XCTAssertEqual(points.min { $0.minutes < $1.minutes }?.start, date("2026-10-13T15:00:00Z"))
        XCTAssertTrue(points.allSatisfy { $0.days == 3 && $0.sameWeekday && !$0.crowdAdjusted })
        XCTAssertEqual(points[1].lower, 15)
        XCTAssertEqual(points[1].upper, 25)
    }

    @MainActor
    func testSharedForecastCrossesMidnightOnlyDuringTheSameVerifiedLiveSession() throws {
        let fetched = date("2026-10-14T03:59:46Z")
        let midnight = date("2026-10-14T04:00:00Z")
        let reading = midnight.addingTimeInterval(24)
        var snapshot = try liveSnapshot { data in
            data["fetchedAt"] = fetched.timeIntervalSince1970
            var rides = data["rides"] as! [[String: Any]]
            rides[0]["lastUpdated"] = fetched.timeIntervalSince1970
            data["rides"] = rides
        }
        let previous = hours(close: "2026-10-14T04:02:00Z", at: fetched)
        snapshot.parkHours = previous
        let json = """
        {"parkId":6,"rideId":1,"waitForecast":{"generatedAt":"2026-10-13T08:15:00Z","observedDays":10,
         "points":[{"start":"2026-10-14T04:00:00Z","end":"2026-10-14T04:02:00Z","minutes":10,
         "lower":5,"upper":20,"days":7,"sameWeekday":false,"crowdAdjusted":false,
         "latestObservationAt":"2026-10-12T18:00:00Z","correctionMinutes":0,"scoredDays":2}]}}
        """
        snapshot.rides[0].learning = try PivotAPIClient.makeDecoder().decode(SharedRideLearning.self, from: Data(json.utf8))
        func resolve(_ time: Date, failed: Bool = false) -> LowestWaitPrediction {
            LowestWaitPrediction.resolve(history: WaitLearningHistory(), rideID: 1, park: park,
                hours: ParkHoursSnapshot.current(for: park, candidates: [snapshot.parkHours], at: time),
                snapshot: snapshot, failed: failed, now: time)
        }
        XCTAssertNil(ParkHoursSnapshot.current(for: park, candidates: [previous], at: reading),
                     "The park picker must still require today's dated schedule")
        XCTAssertEqual(resolve(fetched).window?.minutes, 10)
        XCTAssertEqual(resolve(midnight).window?.minutes, 10)
        XCTAssertEqual(resolve(reading).window?.start, reading)
        XCTAssertEqual(resolve(midnight.addingTimeInterval(119)).window?.minutes, 10)
        XCTAssertNil(resolve(midnight.addingTimeInterval(120)).window)
        XCTAssertNil(resolve(reading, failed: true).window)
        snapshot.parkHours = hours(close: "2026-10-14T05:00:00Z", at: fetched)
        XCTAssertNil(WaitLearningHistory.sessionAcrossMidnight(snapshot, park: park, failed: false,
            now: fetched.addingTimeInterval(DashboardFeedHealth.maximumAge)))
        snapshot.parkHours = hours(close: "2026-10-14T04:00:00Z", at: fetched)
        XCTAssertNil(resolve(reading).window)
        snapshot.parkHours = nil
        XCTAssertNil(resolve(reading).window)
        snapshot.parkHours = previous
        snapshot.rides[0].learning = nil
        XCTAssertNil(resolve(reading).window, "Local history must not assume a previous schedule is current")
    }

    @MainActor
    func testSharedForecastWinsOnFirstLaunchAndDoesNotDoubleCountLocalHistory() throws {
        let json = """
        {"parkId":6,"rideId":1,"waitForecast":{"generatedAt":"2026-10-13T08:00:00.000Z","observedDays":16,
         "points":[{"start":"2026-10-13T14:00:00Z","end":"2026-10-13T15:00:00Z","minutes":35,
         "lower":20,"upper":50,"days":4,"sameWeekday":true,"crowdAdjusted":false,
         "latestObservationAt":"2026-10-06T14:55:00Z","correctionMinutes":0,"scoredDays":0},
         {"start":"2026-10-13T16:00:00Z","end":"2026-10-13T17:00:00Z","minutes":15,
         "lower":10,"upper":35,"days":12,"sameWeekday":false,"crowdAdjusted":false,
         "latestObservationAt":"2026-10-12T16:55:04.123Z","correctionMinutes":-5,"scoredDays":6}]},
         "lastLow":{"at":"2026-10-12T14:30:00Z","minutes":0,"samples":14},"reopeningCount":5,
         "latestReopenings":[{"reopenedAt":"2026-10-12T16:05:00Z","confirmedAt":"2026-10-12T16:11:00Z","kind":"WEATHER"}]}
        """
        func shared(_ value: String) throws -> SharedRideLearning {
            try PivotAPIClient.makeDecoder().decode(SharedRideLearning.self, from: Data(value.utf8))
        }
        var snapshot = try liveSnapshot()
        snapshot.rides[0].learning = try shared(json)
        func resolve(_ history: WaitLearningHistory = WaitLearningHistory(), failed: Bool = false) -> LowestWaitPrediction {
            LowestWaitPrediction.resolve(history: history, rideID: 1, park: park, hours: hours(),
                snapshot: snapshot, failed: failed, now: now)
        }
        let result = resolve()
        XCTAssertEqual(result, resolve(seeded()))
        XCTAssertEqual(result.points.map(\.minutes), [35, 15])
        XCTAssertEqual(result.points.first?.start, now)
        XCTAssertEqual(result.window?.start, date("2026-10-13T16:00:00Z"))
        XCTAssertEqual(result.window?.days, 12)
        XCTAssertEqual(result.window?.correctionMinutes, -5)
        XCTAssertEqual(result.window?.scoredDays, 6)
        XCTAssertEqual(result.window?.shared, true)
        let learning = try XCTUnwrap(snapshot.rides[0].learning)
        XCTAssertEqual(learning.lastLow?.minutes, 0)
        XCTAssertEqual(learning.confirmed(park: 6, ride: 1, at: now).first?.reopenedAt, date("2026-10-12T16:05:00Z"))
        XCTAssertTrue(learning.confirmed(park: 7, ride: 1, at: now).isEmpty)
        XCTAssertTrue(learning.confirmed(park: 6, ride: 1, at: date("2026-10-12T16:05:00Z")).isEmpty)
        XCTAssertNil(resolve(failed: true).window)
        snapshot.rides[0].reopenPending = true
        XCTAssertNil(resolve().window)
        snapshot.rides[0].reopenPending = false
        for (old, new) in [("\"parkId\":6", "\"parkId\":5"), ("\"rideId\":1", "\"rideId\":2"),
                           ("\"days\":12", "\"days\":2"), ("\"lower\":10", "\"lower\":40"),
                           ("\"scoredDays\":6", "\"scoredDays\":1"), ("16:00:00Z", "14:30:00Z"),
                           ("2026-10-12T16", "2026-10-14T16"), ("08:00:00.000Z", "bad-date")] {
            snapshot.rides[0].learning = try shared(json.replacingOccurrences(of: old, with: new))
            XCTAssertNil(resolve(seeded()).window, "Reject invalid shared estimates without mixing in local data")
        }
    }

    @MainActor
    func testUnavailableSharedHistoryDoesNotBreakTheLiveRideOrClaimLocalDays() throws {
        let blocks: [Any] = ["unexpected", ["parkId": 6, "rideId": 1, "waitForecast": ["observedDays": 1,
                            "generatedAt": now.timeIntervalSince1970, "points": []] as [String: Any]] as [String: Any]]
        for block in blocks {
            let snapshot = try liveSnapshot { payload in
                var rides = payload["rides"] as! [[String: Any]]
                rides[0]["learning"] = block
                payload["rides"] = rides
            }
            XCTAssertEqual(snapshot.rides[0].waitTime, 20)
            let result = LowestWaitPrediction.resolve(history: seeded(), rideID: 1, park: park,
                hours: hours(), snapshot: snapshot, failed: false, now: now)
            XCTAssertNil(result.window)
            XCTAssertTrue(result.points.isEmpty)
        }
    }

    @MainActor
    func testLowestWaitSummaryUsesSupportedWindowAndWithholdsUnavailableStates() throws {
        let snapshot = try liveSnapshot()
        func resolve(_ value: LiveParkSnapshot?, failed: Bool = false, history: WaitLearningHistory? = nil,
                     schedule: ParkHoursSnapshot? = nil, at: Date? = nil) -> LowestWaitPrediction {
            LowestWaitPrediction.resolve(history: history ?? seeded(), rideID: 1, park: park,
                hours: schedule ?? hours(), snapshot: value, failed: failed, now: at ?? now)
        }
        let current = resolve(snapshot)
        XCTAssertEqual(current.window?.minutes, 20)
        XCTAssertEqual(current.window?.start, date("2026-10-13T15:00:00Z"))
        XCTAssertEqual(current.window?.lower, 15)
        XCTAssertEqual(current.supportedHours, 3)
        XCTAssertTrue(current.detail.contains("limited confidence"))
        XCTAssertEqual(current.sourceCheckedAt, now)
        XCTAssertEqual(current.window?.latestObservationAt, date("2026-10-06T20:00:00Z"))
        for value in [resolve(nil), resolve(snapshot, failed: true), resolve(snapshot, at: now.addingTimeInterval(901)),
                      resolve(snapshot, history: seeded(days: ["2026-10-06"])),
                      resolve(snapshot, schedule: hours(at: now.addingTimeInterval(-36 * 3600)))] {
            XCTAssertNil(value.window)
        }
        var closed = snapshot; closed.rides[0].status = .down; closed.rides[0].isOpen = false
        XCTAssertNil(resolve(closed).window, "A low-wait window must not predict reopening")
        let sparse = resolve(snapshot, history: seeded(waits: [12: 30]))
        XCTAssertEqual(sparse.supportedHours, 1)
        XCTAssertTrue(sparse.detail.contains("Unobserved hours are excluded"))
    }

    @MainActor
    func testLowestWaitPredictionRejectsAmbiguousInvalidAndNonOperatingRides() throws {
        let snapshot = try liveSnapshot()
        func resolve(_ value: LiveParkSnapshot) -> LowestWaitPrediction {
            LowestWaitPrediction.resolve(history: seeded(), rideID: 1, park: park,
                hours: hours(), snapshot: value, failed: false, now: now)
        }
        var duplicate = snapshot; duplicate.rides.append(snapshot.rides[0])
        var inconsistent = snapshot; inconsistent.rides[0].isOpen = false
        var missing = snapshot; missing.rides = []
        var noWait = snapshot; noWait.rides[0].waitTime = nil
        var invalid = snapshot; invalid.rides[0].waitTime = 1441
        var negative = snapshot; negative.rides[0].waitTime = -1
        var stale = snapshot; stale.rides[0].status = .stale
        for value in [duplicate, inconsistent, missing, noWait, invalid, negative, stale] {
            let result = resolve(value)
            XCTAssertNil(result.window)
            XCTAssertNil(result.sourceCheckedAt)
            XCTAssertEqual(result.points.count, 3, "Historical chart may remain available without a current recommendation")
        }
        for field in ["parkActive", "feedHealthy"] {
            XCTAssertNil(resolve(try liveSnapshot { $0[field] = false }).window)
        }
        XCTAssertNil(resolve(try liveSnapshot { $0["parkId"] = 5 }).window)
    }

    @MainActor
    func testLowestWaitPredictionKeepsZeroTiesAndOnlyTheRemainingOperatingWindow() throws {
        var snapshot = try liveSnapshot(); snapshot.rides[0].waitTime = 0
        let history = seeded(waits: [10: 0, 11: 0, 12: 20])
        func resolve(at: Date, schedule: ParkHoursSnapshot? = nil) -> LowestWaitPrediction {
            LowestWaitPrediction.resolve(history: history, rideID: 1, park: park,
                hours: schedule ?? hours(), snapshot: snapshot, failed: false, now: at)
        }
        let current = resolve(at: now)
        XCTAssertEqual(current.window?.minutes, 0, "An observed zero is usable evidence")
        XCTAssertEqual(current.window?.start, now, "Equal minima choose the first remaining slot")
        XCTAssertEqual(current.window?.end, date("2026-10-13T15:00:00Z"))
        let clipped = resolve(at: now, schedule: hours(close: "2026-10-13T14:45:00Z"))
        XCTAssertEqual(clipped.window?.end, date("2026-10-13T14:45:00Z"))
        XCTAssertEqual(clipped.supportedHours, 1)
        XCTAssertNil(resolve(at: now, schedule: hours(close: "2026-10-13T14:30:00Z")).window)
    }

    @MainActor
    func testLowestWaitPredictionUsesProviderCheckTimeAndRejectsExpiredOrFutureEvidence() throws {
        func snapshot(checkedAt: Date, versionAt: Date? = nil) throws -> LiveParkSnapshot {
            try liveSnapshot { json in
                json["themeParksWiki"] = ["available": true, "cacheStale": false,
                    "fetchedAt": checkedAt.timeIntervalSince1970, "matchedRideCount": 1, "unmatchedRides": [],
                    "role": "PRIMARY", "statusSemantics": "RAW_PROVIDER_STATUS", "usedForWaitTimes": true,
                    "usedForOperationalTraining": true,
                    "source": ["name": "ThemeParks.wiki", "label": "Waits", "url": "https://themeparks.wiki",
                        "termsUrl": "https://themeparks.wiki", "updateCadenceMinutes": 5]]
                let ride = (json["rides"] as! [[String: Any]])[0]
                json["rides"] = (1...6).map { id -> [String: Any] in
                    var row = ride; row["id"] = id
                    row["lastUpdated"] = (versionAt ?? now).timeIntervalSince1970
                    return row
                }
            }
        }
        func resolve(_ value: LiveParkSnapshot) -> LowestWaitPrediction {
            LowestWaitPrediction.resolve(history: seeded(), rideID: 1, park: park,
                hours: hours(), snapshot: value, failed: false, now: now)
        }
        let checkedAt = now.addingTimeInterval(-299)
        let current = resolve(try snapshot(checkedAt: checkedAt))
        XCTAssertNotNil(current.window)
        XCTAssertEqual(current.sourceCheckedAt, checkedAt,
                       "A new API response cannot make the upstream check newer")
        XCTAssertFalse(current.points.isEmpty)
        XCTAssertTrue(current.points.allSatisfy(\.crowdAdjusted))
        for offset in [TimeInterval(-300), -900, 121] {
            let invalidSource = resolve(try snapshot(checkedAt: now.addingTimeInterval(offset)))
            XCTAssertNil(invalidSource.window)
            XCTAssertNil(invalidSource.sourceCheckedAt)
            XCTAssertEqual(invalidSource.points.count, current.points.count)
            XCTAssertTrue(invalidSource.points.allSatisfy { !$0.crowdAdjusted }, "An invalid source check cannot adjust the history chart")
            XCTAssertNil(resolve(try snapshot(checkedAt: now, versionAt: now.addingTimeInterval(offset))).window)
        }
    }

    func testOneDayAndUnknownHoursProduceNoInventedPredictions() {
        XCTAssertTrue(seeded(days: ["2026-10-06"]).forecast(rideID: 1, park: park, hours: hours(), snapshot: nil, failed: false, now: now).isEmpty)
        XCTAssertTrue(seeded().forecast(rideID: 1, park: park, hours: nil, snapshot: nil, failed: false, now: now).isEmpty)
        let points = seeded(waits: [12: 30]).forecast(rideID: 1, park: park, hours: hours(), snapshot: nil, failed: false, now: now)
        XCTAssertEqual(points.count, 1, "No interpolation through missing 10 and 11 o’clock hours")
    }

    func testOvernightSessionPreservesPreviousOperatingDayAndStopsAtClosing() {
        let afterMidnight = date("2026-10-14T04:30:00Z")
        let period = hours(open: "2026-10-13T13:00:00Z", close: "2026-10-14T05:00:00Z", at: afterMidnight)
        let points = seeded(waits: [0: 10, 1: 50, 23: 20]).forecast(rideID: 1, park: park, hours: period, snapshot: nil, failed: false, now: afterMidnight)
        XCTAssertEqual(points.count, 1)
        XCTAssertEqual(points.first?.minutes, 10)
        XCTAssertEqual(points.first?.end, date("2026-10-14T05:00:00Z"))
        XCTAssertTrue(seeded().forecast(rideID: 1, park: park, hours: period, snapshot: nil, failed: false, now: date("2026-10-14T05:00:00Z")).isEmpty)
    }

    @MainActor
    func testSupportedUIForecastClockKeepsStaleHistoryAcrossMidnightWithoutRefreshingEvidence() throws {
        let epcot = FloridaPark.epcot
        let bootstrapDate = date("2026-11-02T04:59:30Z") // Nov 1, 11:59:30 PM EST.
        let realDate = date("2026-11-02T05:00:30Z") // Nov 2, 12:00:30 AM EST.
        let arguments = ["--apple-ui-fixtures", "--ride-history-supported"]
        let fresh = ReferenceParkUITestFixture.snapshot(for: epcot, at: bootstrapDate)
        let schedule = try XCTUnwrap(fresh.parkHours)
        let period = try XCTUnwrap(schedule.regular)
        let history = ReferenceParkUITestFixture.learningHistory(park: epcot,
            openingTime: period.openingTime, at: bootstrapDate)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(fresh)) as? [String: Any])
        payload["fetchedAt"] = bootstrapDate.addingTimeInterval(-901).timeIntervalSince1970
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        let stale = try decoder.decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: payload))
        let evaluationDate = DashboardStore.supportedUIForecastEvaluationDate(at: realDate,
            bootstrapDate: bootstrapDate, arguments: arguments)
        XCTAssertEqual(evaluationDate, bootstrapDate)
        XCTAssertEqual(ParkHoursSnapshot.localDate(for: epcot, at: evaluationDate), "2026-11-01")
        XCTAssertEqual(ParkHoursSnapshot.localDate(for: epcot, at: realDate), "2026-11-02")
        XCTAssertEqual(stale.fetchedAt, bootstrapDate.addingTimeInterval(-901),
                       "The fixture clock must not be taken from the deliberately expired snapshot")
        XCTAssertFalse(WaitLearningHistory.fresh(stale.fetchedAt, now: evaluationDate))

        func resolve(_ snapshot: LiveParkSnapshot, at now: Date) -> LowestWaitPrediction {
            LowestWaitPrediction.resolve(history: history, rideID: 10916, park: epcot,
                hours: ParkHoursSnapshot.current(for: epcot, candidates: [snapshot.parkHours], at: now),
                snapshot: snapshot, failed: false, now: now)
        }
        let supported = resolve(fresh, at: evaluationDate)
        XCTAssertEqual(supported.window?.minutes, 10)
        let historyOnly = resolve(stale, at: evaluationDate)
        XCTAssertGreaterThan(historyOnly.points.count, 1,
                             "The enlarged stale modal must still exercise actual historical points")
        XCTAssertEqual(historyOnly.points, supported.points)
        XCTAssertTrue(historyOnly.points.allSatisfy { $0.days == 3 })
        XCTAssertNil(historyOnly.window, "A fixed fixture clock must never turn stale waits into a ride-now suggestion")
        XCTAssertNil(historyOnly.sourceCheckedAt)

        for ordinaryArguments in [[], ["--apple-ui-fixtures"], ["--ride-history-supported"]] {
            XCTAssertEqual(DashboardStore.supportedUIForecastEvaluationDate(at: realDate,
                bootstrapDate: bootstrapDate, arguments: ordinaryArguments), realDate)
        }
        XCTAssertEqual(DashboardStore.supportedUIForecastEvaluationDate(at: realDate,
            bootstrapDate: nil, arguments: arguments), realDate)
        XCTAssertNil(ParkHoursSnapshot.current(for: epcot, candidates: [schedule], at: realDate),
                     "The normal current-date schedule guard remains strict across midnight")
        XCTAssertTrue(resolve(fresh, at: realDate).points.isEmpty)
        let expiredRealDate = bootstrapDate.addingTimeInterval(901)
        let ordinaryDate = DashboardStore.supportedUIForecastEvaluationDate(at: expiredRealDate,
            bootstrapDate: bootstrapDate, arguments: [])
        XCTAssertEqual(ordinaryDate, expiredRealDate)
        XCTAssertFalse(RideWaitPresentation.resolve(rideID: 10916, parkID: epcot.id,
            snapshot: fresh, refreshFailed: false, at: ordinaryDate).isCurrent,
                       "Normal non-fixture evidence must continue to expire in real time")
    }

    @MainActor
    func testReferenceFixtureKeepsThreePriorOperatingDaysAcrossMidnightAndDSTFallback() throws {
        let epcot = FloridaPark.epcot
        let cases: [(name: String, timestamp: String, openingDay: String, priorDays: [String], utcOffset: Int)] = [
            ("Before midnight", "2026-11-01T03:57:00Z", "2026-10-31", ["2026-10-30", "2026-10-29", "2026-10-28"], -4 * 3600),
            ("After midnight", "2026-11-01T04:07:00Z", "2026-10-31", ["2026-10-30", "2026-10-29", "2026-10-28"], -4 * 3600),
            ("Before fallback", "2026-11-01T05:57:00Z", "2026-11-01", ["2026-10-31", "2026-10-30", "2026-10-29"], -4 * 3600),
            ("After fallback", "2026-11-01T06:07:00Z", "2026-11-01", ["2026-10-31", "2026-10-30", "2026-10-29"], -5 * 3600)
        ]
        for sample in cases {
            let fixtureNow = date(sample.timestamp)
            let snapshot = ReferenceParkUITestFixture.snapshot(for: epcot, at: fixtureNow)
            let schedule = try XCTUnwrap(snapshot.parkHours, sample.name)
            let period = try XCTUnwrap(schedule.regular, sample.name)
            let openingDay = WaitLearningHistory.dayKey(period.openingTime, park: epcot)
            XCTAssertEqual(openingDay, sample.openingDay, sample.name)
            XCTAssertEqual(epcot.timeZone.secondsFromGMT(for: fixtureNow), sample.utcOffset, sample.name)
            XCTAssertEqual(snapshot.fetchedAt, fixtureNow, sample.name)
            XCTAssertEqual(schedule.fetchedAt, fixtureNow, sample.name)
            XCTAssertEqual(snapshot.rides.first { $0.id == 10916 }?.lastUpdated, fixtureNow, sample.name)

            let history = ReferenceParkUITestFixture.learningHistory(park: epcot,
                openingTime: period.openingTime, at: fixtureNow)
            XCTAssertEqual(Set(history.bins.values.map(\.day)), Set(sample.priorDays), sample.name)
            XCTAssertTrue(history.bins.values.allSatisfy { $0.day < openingDay && $0.lastSeen < period.openingTime },
                          "\(sample.name): the current operating day must never supply a prior observation")
            let prediction = LowestWaitPrediction.resolve(history: history, rideID: 10916, park: epcot,
                hours: schedule, snapshot: snapshot, failed: false, now: fixtureNow)
            let window = try XCTUnwrap(prediction.window, sample.name)
            XCTAssertEqual(window.minutes, 10, sample.name)
            XCTAssertGreaterThan(prediction.supportedHours, 1, sample.name)
            XCTAssertTrue(prediction.points.allSatisfy { $0.days == 3 && $0.start >= fixtureNow && $0.end <= period.closingTime },
                          "\(sample.name): all supported windows require three prior operating days and stay within the remaining session")
            XCTAssertEqual(prediction.sourceCheckedAt, fixtureNow, sample.name)
        }
    }

    func testParkComparisonPreservesChosenLocalDateAcrossTimeZones() {
        let chosen = date("2026-10-14T04:00:00Z") // midnight in New York
        let converted = WaitLearningHistory.matchingDay(chosen, from: park, to: .sixFlagsMagicMountain)
        XCTAssertEqual(WaitLearningHistory.dayKey(converted, park: .sixFlagsMagicMountain), "2026-10-14")
        XCTAssertEqual(WaitLearningHistory.dayKey(chosen, park: .sixFlagsMagicMountain), "2026-10-13")
    }

    func testFutureAndExpiredSchedulesCannotGenerateForecasts() {
        for at in [now.addingTimeInterval(121), now.addingTimeInterval(-36 * 3600)] {
            XCTAssertTrue(seeded().forecast(rideID: 1, park: park, hours: hours(at: at), snapshot: nil, failed: false, now: now).isEmpty)
        }
    }

    func testParkIsolationAndDifferentWeekdayFallbackRemainLimited() {
        XCTAssertTrue(seeded(parkID: 65).forecast(rideID: 1, park: park, hours: hours(), snapshot: nil, failed: false, now: now).isEmpty)
        let points = seeded(days: ["2026-10-05", "2026-10-04", "2026-10-03"]).forecast(rideID: 1, park: park, hours: hours(), snapshot: nil, failed: false, now: now)
        XCTAssertEqual(points.count, 3)
        XCTAssertTrue(points.allSatisfy { !$0.sameWeekday })
    }

    func testDailyCrowdAndFutureCrowdUseObservedHoursAndDaysOnly() throws {
        let history = seeded()
        let actual = try XCTUnwrap(history.dailyCrowd(park: park, date: date("2026-10-06T14:00:00Z"), now: now))
        XCTAssertEqual(actual.typicalWait, 40)
        XCTAssertEqual(actual.hourCount, 3)
        XCTAssertEqual(actual.score, 4)
        XCTAssertEqual(actual.label, "Busy")
        let expected = try XCTUnwrap(history.dailyCrowd(park: park, date: date("2026-10-20T14:00:00Z"), now: now))
        XCTAssertEqual(expected.days, 3)
        XCTAssertTrue(expected.basis.contains("same weekday"))
        XCTAssertNil(history.dailyCrowd(park: park, date: date("2026-10-07T14:00:00Z"), now: now), "Unobserved past dates stay unavailable")
        XCTAssertNil(seeded(days: ["2026-10-06"]).dailyCrowd(park: park, date: date("2026-10-20T14:00:00Z"), now: now))
    }

    func testSparseCoverageCannotClaimDailyQuietCrowds() {
        var history = seeded(waits: [10: 0])
        for key in history.eligibleCounts.keys { history.eligibleCounts[key] = 100 }
        XCTAssertNil(history.dailyCrowd(park: park, date: date("2026-10-06T14:00:00Z"), now: now))
    }

    func testRestorePrunesFutureExpiredAndMalformedObservationsAndKeepsPreferences() throws {
        let suite = "wait-learning-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([126], forKey: "pivot.favorites.6")
        var history = seeded()
        history.bins["bad"] = WaitLearningBin(parkID: 6, rideID: 2, day: "2026-10-13", weekday: 3, hour: 10, quarters: [0: -1], lastSeen: now)
        history.bins["future"] = WaitLearningBin(parkID: 6, rideID: 3, day: "2026-10-13", weekday: 3, hour: 10, quarters: [0: 0], lastSeen: now.addingTimeInterval(1))
        history.bins["expired"] = WaitLearningBin(parkID: 6, rideID: 4, day: "2026-08-01", weekday: 7, hour: 10, quarters: [0: 0], lastSeen: date("2026-08-01T14:00:00Z"))
        history.save(to: defaults)
        let restored = WaitLearningHistory.load(from: defaults, now: now)
        XCTAssertEqual(restored.bins.count, seeded().bins.count)
        XCTAssertEqual(defaults.array(forKey: "pivot.favorites.6") as? [Int], [126])
        defaults.set(Data("broken".utf8), forKey: WaitLearningHistory.storageKey)
        XCTAssertTrue(WaitLearningHistory.load(from: defaults, now: now).bins.isEmpty)
    }

    func testCrowdScoreBoundsAndFiniteWaitValidation() {
        for wait in [-1.0, Double.nan, Double.infinity, 1441] { XCTAssertFalse(WaitLearningHistory.validWait(wait)) }
        XCTAssertTrue(WaitLearningHistory.validWait(0))
        XCTAssertEqual(ParkCrowdEstimate(typicalWait: 0, rideCount: 5, hourCount: 1, days: 1, basis: "Live").score, 1)
        XCTAssertEqual(ParkCrowdEstimate(typicalWait: 600, rideCount: 5, hourCount: 1, days: 1, basis: "Live").score, 10)
    }
}
