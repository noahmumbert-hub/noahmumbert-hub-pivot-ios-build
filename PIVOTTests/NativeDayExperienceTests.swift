import XCTest
@testable import PIVOT

/// Deterministic unit/persistence coverage. Must be run on Xcode; no Swift SDK exists in the authoring environment.
final class NativeDayExperienceTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-10-04T13:00:00Z")!
    private let park = FloridaPark.magicKingdom
    private let location = AttractionLocation(latitude: 28.416, longitude: -81.581)

    func testCombinedDayConstraintsPreserveParkTimeAndFeasibility() throws {
        let rides = [ride(1), ride(2)]
        let finish = now.addingTimeInterval(11 * 3600)
        let result = try NativePlanConstraints.parse("must do Ride 2, lunch at 1, avoid backtracking and leave by 5",
                                                     day: NativeDayState(), rides: rides, park: park, start: now, end: finish, now: now)
        XCTAssertEqual(result.day.mustDoIDs, [2])
        XCTAssertEqual(result.day.preferShortWalks, true)
        XCTAssertEqual(result.day.visitEnd, now.addingTimeInterval(8 * 3600))
        XCTAssertEqual(result.day.commitments.first?.startAt, now.addingTimeInterval(4 * 3600))
        let route = NativeDayPlanning.build(rides: rides, favoriteIDs: [1], day: result.day, park: park,
                                            startAt: now, endAt: try XCTUnwrap(result.day.visitEnd), now: now)
        XCTAssertTrue(route.stops.contains { $0.rideID == 2 })
        XCTAssertTrue(route.stops.allSatisfy { $0.completeAt <= route.endAt })
        XCTAssertEqual(route.commitments.count, 1)
    }

    func testConstraintsRejectUnknownRideAndConflictingLunch() throws {
        let finish = now.addingTimeInterval(10 * 3600)
        for input in ["must do unknown", "lunch at 1, leave by 1:15", "lunch at 25:75", "leave by 9 am"] {
            XCTAssertThrowsError(try NativePlanConstraints.parse(input, day: NativeDayState(), rides: [ride(1)],
                                                                 park: park, start: now, end: finish, now: now))
        }
        let previous = Data(#"{"progress":{},"start":"entrance","commitments":[]}"#.utf8)
        let decoded = try JSONDecoder().decode(NativeDayState.self, from: previous)
        XCTAssertNil(decoded.mustDoIDs)
        XCTAssertTrue(decoded.isValid)
    }

    func testFeasibleMustDoSurvivesOptionalRideCut() {
        var day = NativeDayState()
        day.mustDoIDs = [2]
        day.start = "ride:2"
        let route = NativeDayPlanning.build(rides: [ride(1, wait: 8, location: location), ride(2, wait: 8, location: location)],
                                            favoriteIDs: [1], day: day, park: park, startAt: now,
                                            endAt: now.addingTimeInterval(24 * 60), now: now)
        XCTAssertEqual(route.stops.map(\.rideID), [2])
        XCTAssertEqual(route.cutRideIDs, [1])
    }

    func testImpossibleMustDoLeavesRoomForFeasibleOptionalVisit() {
        var day = NativeDayState()
        day.mustDoIDs = [2]
        day.start = "ride:1"
        let route = NativeDayPlanning.build(rides: [ride(1, wait: 5, location: location), ride(2, wait: 90, location: location)],
                                            favoriteIDs: [1], day: day, park: park, startAt: now,
                                            endAt: now.addingTimeInterval(30 * 60), now: now)
        XCTAssertEqual(route.stops.map(\.rideID), [1])
        XCTAssertEqual(route.cutRideIDs, [2])
    }

    func testParkLocalDayAcrossUTCAndDaylightSavingBoundaries() {
        let beforeFloridaMidnight = ISO8601DateFormatter().date(from: "2026-10-05T03:59:00Z")!
        let afterFloridaMidnight = ISO8601DateFormatter().date(from: "2026-10-05T04:01:00Z")!
        XCTAssertEqual(NativeDayPlanning.localDay(park: park, at: beforeFloridaMidnight), "2026-10-04")
        XCTAssertEqual(NativeDayPlanning.localDay(park: park, at: afterFloridaMidnight), "2026-10-05")
        for time in ["2026-11-01T05:30:00Z", "2026-11-01T06:30:00Z"] {
            XCTAssertEqual(NativeDayPlanning.localDay(park: park, at: ISO8601DateFormatter().date(from: time)!), "2026-11-01")
        }
    }

    func testCommitmentValidationAndAdjacentWindows() {
        let first = stop(start: 30, end: 60)
        XCTAssertTrue(first.isValid)
        XCTAssertFalse(first.overlaps(stop(start: 60, end: 90)))
        XCTAssertTrue(first.overlaps(stop(start: 59, end: 90)))
        XCTAssertFalse(stop(start: 60, end: 60).isValid)
        XCTAssertFalse(stop(start: 0, end: 721).isValid)
        XCTAssertFalse(NativeDayCommitment(id: "x", title: " ", kind: .lunch, startAt: now, endAt: now.addingTimeInterval(60), bufferMinutes: 0, location: nil).isValid)
    }

    func testReviewedRideAndApproximateLandStarts() {
        let rides = [ride(1, location: location), ride(2, location: AttractionLocation(latitude: 28.418, longitude: -81.583))]
        let actual = NativeDayPlanning.resolveStart("ride:2", rides: rides, park: park)
        XCTAssertEqual(actual.location, rides[1].location)
        let land = NativeDayPlanning.resolveStart("land:Tomorrowland", rides: rides, park: park)
        XCTAssertEqual(land.location?.latitude ?? 0, 28.417, accuracy: 0.000001)
        XCTAssertTrue(land.label.contains("approximate"))
        XCTAssertEqual(NativeDayPlanning.resolveStart("ride:999", rides: rides, park: park).location, NativeDayPlanning.entrance(for: park))
    }

    func testProgressExcludesOnlyDoneAndSkippedRidesAndUndoRestores() {
        let rides = [ride(1), ride(2), ride(3)]
        var day = NativeDayState()
        day.progress = [1: .done, 2: .skip]
        XCTAssertEqual(plan(rides, day: day).stops.map(\.rideID), [3])
        day.progress.removeValue(forKey: 1)
        XCTAssertEqual(Set(plan(rides, day: day).stops.map(\.rideID)), Set([1, 3]))
    }

    func testFixedStopReservesUnknownLocationWalkAndArrivalBuffer() {
        var day = NativeDayState()
        day.commitments = [stop(start: 60, end: 90)]
        let route = plan([ride(1), ride(2), ride(3)], day: day)
        XCTAssertEqual(route.commitments.count, 1)
        XCTAssertEqual(route.commitments[0].transferMinutes, 15)
        XCTAssertEqual(route.commitments[0].leaveBy, now.addingTimeInterval(35 * 60))
        XCTAssertTrue(route.stops.allSatisfy {
            $0.completeAt <= route.commitments[0].leaveBy || $0.arriveAt >= day.commitments[0].endAt
        })
        XCTAssertTrue(route.isValid)
    }

    func testLateAndOutsideWindowWarnings() {
        var day = NativeDayState()
        day.commitments = [stop(start: 5, end: 210)]
        let route = plan([], day: day, endMinutes: 180)
        XCTAssertEqual(route.commitments[0].warnings.count, 2)
        XCTAssertTrue(route.commitments[0].warnings.contains { $0.contains("Not enough time") })
        XCTAssertTrue(route.commitments[0].warnings.contains { $0.contains("after your visit") })
    }

    func testLateTransferDelaysFollowingRouteBeyondCommitmentEnd() throws {
        var day = NativeDayState()
        day.commitments = [stop(start: 5, end: 10)]
        let route = plan([ride(1)], day: day)
        XCTAssertTrue(route.commitments[0].warnings.contains { $0.contains("Not enough time") })
        // Fifteen-minute unknown-location transfer cannot finish at the stop's minute-10 end.
        let next = try XCTUnwrap(route.stops.first)
        let nextDeparture = next.arriveAt.addingTimeInterval(-Double(next.walkMinutes) * 60)
        XCTAssertGreaterThanOrEqual(nextDeparture, now.addingTimeInterval(15 * 60))
    }

    func testPartialFeedKeepsMissingFavoritesVisibleAndDoesNotClaimAllFit() {
        let route = NativeDayPlanning.build(rides: [ride(1)], favoriteIDs: [1, 999], day: NativeDayState(),
                                           park: park, startAt: now, endAt: now.addingTimeInterval(3600), now: now)
        XCTAssertEqual(route.missingRideIDs, [999])
        XCTAssertFalse(route.fitsAll)
    }

    func testDuplicateFeedIDsDoNotCrashOrDuplicateRoute() {
        let item = ride(1)
        let route = plan([item, item])
        XCTAssertEqual(route.stops.count, 1)
    }

    func testUnknownWaitIsUnavailableNotZero() {
        let route = plan([ride(1, wait: nil)])
        XCTAssertTrue(route.stops.isEmpty)
        XCTAssertEqual(route.unavailableRideIDs, [1])
    }

    @MainActor
    func testDoneSkipUndoPersistAndDoNotChangeLegacyFavorites() throws {
        try withStore { store, directory, defaults in
            defaults.set([1, 999], forKey: "pivot.favoriteRides.6")
            try store.setProgress(.done, rideID: 1, park: park, now: now)
            XCTAssertEqual(store.favorites(for: park), [1, 999])
            XCTAssertEqual(store.state(for: park, at: now).progress[1], .done)
            XCTAssertNil(store.state(for: .epcot, at: now).progress[1])
            XCTAssertNil(store.state(for: park, at: now.addingTimeInterval(24 * 3600)).progress[1])
            let reopened = NativeDayExperienceStore(directory: directory, defaults: defaults)
            XCTAssertEqual(reopened.state(for: park, at: now).progress[1], .done)
            try reopened.setProgress(.skip, rideID: 1, park: park, now: now)
            try reopened.setProgress(nil, rideID: 1, park: park, now: now)
            XCTAssertNil(reopened.state(for: park, at: now).progress[1])
            XCTAssertEqual(reopened.favorites(for: park), [1, 999])
        }
    }

    @MainActor
    func testLegacyVisitWindowMigratesBothKeysWithoutDeletingData() throws {
        for label in [NativeDayPlanning.localDay(park: park, at: now), ParkTimeFormatter.parkDate(now, timeZone: park.timeZone)] {
            try withStore { _, directory, defaults in
                let key = "pivot.dayPlan.6.\(label)"
                let end = now.addingTimeInterval(8 * 3600)
                defaults.set(now, forKey: key + ".start")
                defaults.set(end, forKey: key + ".end")
                let reopened = NativeDayExperienceStore(directory: directory, defaults: defaults)
                XCTAssertEqual(reopened.state(for: park, at: now).visitStart, now)
                XCTAssertEqual(reopened.state(for: park, at: now).visitEnd, end)
                try reopened.setProgress(.done, rideID: 1, park: park, now: now)
                XCTAssertEqual(reopened.state(for: park, at: now).visitEnd, end)
                XCTAssertEqual(defaults.object(forKey: key + ".start") as? Date, now)
                XCTAssertEqual(defaults.object(forKey: key + ".end") as? Date, end)
            }
        }
    }

    @MainActor
    func testLegacyWindowRejectsPreviousDayOrInvalidInterval() throws {
        try withStore { store, _, defaults in
            let key = "pivot.dayPlan.6.\(NativeDayPlanning.localDay(park: park, at: now))"
            defaults.set(now.addingTimeInterval(-24 * 3600), forKey: key + ".start")
            defaults.set(now.addingTimeInterval(3600), forKey: key + ".end")
            XCTAssertNil(store.state(for: park, at: now).visitStart)
            defaults.set(now, forKey: key + ".start")
            defaults.set(now.addingTimeInterval(-60), forKey: key + ".end")
            XCTAssertNil(store.state(for: park, at: now).visitStart)
            XCTAssertNotNil(defaults.object(forKey: key + ".start"))
        }
    }

    @MainActor
    func testActiveOvernightWindowAndCommitmentsSurviveLocalMidnight() throws {
        try withStore { store, directory, defaults in
            let start = ISO8601DateFormatter().date(from: "2026-10-05T03:00:00Z")! // 23:00 local
            let afterMidnight = ISO8601DateFormatter().date(from: "2026-10-05T04:10:00Z")!
            let end = ISO8601DateFormatter().date(from: "2026-10-05T05:00:00Z")!
            try store.setVisitWindow(start: start, end: end, park: park, now: start)
            try store.setProgress(.done, rideID: 1, park: park, now: start)
            let fixed = NativeDayCommitment(id: "overnight", title: "Return", kind: .manualReturn,
                                            startAt: afterMidnight.addingTimeInterval(20 * 60), endAt: end,
                                            bufferMinutes: 10, location: nil)
            try store.addCommitment(fixed, park: park, now: start)
            let reopened = NativeDayExperienceStore(directory: directory, defaults: defaults)
            let day = reopened.state(for: park, at: afterMidnight)
            XCTAssertEqual(day.visitStart, start)
            XCTAssertEqual(day.visitEnd, end)
            XCTAssertEqual(day.commitments, [fixed])
            XCTAssertNil(day.progress[1], "Progress intentionally resets for the new park-local day")
            try reopened.setProgress(.skip, rideID: 2, park: park, now: afterMidnight)
            XCTAssertEqual(reopened.state(for: park, at: afterMidnight).commitments, [fixed])
            XCTAssertEqual(reopened.state(for: park, at: start).progress[1], .done)
        }
    }

    @MainActor
    func testFutureVisitIsInheritedOnItsLocalDayBeforeArrival() throws {
        try withStore { store, directory, defaults in
            let arrival = ISO8601DateFormatter().date(from: "2026-10-05T13:00:00Z")! // Tomorrow 09:00 local
            let departure = ISO8601DateFormatter().date(from: "2026-10-05T22:00:00Z")!
            let beforeArrival = ISO8601DateFormatter().date(from: "2026-10-05T12:00:00Z")!
            let lunch = NativeDayCommitment(id: "future-lunch", title: "Lunch", kind: .lunch,
                                            startAt: arrival.addingTimeInterval(3 * 3600), endAt: arrival.addingTimeInterval(4 * 3600),
                                            bufferMinutes: 10, location: nil)
            try store.setVisitWindow(start: arrival, end: departure, park: park, now: now)
            try store.setStart("ride:1", park: park, now: now)
            try store.addCommitment(lunch, park: park, now: now)
            try store.setProgress(.done, rideID: 1, park: park, now: now)
            let reopened = NativeDayExperienceStore(directory: directory, defaults: defaults)
            let day = reopened.state(for: park, at: beforeArrival)
            XCTAssertEqual(day.visitStart, arrival)
            XCTAssertEqual(day.visitEnd, departure)
            XCTAssertEqual(day.start, "ride:1")
            XCTAssertEqual(day.commitments, [lunch])
            XCTAssertTrue(day.progress.isEmpty)
            try reopened.setProgress(.skip, rideID: 2, park: park, now: beforeArrival)
            let persisted = NativeDayExperienceStore(directory: directory, defaults: defaults)
            XCTAssertEqual(persisted.state(for: park, at: beforeArrival).visitStart, arrival)
            XCTAssertEqual(persisted.state(for: park, at: beforeArrival).commitments, [lunch])
        }
    }

    @MainActor
    func testPendingShowAndReturnCarryPastMidnightWithoutExplicitWindow() throws {
        try withStore { store, directory, defaults in
            let beforeMidnight = ISO8601DateFormatter().date(from: "2026-10-05T03:50:00Z")!
            let afterMidnight = ISO8601DateFormatter().date(from: "2026-10-05T04:10:00Z")!
            let showAt = ISO8601DateFormatter().date(from: "2026-10-05T04:30:00Z")!
            let time = LiveShowtime(type: nil, startTime: showAt, endTime: showAt.addingTimeInterval(15 * 60))
            let show = LiveShow(id: "night-show", name: "Night Show", status: nil, showtimes: [time], nextShowAt: nil,
                                nextShowEndAt: nil, nextShowType: nil, sourceUpdatedAt: beforeMidnight)
            let manualReturn = NativeDayCommitment(id: "night-return", title: "Return", kind: .manualReturn,
                                                  startAt: showAt.addingTimeInterval(30 * 60), endAt: showAt.addingTimeInterval(50 * 60),
                                                  bufferMinutes: 10, location: nil)
            try store.addShow(show, showtime: time, park: park, now: beforeMidnight)
            try store.addCommitment(manualReturn, park: park, now: beforeMidnight)
            try store.setProgress(.done, rideID: 1, park: park, now: beforeMidnight)
            XCTAssertNil(store.state(for: park, at: beforeMidnight).visitStart)
            let reopened = NativeDayExperienceStore(directory: directory, defaults: defaults)
            let day = reopened.state(for: park, at: afterMidnight)
            XCTAssertEqual(day.commitments.count, 2)
            XCTAssertTrue(day.commitments.contains { $0.kind == .show && $0.startAt == showAt })
            XCTAssertTrue(day.commitments.contains(manualReturn))
            XCTAssertNil(day.visitStart)
            XCTAssertNil(day.visitEnd)
            XCTAssertTrue(day.progress.isEmpty)
            try reopened.setStart("entrance", park: park, now: afterMidnight)
            let persisted = NativeDayExperienceStore(directory: directory, defaults: defaults)
            XCTAssertEqual(persisted.state(for: park, at: afterMidnight).commitments.count, 2)
        }
    }

    @MainActor
    func testExplicitNewDayRemovalDoesNotResurrectInheritedStops() throws {
        try withStore { store, directory, defaults in
            let beforeMidnight = ISO8601DateFormatter().date(from: "2026-10-05T03:50:00Z")!
            let afterMidnight = ISO8601DateFormatter().date(from: "2026-10-05T04:10:00Z")!
            let stopAt = ISO8601DateFormatter().date(from: "2026-10-05T04:30:00Z")!
            let pending = NativeDayCommitment(id: "pending", title: "Return", kind: .manualReturn,
                                             startAt: stopAt, endAt: stopAt.addingTimeInterval(30 * 60), bufferMinutes: 10, location: nil)
            try store.addCommitment(pending, park: park, now: beforeMidnight)
            XCTAssertEqual(store.state(for: park, at: afterMidnight).commitments, [pending])
            try store.removeCommitment(id: pending.id, park: park, now: afterMidnight)
            XCTAssertTrue(store.state(for: park, at: afterMidnight).commitments.isEmpty)
            let reopened = NativeDayExperienceStore(directory: directory, defaults: defaults)
            XCTAssertTrue(reopened.state(for: park, at: afterMidnight.addingTimeInterval(60)).commitments.isEmpty)
            XCTAssertEqual(reopened.state(for: park, at: beforeMidnight).commitments, [pending], "Prior-day record is retained without overriding an explicit new-day removal")
        }
    }

    @MainActor
    func testOverlapRejectedWithoutChangingSavedDay() throws {
        try withStore { store, _, _ in
            try store.addCommitment(stop(start: 30, end: 60), park: park, now: now)
            XCTAssertThrowsError(try store.addCommitment(stop(start: 45, end: 90), park: park, now: now))
            XCTAssertEqual(store.state(for: park, at: now).commitments.count, 1)
            try store.addCommitment(stop(start: 60, end: 90), park: park, now: now)
            XCTAssertEqual(store.state(for: park, at: now).commitments.count, 2)
        }
    }

    @MainActor
    func testAddShowUsesPublishedEndOrExplicitThirtyMinuteAssumption() throws {
        try withStore { store, _, _ in
            let time = LiveShowtime(type: nil, startTime: now.addingTimeInterval(3600), endTime: nil)
            let show = LiveShow(id: "show", name: "Parade", status: nil, showtimes: [time], nextShowAt: nil,
                                nextShowEndAt: nil, nextShowType: nil, sourceUpdatedAt: now)
            try store.addShow(show, showtime: time, park: park, now: now)
            let saved = try XCTUnwrap(store.state(for: park, at: now).commitments.first)
            XCTAssertEqual(saved.endAt.timeIntervalSince(saved.startAt), 30 * 60)
            XCTAssertEqual(saved.bufferMinutes, 15)
            XCTAssertTrue(saved.note?.contains("30 minutes") == true)
            XCTAssertThrowsError(try store.addShow(show, showtime: time, park: park, now: now))
        }
    }

    func testMagicMountainRetirementFiltersBundledMapEvenWithoutLiveData() throws {
        let park = FloridaPark.sixFlagsMagicMountain
        let bundled = try XCTUnwrap(ParkMapCatalog.load().parks[String(park.id)])
        let x2ID = 54_316_865_275_675
        let entityID = "7ac167da-22ac-45f9-b0c7-4836dd7d8573"
        let activeIDs = bundled.activePoints(for: park).map(\.id)
        XCTAssertTrue(bundled.points.contains { $0.rideId == x2ID })
        XCTAssertEqual(activeIDs, bundled.points.filter { $0.rideId != x2ID }.map(\.id))
        XCTAssertTrue(bundled.activePoints(for: park).contains { $0.rideId == 6_173_967_272_242 })
        XCTAssertTrue(NativeRetiredAttractions.excludes(parkID: park.id, rideID: 999, name: "Renamed", entityID: entityID))
        XCTAssertFalse(NativeRetiredAttractions.excludes(parkID: park.id, rideID: 999, name: "X2"))
        XCTAssertFalse(NativeRetiredAttractions.excludes(parkID: 33, rideID: x2ID, name: "X2", entityID: entityID))
    }

    @MainActor
    func testX2IsExcludedFromCurrentWaitsAndRoutingWhileSavedHistorySurvivesColdLaunch() throws {
        let park = FloridaPark.sixFlagsMagicMountain
        var x2 = ride(54_316_865_275_675, name: "X2", wait: 15)
        x2.details = RideDetails(reviewedAt: "2026-08-01", facts: [], sources: [], unverified: [], riderNote: "Saved X2 note")
        let control = ride(6_173_967_272_242, name: "WONDER WOMAN™ Flight of Courage")
        let favorites: Set<Int> = [x2.id, control.id]
        func route(_ rides: [LiveRide]) -> NativeDayRoute {
            NativeDayPlanning.build(rides: rides, favoriteIDs: favorites, day: NativeDayState(), park: park,
                                    startAt: now, endAt: now.addingTimeInterval(3 * 3600), now: now)
        }
        try withStore { store, directory, defaults in
            var historical = snapshot(for: park)
            historical.rides = [x2, control]
            let savedRoute = route(historical.rides)
            XCTAssertTrue(savedRoute.stops.contains { $0.rideID == x2.id && $0.rideName == "X2" })
            store.setFavorite(true, rideID: x2.id, park: park)
            try store.savePack(snapshot: historical, park: park, route: savedRoute, sourceIsLive: true, now: now)
            try store.setProgress(.done, rideID: x2.id, park: park, now: now)

            for providerRows in [[control], [x2, control]] {
                var raw = historical
                raw.rides = providerRows
                let current = NativeRetiredAttractions.applying(to: raw)
                XCTAssertEqual(current.rides.map(\.id), [control.id])
                XCTAssertEqual(current.metrics.openCount, 1)
                XCTAssertEqual(route(current.rides).stops.map(\.rideID), [control.id])
            }

            let reopened = NativeDayExperienceStore(directory: directory, defaults: defaults)
            let pack = try XCTUnwrap(reopened.pack(for: park))
            XCTAssertEqual(pack.route, savedRoute)
            let savedRide = try XCTUnwrap(pack.rides.first { $0.id == x2.id })
            XCTAssertEqual(savedRide.name, "X2")
            XCTAssertEqual(savedRide.savedWaitMinutes, 15)
            XCTAssertEqual(savedRide.details?.riderNote, "Saved X2 note")
            XCTAssertTrue(reopened.favorites(for: park).contains(x2.id))
            XCTAssertEqual(reopened.state(for: park, at: now).progress[x2.id], .done)
        }
    }

    @MainActor
    func testExplicitPackSaveColdLaunchAndImmutableProgress() throws {
        try withStore { store, directory, defaults in
            store.setFavorite(true, rideID: 1, park: park)
            let snapshot = snapshot()
            let route = plan(snapshot.rides)
            try store.savePack(snapshot: snapshot, park: park, route: route, sourceIsLive: true, now: now)
            try store.setProgress(.done, rideID: 1, park: park, now: now)
            XCTAssertNil(store.pack(for: park)?.day.progress[1], "Progress edits must not silently change a saved pack")
            let reopened = NativeDayExperienceStore(directory: directory, defaults: defaults)
            let pack = try XCTUnwrap(reopened.pack(for: park))
            XCTAssertEqual(pack.savedAt, now)
            XCTAssertEqual(pack.fetchedAt, now)
            XCTAssertEqual(pack.route?.stops.count, 1)
            XCTAssertEqual(reopened.state(for: park, at: now).progress[1], .done)
            try reopened.savePack(snapshot: snapshot, park: park, route: nil, sourceIsLive: true, now: now)
            XCTAssertEqual(reopened.pack(for: park)?.day.progress[1], .done)
        }
    }

    @MainActor
    func testOfflinePackPayloadHasNoLiveOrForecastFields() throws {
        try withStore { store, directory, _ in
            try store.savePack(snapshot: snapshot(), park: park, route: nil, sourceIsLive: true, now: now)
            let data = try Data(contentsOf: directory.appendingPathComponent("pack-v1-6.json"))
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let rides = try XCTUnwrap(object["rides"] as? [[String: Any]])
            XCTAssertNil(rides.first?["estimate"])
            XCTAssertNil(rides.first?["delayEvidence"])
            XCTAssertNil(rides.first?["trend"])
            XCTAssertNil(object["feedHealthy"])
            XCTAssertNil(object["weather"])
            XCTAssertEqual(rides.first?["savedWaitMinutes"] as? Int, 5)
        }
    }

    @MainActor
    func testStaleOrFailedSourceCannotReplacePack() throws {
        try withStore { store, _, _ in
            try store.savePack(snapshot: snapshot(), park: park, route: nil, sourceIsLive: true, now: now)
            XCTAssertThrowsError(try store.savePack(snapshot: snapshot(), park: park, route: nil, sourceIsLive: false, now: now))
            XCTAssertThrowsError(try store.savePack(snapshot: snapshot(), park: park, route: nil, sourceIsLive: true, now: now.addingTimeInterval(901)))
            XCTAssertEqual(store.pack(for: park)?.savedAt, now)
        }
    }

    @MainActor
    func testCorruptPackDoesNotBlockGoodPackOrLaunch() throws {
        try withStore { store, directory, defaults in
            try store.savePack(snapshot: snapshot(), park: park, route: nil, sourceIsLive: true, now: now)
            try Data("{damaged".utf8).write(to: directory.appendingPathComponent("pack-v1-5.json"))
            let reopened = NativeDayExperienceStore(directory: directory, defaults: defaults)
            XCTAssertNotNil(reopened.pack(for: park))
            XCTAssertNil(reopened.pack(for: .epcot))
            XCTAssertNotNil(reopened.storageMessage)
        }
    }

    @MainActor
    func testOversizedEarlierParkDoesNotHideLaterGoodPack() throws {
        try withStore { store, directory, defaults in
            try store.savePack(snapshot: snapshot(), park: park, route: nil, sourceIsLive: true, now: now)
            try Data(repeating: 32, count: NativeDayExperienceStore.maximumTotalBytes + 1)
                .write(to: directory.appendingPathComponent("pack-v1-5.json"))
            let reopened = NativeDayExperienceStore(directory: directory, defaults: defaults)
            XCTAssertNotNil(reopened.pack(for: park))
            XCTAssertNil(reopened.pack(for: .epcot))
            XCTAssertTrue(reopened.hasPackFile(for: .epcot))
            try reopened.removePack(for: .epcot)
            XCTAssertFalse(reopened.hasPackFile(for: .epcot))
        }
    }

    @MainActor
    func testOversizedPackRejectedBeforeReadingPayload() throws {
        try withStore { _, directory, defaults in
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(repeating: 32, count: NativeDayExperienceStore.maximumPackBytes + 1)
                .write(to: directory.appendingPathComponent("pack-v1-6.json"))
            let reopened = NativeDayExperienceStore(directory: directory, defaults: defaults)
            XCTAssertNil(reopened.pack(for: park))
            XCTAssertNotNil(reopened.storageMessage)
        }
    }

    @MainActor
    func testQuotaFailureKeepsPreviouslySavedPack() throws {
        try withStore { store, directory, _ in
            try store.savePack(snapshot: snapshot(), park: park, route: nil, sourceIsLive: true, now: now)
            let old = try Data(contentsOf: directory.appendingPathComponent("pack-v1-6.json"))
            try Data(repeating: 32, count: NativeDayExperienceStore.maximumTotalBytes)
                .write(to: directory.appendingPathComponent("pack-v1-5.json"))
            XCTAssertThrowsError(try store.savePack(snapshot: snapshot(), park: park, route: nil, sourceIsLive: true, now: now))
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("pack-v1-6.json")), old)
            XCTAssertNotNil(store.storageMessage)
        }
    }

    @MainActor
    func testDayStateCountIsBounded() throws {
        try withStore { store, _, _ in
            for index in 0..<100 {
                try store.setProgress(.done, rideID: 1, park: park, now: now.addingTimeInterval(Double(index) * 24 * 3600))
            }
            XCTAssertTrue(store.state(for: park, at: now).progress.isEmpty)
            XCTAssertEqual(store.state(for: park, at: now.addingTimeInterval(99 * 24 * 3600)).progress[1], .done)
        }
    }

    private func stop(start: Int, end: Int) -> NativeDayCommitment {
        NativeDayCommitment(id: "stop-\(start)-\(end)", title: "Lunch", kind: .lunch,
                            startAt: now.addingTimeInterval(Double(start) * 60), endAt: now.addingTimeInterval(Double(end) * 60),
                            bufferMinutes: 10, location: nil)
    }

    private func plan(_ rides: [LiveRide], day: NativeDayState = NativeDayState(), endMinutes: Int = 180) -> NativeDayRoute {
        NativeDayPlanning.build(rides: rides, favoriteIDs: Set(rides.map(\.id)), day: day, park: park,
                                startAt: now, endAt: now.addingTimeInterval(Double(endMinutes) * 60), now: now)
    }

    @MainActor
    private func withStore(_ block: (NativeDayExperienceStore, URL, UserDefaults) throws -> Void) throws {
        let suite = "PIVOTNativeDayTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        try block(NativeDayExperienceStore(directory: directory, defaults: defaults), directory, defaults)
    }

    private func ride(_ id: Int, name: String? = nil, wait: Int? = 5, location: AttractionLocation? = nil, observed: Date? = nil) -> LiveRide {
        LiveRide(id: id, name: name ?? "Ride \(id)", land: "Tomorrowland", status: .open, isOpen: true, waitTime: wait,
                 lastUpdated: observed ?? now, downSince: nil, elapsedDownMinutes: nil, minimumDownMinutes: nil,
                 estimate: nil, estimateReason: nil, delayType: nil, delayEvidence: nil, weatherExposure: "INDOOR",
                 radarEligible: true, radarCategory: "RIDE", reopenPending: false, trend: [], location: location,
                 themeParksWikiStatus: nil, waitTimeSource: "THEMEPARKS_WIKI", scheduledClosure: nil,
                 statusAgreement: nil, statusProvenance: nil, statusComparisonReason: nil, scheduledReason: nil, operatingWindow: nil)
    }

    private func snapshot(for park: FloridaPark = .magicKingdom) -> LiveParkSnapshot {
        LiveParkSnapshot(parkId: park.id, park: ParkMetadata(name: park.name, destination: park.destination,
                                                    operatorName: park.operatorName, country: park.country, timezone: park.timeZone.identifier),
                         parkActive: true, feedHealthy: true, fetchedAt: now, sourceUpdatedAt: now,
                         sourceUpdatedAtByProvider: nil, cacheAgeSeconds: 0, rides: [ride(1)],
                         metrics: ParkMetrics(openCount: 1, downCount: 0, scheduledCount: 0, averageWait: 5, reportingCount: 1),
                         source: SourceDetails(name: "ThemeParks.wiki", url: "https://www.themeparks.wiki/", updateCadenceMinutes: 5),
                         themeParksWiki: nil, weather: makeWeather(at: now))
    }
    private func makeWeather(at date: Date) -> WeatherSnapshot {
        WeatherSnapshot(
            location: WeatherLocation(parkId: 6, parkName: "Magic Kingdom Park", latitude: 28.4177, longitude: -81.5812),
            fetchedAt: date,
            condition: "Partly Cloudy",
            temperatureF: 84,
            windMph: 8,
            precipitationChance: 20,
            observedThunderstorm: false,
            forecastThunderstorm: false,
            forecastThunderstormUntil: nil,
            convectiveAlertLevel: nil,
            activeAlerts: [],
            nws: NWSDetails(
                status: "LIVE",
                observedAt: date,
                forecastUpdatedAt: date,
                alertsCheckedAt: date,
                observationStatus: "LIVE",
                forecastStatus: "LIVE",
                alertsStatus: "LIVE",
                stationName: "KMCO",
                url: "https://weather.gov/"
            ),
            lightning: LightningDetails(
                status: "LIVE",
                checkedAt: date,
                densityDetectedAt: [],
                parkCoordinateDensityDetectedAt: [],
                lastDensityDetectedAt: nil,
                nearestPositiveSampleMiles: nil,
                sampleRadiusMiles: 5,
                periodsDetected30Minutes: 0,
                maximumStrikeDensity: nil,
                coverageMinutes: 30,
                sourceUpdatedAt: date,
                url: "https://nowcoast.noaa.gov/",
                clearSinceAt: nil,
                clearMinutes: 0,
                requiredClearMinutes: 30,
                clearanceAt: nil,
                clearanceVerifiedAt: nil,
                clearanceState: "UNKNOWN",
                completeFrames30Minutes: 0,
                gridResolutionMiles: 5
            ),
            radar: RadarDetails(
                status: "LIVE",
                checkedAt: date,
                sourceUpdatedAt: date,
                sampleRadiusMiles: 5,
                maximumReflectivityDbz: 0,
                trend: "CLEAR",
                trendDbzPerMinute: 0,
                projectedClearAt: date,
                coverageMinutes: 28,
                url: "https://nowcoast.noaa.gov/"
            )
        )
    }
}

// MARK: - Live disruptions, consent and the saved itinerary

extension NativeDayExperienceTests {
    private func minutes(_ count: Int) -> Date { now.addingTimeInterval(Double(count) * 60) }

    private func fixed(_ title: String, _ start: Int, _ end: Int, buffer: Int = 5,
                       kind: NativeCommitmentKind = .show, place: AttractionLocation? = nil) -> NativeDayCommitment {
        NativeDayCommitment(id: title, title: title, kind: kind, startAt: minutes(start), endAt: minutes(end),
                            bufferMinutes: buffer, location: place)
    }

    private func feed(_ rides: [LiveRide], live: Bool = true, after: Int = 0) -> NativePlanFeed {
        var current = snapshot()
        current.rides = rides
        return NativePlanFeed(park: park, snapshot: current, sourceIsLive: live, now: minutes(after))
    }

    private func order(_ rides: [LiveRide], _ day: NativeDayState, end: Int = 180,
                       favorites: Set<Int>? = nil) throws -> NativePlanSession {
        let ids = favorites ?? Set(rides.map(\.id))
        let route = try XCTUnwrap(feed(rides).build(favorites: ids, day: day, start: now, end: minutes(end)))
        return NativePlanSession(favorites: ids, route: route)
    }

    private func closed(_ ride: LiveRide) -> LiveRide {
        var down = ride
        down.status = .down
        down.isOpen = false
        down.waitTime = nil
        return down
    }

    func testPlanDistinguishesDownFromScheduledWhileOfferingTheSameSafeSwap() throws {
        let a = ride(1, location: location)
        let b = ride(2, location: location)
        let day = NativeDayState(start: "ride:1")
        let original = try order([a, b], day)
        let down = closed(a)
        var scheduled = down
        scheduled.status = .scheduled
        let outage = NativePlanReview.evaluate(original, day: day, feed: feed([down, b]))
        let maintenance = NativePlanReview.evaluate(original, day: day, feed: feed([scheduled, b]))
        XCTAssertEqual(outage.choice?.keep.wait.label, "Down")
        XCTAssertTrue(outage.issue?.contains("Ride 1 is down.") == true)
        XCTAssertEqual(maintenance.choice?.keep.wait.label, "Closed")
        XCTAssertTrue(maintenance.issue?.contains("Ride 1 is closed.") == true)
        XCTAssertEqual(outage.choice?.swap?.id, b.id)
        XCTAssertEqual(maintenance.choice?.swap?.id, b.id)
        XCTAssertEqual(feed([down], live: false)[a.id], .unknown)
    }

    @MainActor
    func testClosureNeedsConsentAndUndoRestoresExactOrderAfterRelaunchEvenOffline() throws {
        try withStore { store, directory, defaults in
            let a = ride(1, location: location)
            let b = ride(2, location: location)
            let c = ride(3, location: location)
            let rides = [a, b, c, ride(4), ride(5)]
            for id in [1, 2, 4, 5] { store.setFavorite(true, rideID: id, park: park) }
            try store.setProgress(.done, rideID: 4, park: park, now: now)
            try store.setProgress(.skip, rideID: 5, park: park, now: now)
            try store.setStart("ride:1", park: park, now: now)
            try store.setVisitWindow(start: now, end: minutes(240), park: park, now: now)
            try store.addCommitment(fixed("Castle show", 70, 90), park: park, now: now)
            try store.addCommitment(fixed("Lunch", 115, 145, kind: .lunch), park: park, now: now)
            try store.addCommitment(fixed("Return", 185, 200, kind: .manualReturn), park: park, now: now)
            let constraints = try NativePlanConstraints.parse("must do Ride 3, avoid backtracking",
                day: store.state(for: park, at: now), rides: rides, park: park, start: now, end: minutes(240), now: now)
            try store.applyConstraints(constraints, park: park, now: now)
            let day = store.state(for: park, at: now)
            let ids = store.favorites(for: park)
            let original = try order(rides, day, end: 240, favorites: ids)
            XCTAssertEqual(original.route.stops.map(\.id), [1, 2, 3])
            try store.remember(original.route, day: day, favorites: ids, park: park, now: now)
            var snap = snapshot()
            snap.rides = rides
            try store.savePack(snapshot: snap, park: park, route: original.route, sourceIsLive: true, now: now)
            let update = feed([closed(a), b, c], after: 2)
            let comparison = try XCTUnwrap(NativePlanReview.evaluate(original, day: day, feed: update).choice)
            XCTAssertEqual(comparison.keep.wait, .down)
            XCTAssertNil(comparison.keep.margin, "An outage has no assumed end time")
            XCTAssertEqual(comparison.keep.walkMinutes, 1)
            XCTAssertEqual(comparison.savedWait, 5)
            XCTAssertEqual(comparison.swap?.wait, .posted(5))
            XCTAssertEqual(comparison.swap?.id, 2)
            XCTAssertEqual(comparison.swap?.transferMinutes, 15)
            XCTAssertEqual(comparison.swap?.margin, 20)
            XCTAssertEqual(comparison.fixed?.title, "Castle show")
            // Doing nothing, keeping and refreshing do not change a byte of the order.
            try store.remember(try XCTUnwrap(comparison.proposedRoute), day: day, favorites: ids, park: park, now: minutes(2))
            XCTAssertEqual(store.plan(for: park, at: now), original)
            try store.accept(comparison, in: original, feed: update)
            let accepted = try XCTUnwrap(store.plan(for: park, at: now))
            XCTAssertEqual(accepted.route.stops.map(\.id), [2, 3])
            XCTAssertEqual(accepted.route.unavailableRideIDs, [1])
            XCTAssertEqual(accepted.route.commitments.map(\.commitment), day.commitments)
            XCTAssertEqual(accepted.route.endAt, day.visitEnd)
            XCTAssertEqual(store.state(for: park, at: now), day)
            XCTAssertEqual(store.favorites(for: park), ids)
            XCTAssertEqual(store.pack(for: park)?.route, original.route)
            XCTAssertThrowsError(try store.accept(comparison, in: original, feed: update))
            let restored = NativeDayExperienceStore(directory: directory, defaults: defaults)
            XCTAssertEqual(restored.plan(for: park, at: now), accepted)
            XCTAssertNil(restored.plan(for: .epcot, at: now))
            XCTAssertNil(restored.plan(for: park, at: minutes(24 * 60)))
            try restored.undoSwap(in: accepted, park: park, now: minutes(3))
            XCTAssertEqual(restored.plan(for: park, at: now), original)
            XCTAssertEqual(restored.state(for: park, at: now), day)
            XCTAssertThrowsError(try restored.undoSwap(in: accepted, park: park, now: now))
        }
    }

    func testLongWalkBackToShowRejectsFastWaitIncludingBuffer() throws {
        let far = AttractionLocation(latitude: 28.430, longitude: -81.581)
        let a = ride(1, wait: 5, location: location)
        let b = ride(2, wait: 0, location: far)
        let day = NativeDayState(start: "ride:1", commitments: [fixed("Matinee", 50, 70, buffer: 7, place: location)])
        let plan = try order([a, b], day)
        XCTAssertEqual(plan.route.stops.map(\.id), [1, 2])
        XCTAssertGreaterThan(plan.route.stops[1].arriveAt, minutes(70))
        let update = feed([ride(1, wait: 20, location: location), b])
        let review = NativePlanReview.evaluate(plan, day: day, feed: update)
        let choice = try XCTUnwrap(review.choice)
        XCTAssertEqual(choice.keep.wait, .posted(20))
        XCTAssertEqual(choice.keep.margin, 13)
        XCTAssertEqual(choice.keep.transferMinutes, 1)
        XCTAssertNil(choice.swap)
        XCTAssertNil(choice.proposedRoute)
        XCTAssertTrue(choice.reason?.contains("Matinee") == true)
        XCTAssertTrue(choice.reason?.contains("27 min walk") == true)
        XCTAssertTrue(choice.reason?.contains("7 min arrival buffer") == true)
        XCTAssertEqual(review.liveRoute?.stops.map(\.id), [1, 2])
    }

    func testWaitRiseThresholdPreservesMustDoAndAllOtherSlots() throws {
        let rides = [1, 2, 3].map { ride($0, location: location) }
        let day = NativeDayState(start: "ride:1", mustDoIDs: [1, 3])
        let plan = try order(rides, day)
        var next = rides
        next[0].waitTime = 19
        let normal = NativePlanReview.evaluate(plan, day: day, feed: feed(next.reversed()))
        XCTAssertNil(normal.choice)
        XCTAssertEqual(normal.liveRoute?.stops.map(\.id), [1, 2, 3])
        next[0].waitTime = 20
        next[2].waitTime = 0
        let change = try XCTUnwrap(NativePlanReview.evaluate(plan, day: day, feed: feed(next)).choice)
        XCTAssertNil(change.fixed)
        XCTAssertEqual(change.fixedName, "Departure")
        XCTAssertEqual(change.proposedRoute?.stops.map(\.id), [3, 2, 1])
        XCTAssertEqual(change.keep.margin, 128)
        XCTAssertEqual(change.swap?.margin, 128)
        XCTAssertEqual(change.keep.interveningRides, 2)
        XCTAssertEqual(change.swap?.interveningRides, 2)
        next[0] = closed(rides[0])
        let closedPriority = try XCTUnwrap(NativePlanReview.evaluate(plan, day: day, feed: feed(next)).choice)
        XCTAssertNil(closedPriority.swap)
        XCTAssertTrue(closedPriority.reason?.contains("must-do") == true)
    }

    func testWeakServiceExpiredSourceMissingWaitAndProvisionalReopenNeverRank() throws {
        let a = ride(1, location: location)
        let b = ride(2, location: location)
        let day = NativeDayState(start: "ride:1")
        let plan = try order([a, b], day)
        // The same park poll must stop authorizing a swap at the provider cutoff.
        var poll = snapshot()
        poll.rides = [closed(a), b]
        let recent = NativePlanFeed(park: park, snapshot: poll, sourceIsLive: true, now: now.addingTimeInterval(299))
        XCTAssertEqual(NativePlanReview.evaluate(plan, day: day, feed: recent).choice?.swap?.id, 2)
        for stale in [feed([closed(a), b], live: false), feed([closed(a), b], after: 5),
                      feed([closed(a), b], after: 15),
                      NativePlanFeed(park: park, snapshot: snapshot(for: .epcot), sourceIsLive: true, now: now)] {
            XCTAssertFalse(stale.isLive)
            let review = NativePlanReview.evaluate(plan, day: day, feed: stale)
            XCTAssertNil(review.choice)
            XCTAssertNil(review.liveRoute)
            XCTAssertTrue(review.issue?.contains("No fresh wait") == true)
        }
        var pending = b
        pending.reopenPending = true
        for rows in [[closed(a)], [closed(a), b, b], [closed(a), pending],
                     [closed(a), ride(2, wait: nil)], [closed(a), ride(2, wait: 241)]] {
            let choice = try XCTUnwrap(NativePlanReview.evaluate(plan, day: day, feed: feed(rows)).choice)
            XCTAssertNil(choice.proposedRoute)
            XCTAssertNil(choice.swap)
            XCTAssertTrue(choice.reason?.contains("fresh posted wait") == true)
        }
        let noWait = NativePlanReview.evaluate(plan, day: day, feed: feed([ride(1, wait: nil), b]))
        XCTAssertNil(noWait.choice)
        XCTAssertNil(noWait.liveRoute)
        XCTAssertTrue(noWait.issue?.contains("No fresh wait for Ride 1") == true)
        var contradictory = a
        contradictory.status = .down
        let unconfirmed = NativePlanReview.evaluate(plan, day: day, feed: feed([contradictory, b]))
        XCTAssertNil(unconfirmed.choice, "An open ride marked down isn't a confirmed closure")
        XCTAssertNil(unconfirmed.liveRoute)
    }

    @MainActor
    func testTapRejectsChangedOfferExpiredClockNewProgressAndEditedDay() throws {
        try withStore { store, _, _ in
            for id in [1, 2] { store.setFavorite(true, rideID: id, park: park) }
            let a = ride(1, location: location)
            let b = ride(2, location: location)
            let day = NativeDayState()
            let original = try order([a, b], day)
            try store.remember(original.route, day: day, favorites: [1, 2], park: park, now: now)
            let update = feed([closed(a), b])
            let choice = try XCTUnwrap(NativePlanReview.evaluate(original, day: day, feed: update).choice)
            for changed in [feed([a, b]), feed([closed(a), ride(2, wait: 30, location: location)]),
                            feed([closed(a), b], after: 2), feed([closed(a), b], after: 16),
                            feed([closed(a), b], live: false)] {
                XCTAssertThrowsError(try store.accept(choice, in: original, feed: changed))
                XCTAssertEqual(store.plan(for: park, at: now), original)
            }
            try store.setProgress(.done, rideID: 2, park: park, now: now)
            XCTAssertThrowsError(try store.accept(choice, in: original, feed: update))
            try store.addCommitment(fixed("New show", 10, 40), park: park, now: now)
            XCTAssertThrowsError(try store.accept(choice, in: original, feed: update))
            XCTAssertEqual(store.state(for: park, at: now).progress, [2: .done])
        }
    }

    func testLaterDepartureStillBlocksAnOtherwiseValidSwapBeforeLunch() throws {
        let a = ride(1, location: location)
        let b = ride(2, location: location)
        let day = NativeDayState(start: "ride:1", commitments: [fixed("Lunch", 30, 60, kind: .lunch, place: location)],
                                 mustDoIDs: [1])
        let plan = try order([a, b], day, end: 80)
        XCTAssertEqual(plan.route.stops.map(\.id), [1, 2])
        let change = try XCTUnwrap(NativePlanReview.evaluate(plan, day: day,
            feed: feed([ride(1, wait: 25, location: location), b])).choice)
        XCTAssertEqual(change.keep.margin, -10)
        XCTAssertNil(change.proposedRoute)
        XCTAssertTrue(change.reason?.contains("departure") == true)
    }
}

extension NativeDayExperienceTests {
    @MainActor
    func testManualEditsProtectOrderUntilAnExplicitPreviewIsApplied() throws {
        try withStore { store, _, _ in
            let east = AttractionLocation(latitude: location.latitude, longitude: -81.577)
            let rides = [ride(1, location: location), ride(2, location: east), ride(3, location: east)]
            for id in [1, 2] { store.setFavorite(true, rideID: id, park: park) }
            let initial = try order(rides, NativeDayState(), favorites: [1, 2])
            try store.remember(initial.route, day: NativeDayState(), favorites: [1, 2], park: park, now: now)
            XCTAssertEqual(initial.route.stops.map(\.id), [1, 2])
            try store.setStart("ride:2", park: park, now: now)
            try store.setVisitWindow(start: now, end: minutes(155), park: park, now: now)
            try store.addCommitment(fixed("Lunch", 90, 120, kind: .lunch), park: park, now: now)
            store.setFavorite(true, rideID: 3, park: park)
            let stored = try XCTUnwrap(store.plan(for: park, at: now))
            let day = store.state(for: park, at: now)
            let current = try XCTUnwrap(NativePlanReview.evaluate(stored, day: day, feed: feed(rides)).liveRoute)
            XCTAssertEqual(current.stops.map(\.id), [1, 2])
            XCTAssertEqual(current.endAt, minutes(155))
            XCTAssertEqual(current.commitments.first?.commitment.title, "Lunch")
            XCTAssertEqual(current.cutRideIDs, [3])
            let preview = try order(rides, day, end: 155)
            XCTAssertEqual(preview.route.stops.first?.id, 2)
            XCTAssertEqual(store.plan(for: park, at: now)?.route, initial.route)
            try store.applyConstraints(NativePlanConstraints(day: day, reasons: []), park: park, now: now,
                                       previewedRoute: preview.route)
            XCTAssertEqual(store.plan(for: park, at: now)?.route, preview.route)
        }
    }

    func testStaleRideInFreshParkIsNotAChoiceOrAnInitialLiveWait() throws {
        let a = ride(1, location: location)
        let b = ride(2, location: location)
        let day = NativeDayState(start: "ride:1")
        let original = try order([a, b], day)
        for date in [minutes(-5), minutes(-15), minutes(3)] {
            let stale = ride(2, wait: 0, location: location, observed: date)
            let update = feed([closed(a), stale])
            XCTAssertTrue(update.isLive)
            XCTAssertEqual(update[2], .unknown)
            let review = NativePlanReview.evaluate(original, day: day, feed: update)
            XCTAssertNil(review.choice?.proposedRoute)
            let built = try XCTUnwrap(update.build(favorites: [2], day: day, start: now, end: minutes(180)))
            XCTAssertTrue(built.stops.isEmpty)
            XCTAssertEqual(built.unavailableRideIDs, [2])
        }
    }

    func testLaterClosureDoesNotTouchEarlierRideOrUseAnUnselectedWalkOn() throws {
        let selected = [1, 2, 3].map { ride($0, location: location) }
        let day = NativeDayState(start: "ride:1")
        let original = try order(selected, day)
        let next = feed([ride(77, wait: 0, location: location), selected[0], closed(selected[1]), selected[2]])
        let choice = try XCTUnwrap(NativePlanReview.evaluate(original, day: day, feed: next).choice)
        XCTAssertEqual(choice.keep.id, 2)
        XCTAssertEqual(choice.position, 2)
        XCTAssertEqual(choice.swap?.id, 3)
        XCTAssertEqual(choice.proposedRoute?.stops.map(\.id), [1, 3])
        XCTAssertEqual(original.route.stops.map(\.id), [1, 2, 3])
    }

    func testValidTradeoffCanHaveAShorterWaitAndALongerWalk() throws {
        let far = AttractionLocation(latitude: 28.430, longitude: -81.581)
        let a = ride(1, wait: 5, location: location)
        let b = ride(2, wait: 0, location: far)
        let day = NativeDayState(start: "ride:1", mustDoIDs: [1])
        let plan = try order([a, b], day)
        let updated = feed([ride(1, wait: 20, location: location), b])
        let choice = try XCTUnwrap(NativePlanReview.evaluate(plan, day: day, feed: updated).choice)
        XCTAssertTrue(choice.isMustDo)
        XCTAssertEqual(choice.keep.wait, .posted(20))
        XCTAssertEqual(choice.swap?.wait, .posted(0))
        XCTAssertEqual(choice.swap?.walkMinutes, 27, "A walk longer than 24 minutes must never be capped")
        XCTAssertEqual(choice.proposedRoute?.stops.map(\.id), [2, 1])
        XCTAssertEqual(choice.fixedName, "Departure")
        XCTAssertEqual(choice.swap?.margin, 90)
        XCTAssertEqual(DayPlanner.walkingLeg(from: far, to: nil).minutes, 15)
    }

    func testShowBufferIsDistinctFromArrivingAfterTheActualStart() throws {
        let a = ride(1, location: location)
        let b = ride(2, wait: 20, location: location)
        let day = NativeDayState(start: "ride:1", commitments: [fixed("Matinee", 35, 60, buffer: 10, place: location)])
        let original = try order([a, b], day)
        let noBuffer = try XCTUnwrap(NativePlanReview.evaluate(original, day: day, feed: feed([closed(a), b])).choice)
        XCTAssertNil(noBuffer.swap)
        XCTAssertTrue(noBuffer.reason?.contains("5 min short of its 10 min arrival buffer") == true)
        let tooLate = try XCTUnwrap(NativePlanReview.evaluate(original, day: day,
            feed: feed([closed(a), ride(2, wait: 30, location: location)])).choice)
        XCTAssertNil(tooLate.swap)
        XCTAssertTrue(tooLate.reason?.contains("5 min after its") == true)
    }
}

extension NativeDayExperienceTests {
    func testNoAlternateExplainsMissingSelectionOrClosures() throws {
        let a = ride(1, location: location)
        let b = ride(2, location: location)
        let day = NativeDayState()
        let only = try order([a], day)
        let noOther = NativePlanReview.evaluate(only, day: day, feed: feed([closed(a), b]))
        XCTAssertNil(noOther.choice?.swap)
        XCTAssertTrue(noOther.choice?.reason?.contains("no other selected rides") == true)
        let both = try order([a, b], day)
        let allClosed = NativePlanReview.evaluate(both, day: day, feed: feed([closed(a), closed(b)]))
        XCTAssertNil(allClosed.choice?.swap)
        XCTAssertTrue(allClosed.choice?.reason?.contains("None of your other remaining rides are operating") == true)
    }

    func testMissingCompletedRideLocationDoesNotAssumeTheEntrance() throws {
        let a = ride(1, location: location)
        let b = ride(2, location: location)
        let day = NativeDayState(progress: [3: .done], lastCompletedID: 3)
        let original = try order([a, b, ride(3, location: location)], day)
        XCTAssertEqual(original.route.stops.first?.walkMinutes, 1)
        let review = NativePlanReview.evaluate(original, day: day, feed: feed([closed(a), b]))
        XCTAssertEqual(review.choice?.keep.walkMinutes, 15)
        XCTAssertEqual(review.choice?.swap?.walkMinutes, 15)
        XCTAssertEqual(review.choice?.proposedRoute?.stops.map(\.id), [2])
    }

    @MainActor
    func testUndoAfterAnAdditionalCompletionRestoresOnlyRemainingRides() throws {
        try withStore { store, _, _ in
            let rides = [1, 2, 3].map { ride($0, location: location) }
            for ride in rides { store.setFavorite(true, rideID: ride.id, park: park) }
            let day = NativeDayState()
            let original = try order(rides, day)
            try store.remember(original.route, day: day, favorites: original.favorites, park: park, now: now)
            let live = feed([closed(rides[0]), rides[1], rides[2]])
            let choice = try XCTUnwrap(NativePlanReview.evaluate(original, day: day, feed: live).choice)
            try store.accept(choice, in: original, feed: live)
            let swapped = try XCTUnwrap(store.plan(for: park, at: now))
            XCTAssertEqual(swapped.route.stops.map(\.id), [2, 3])
            try store.setProgress(.done, rideID: 2, park: park, now: minutes(1))
            try store.undoSwap(in: swapped, park: park, now: minutes(2))
            let newDay = store.state(for: park, at: minutes(2))
            let restored = try XCTUnwrap(store.plan(for: park, at: minutes(2)))
            let checked = NativePlanReview.evaluate(restored, day: newDay, feed: feed(rides, after: 2))
            XCTAssertEqual(checked.liveRoute?.stops.map(\.id), [1, 3])
            XCTAssertEqual(newDay.progress, [2: .done])
            XCTAssertEqual(newDay.lastCompletedID, 2)
            XCTAssertEqual(checked.liveRoute?.startLabel, "Ride 2")
            XCTAssertNil(restored.undoRoute)
        }
    }

    @MainActor
    func testFullStorageKeepsTheFirstOrderAndFailedChangesAreAtomic() throws {
        try withStore { store, directory, defaults in
            for id in [1, 2] { store.setFavorite(true, rideID: id, park: park) }
            let a = ride(1, location: location)
            let b = ride(2, location: location)
            let day = NativeDayState()
            let original = try order([a, b], day)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let other = directory.appendingPathComponent("pack-v1-5.json")
            try Data(repeating: 0, count: NativeDayExperienceStore.maximumTotalBytes).write(to: other)
            XCTAssertThrowsError(try store.remember(original.route, day: day, favorites: [1, 2], park: park, now: now))
            XCTAssertNotNil(store.storageMessage)
            XCTAssertEqual(store.plan(for: park, at: now), original)
            let update = feed([closed(a), b])
            let choice = try XCTUnwrap(NativePlanReview.evaluate(original, day: day, feed: update).choice)
            XCTAssertThrowsError(try store.accept(choice, in: original, feed: update))
            XCTAssertEqual(store.plan(for: park, at: now), original)
            try FileManager.default.removeItem(at: other)
            try store.accept(choice, in: original, feed: update)
            let accepted = try XCTUnwrap(store.plan(for: park, at: now))
            XCTAssertNotNil(accepted.undoRoute)
            try Data(repeating: 0, count: NativeDayExperienceStore.maximumTotalBytes).write(to: other)
            XCTAssertThrowsError(try store.undoSwap(in: accepted, park: park, now: now))
            XCTAssertEqual(store.plan(for: park, at: now), accepted)
            let reopened = NativeDayExperienceStore(directory: directory, defaults: defaults)
            XCTAssertEqual(reopened.plan(for: park, at: now), accepted)
        }
    }
}
