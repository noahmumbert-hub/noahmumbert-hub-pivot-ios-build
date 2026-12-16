import XCTest
import Combine
import UserNotifications
import SwiftUI
import UIKit
@testable import PIVOT

final class PIVOTTests: XCTestCase {
    func testRideDetailSeparatesRequirementsAndPreservesLongAndUnfamiliarValues() {
        let ids = ["minimumHeight", "height", "drop", "speed", "duration", "inversions", "length",
                   "track", "ages", "driveAlone", "companionHeight", "companion", "maximumHeight", "weightLimit", "infants", "singleSwing"]
        let facts = ids.map { id in
            RideDetailFact(id: id, label: id, value: id == "length" ? "Alpha 3,196 ft · Omega 3,186 ft" : "0", sourceId: "fixture")
        }
        let groups = RideFactGroups(facts)
        XCTAssertEqual(groups.metrics.map(\.id), ["height", "drop", "speed", "duration", "inversions"])
        XCTAssertEqual(groups.specifications.map(\.id), ["length", "track"])
        XCTAssertEqual(groups.requirements.map(\.id), ["minimumHeight", "ages", "driveAlone",
            "companionHeight", "companion", "maximumHeight", "weightLimit", "infants", "singleSwing"])
        for symbol in RideFactGroups.symbols.values {
            XCTAssertNotNil(UIImage(systemName: symbol), symbol)
        }
        XCTAssertEqual(groups.metrics.count + groups.specifications.count + groups.requirements.count, ids.count)
    }

    func testParkGalleryHasEveryParkOnceWithItsOwnLocalCoverAndCredits() throws {
        let ids = Set(FloridaPark.allCases.map(\.id))
        XCTAssertEqual(Set(ParkBrowser.parks.map(\.id)), ids)
        XCTAssertEqual(ParkBrowser.parks.count, ids.count)
        XCTAssertEqual(ParkArtworkCatalog.destinations.count, ids.count)
        for park in ParkBrowser.parks {
            let destination = try XCTUnwrap(ParkArtworkCatalog.destination(park))
            XCTAssertFalse(destination.city.isEmpty)
            XCTAssertNotNil(UIImage(named: destination.assetName))
            if let source = destination.sourceURL {
                XCTAssertEqual(source.scheme, "https")
                XCTAssertFalse(try XCTUnwrap(destination.credit).isEmpty)
                XCTAssertFalse(try XCTUnwrap(destination.license).isEmpty)
            } else if park == .legolandFlorida || park == .peppaPigFlorida {
                XCTAssertEqual(destination.assetName, "Twilight")
            } else {
                XCTAssertTrue([.hurricaneHarborNewJersey, .hurricaneHarborPhoenix, .blizzardBeach, .typhoonLagoon].contains(park))
                XCTAssertEqual(destination.assetName, "WaterPark")
            }
        }
        XCTAssertNotNil(UIImage(named: "Twilight"))
        XCTAssertNotNil(UIImage(named: "PivotMark"))
    }

    func testParkSearchFindsCityOperatorAndNamesWithPunctuation() {
        XCTAssertTrue(ParkBrowser.matches(.knottsBerryFarm, query: "  knott's   BERRY  "))
        XCTAssertTrue(ParkBrowser.matches(.cedarPoint, query: "sandusky OH"))
        XCTAssertTrue(ParkBrowser.matches(.magicKingdom, query: "Orlando Disney"))
        XCTAssertFalse(ParkBrowser.matches(.epcot, query: "Universal"))
        XCTAssertFalse(ParkBrowser.matches(.magicKingdom, query: "sandusky"))
    }

    func testWaitRowsDistinguishDowntimeFromScheduledClosuresAndMissingData() {
        func label(_ status: RideStatus, wait: Int? = nil, failed: Bool = false,
                   active: Bool = true, age: TimeInterval = 0) -> String? {
            var ride = makeRide(status: status)
            ride.waitTime = wait // Even a leftover wait must not override a non-operating status.
            let value = RideWaitPresentation.resolve(rideID: ride.id, parkID: 6,
                snapshot: makeSnapshot(sourceOffset: 0, parkActive: active, ride: ride),
                refreshFailed: failed, at: start.addingTimeInterval(age))
            return value.rowStatus(for: status, parkActive: active)
        }
        XCTAssertEqual(label(.down), "Down")
        XCTAssertEqual(label(.down, wait: 45), "Down")
        XCTAssertEqual(label(.down, active: false), "Closed")
        XCTAssertEqual(label(.scheduled, wait: 45), "Closed")
        XCTAssertEqual(label(.parkInactive, wait: 45), "Closed")
        for status in [RideStatus.down, .scheduled, .parkInactive] {
            XCTAssertEqual(label(status, wait: 45, failed: true), "Data unavailable")
            XCTAssertEqual(label(status, age: 300), "Data unavailable")
        }
        for status in [RideStatus.open, .stale, .unknown("No status")] {
            XCTAssertEqual(label(status), "Data unavailable")
        }
        XCTAssertEqual(label(.open, wait: -1), "Data unavailable")
        XCTAssertNil(label(.open, wait: 0))
        XCTAssertNil(label(.open, wait: 105))
    }

    func testNormalizedDowntimeAcrossWaitsMapAndPlanIsIndependentOfRawProviderWording() throws {
        let point = ParkMapPoint(id: "space", name: "Space Mountain", category: .ride,
                                 latitude: 28.4, longitude: -81.5, rideId: 138)
        for providerStatus in ["DOWN", "CLOSED"] {
            let provider = ThemeParksWikiRideStatus(entityId: point.id, entityName: point.name,
                status: providerStatus, sourceUpdatedAt: start, matchedBy: "ENTITY_ID", sourceAgeSeconds: 3100)
            let now = start.addingTimeInterval(3100)
            var ride = makeRide(id: 138, status: .down, downSince: start, themeParksWikiStatus: provider)
            ride.providerEntityId = point.id
            let poll = makeSnapshot(sourceOffset: 3100, themeParksWiki: makeThemeParksWikiSummary(fetchedAt: now), ride: ride)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let snapshot = try PivotAPIClient.makeDecoder().decode(LiveParkSnapshot.self, from: encoder.encode(poll))
            let row = try XCTUnwrap(snapshot.rides.first)
            XCTAssertTrue(row.isRadarDown)
            let wait = RideWaitPresentation.resolve(rideID: row.id, parkID: 6, snapshot: snapshot, refreshFailed: false, at: now)
            XCTAssertEqual(wait.rowStatus(for: row.status, parkActive: snapshot.parkActive), "Down")
            XCTAssertEqual(wait.title, "Down")
            XCTAssertNil(wait.waitMinutes)
            let map = ParkMapRidePresentation.resolve(point: point, parkID: 6, snapshot: snapshot, refreshFailed: false, at: now)
            XCTAssertEqual(map.title, "Down")
            XCTAssertNil(map.waitMinutes)
            XCTAssertFalse(map.detail.localizedCaseInsensitiveContains("closed"))
            XCTAssertEqual(NativePlanFeed(park: .magicKingdom, snapshot: snapshot, sourceIsLive: true, now: now)[row.id].label, "Down")
            XCTAssertTrue(RadarObservation.lastVerified(row, in: snapshot, at: now, timeZone: FloridaPark.magicKingdom.timeZone)
                .hasPrefix("Last verified · Down ·"))
        }
    }

    func testRideSearchWaitsFollowLatestSnapshotAndOperatingStates() {
        func present(_ ride: LiveRide) -> RideWaitPresentation {
            RideWaitPresentation.resolve(rideID: ride.id, parkID: 6,
                snapshot: makeSnapshot(sourceOffset: 0, ride: ride), refreshFailed: false, at: start)
        }
        XCTAssertEqual(present(makeRide(status: .open, waitTime: 45)).waitMinutes, 45)
        XCTAssertEqual(present(makeRide(status: .open, waitTime: 5)).waitMinutes, 5)
        XCTAssertEqual(present(makeRide(status: .open, waitTime: 0)).title, "0 min wait · walk-on")
        XCTAssertEqual(present(makeRide(status: .open, waitTime: nil)).title, "Open · wait not posted")
        XCTAssertNil(present(makeRide(status: .open, waitTime: -1)).waitMinutes)
        for (state, title) in [(RideStatus.down, "Down"), (.scheduled, "Not operating now"),
                               (.parkInactive, "Park not active"), (.stale, "Wait stale"), (.unknown("UNREPORTED"), "Wait unavailable")] {
            let value = present(makeRide(status: state))
            XCTAssertEqual(value.title, title)
            XCTAssertNil(value.waitMinutes)
        }
    }

    func testRideSearchWithholdsStaleFailedMissingAndWrongParkWaits() {
        let ride = makeRide(status: .open, waitTime: 45)
        let fresh = makeSnapshot(sourceOffset: 0, ride: ride)
        func resolve(_ snapshot: LiveParkSnapshot?, id: Int = 126, park: Int? = 6,
                     failed: Bool = false, now: Date? = nil) -> RideWaitPresentation {
            RideWaitPresentation.resolve(rideID: id, parkID: park, snapshot: snapshot,
                refreshFailed: failed, at: now ?? start)
        }
        for value in [resolve(nil), resolve(fresh, id: -1), resolve(fresh, park: 5), resolve(fresh, park: nil),
                      resolve(fresh, failed: true),
                      resolve(fresh, now: start.addingTimeInterval(-121)),
                      resolve(makeSnapshot(sourceOffset: 0, feedHealthy: false, ride: ride))] {
            XCTAssertNil(value.waitMinutes)
            XCTAssertFalse(value.isCurrent)
            XCTAssertEqual(value.title, "Wait unavailable")
        }
        for value in [resolve(fresh, now: start.addingTimeInterval(900)),
                      resolve(makeSnapshot(sourceOffset: 901, ride: ride), now: start.addingTimeInterval(901))] {
            XCTAssertNil(value.waitMinutes)
            XCTAssertFalse(value.isCurrent)
            XCTAssertEqual(value.title, "Wait stale")
        }
        let closure = resolve(makeSnapshot(sourceOffset: 901, ride: makeRide(status: .down)),
            now: start.addingTimeInterval(901))
        XCTAssertEqual(closure.title, "Down", "A fresh snapshot can confirm downtime even when the ride last changed earlier")
        XCTAssertTrue(closure.isCurrent)
    }

    func testRideSearchRejectsContradictoryProviderStatusAndInvalidWaits() {
        for providerState in ["DOWN", "CLOSED", "REFURBISHMENT", "UNKNOWN"] {
            let ride = makeRide(status: .open, waitTime: 45,
                themeParksWikiStatus: ThemeParksWikiRideStatus(entityId: "test", entityName: "Space Mountain",
                    status: providerState, sourceUpdatedAt: start, matchedBy: "EXACT", sourceAgeSeconds: 0))
            let value = RideWaitPresentation.resolve(rideID: ride.id, parkID: 6,
                snapshot: makeSnapshot(sourceOffset: 0, ride: ride), refreshFailed: false, at: start)
            XCTAssertEqual(value.title, "Wait unavailable")
            XCTAssertNil(value.waitMinutes)
            XCTAssertFalse(value.isCurrent)
        }
        let invalid = makeRide(status: .open, waitTime: -1)
        let value = RideWaitPresentation.resolve(rideID: invalid.id, parkID: 6,
            snapshot: makeSnapshot(sourceOffset: 0, ride: invalid), refreshFailed: false, at: start)
        XCTAssertEqual(value.title, "Wait unavailable")
        XCTAssertNil(value.waitMinutes)
    }

    func testRideSearchUsesFreshProviderSnapshotForUnchangedPostedWait() {
        let now = start.addingTimeInterval(3601)
        let waits: [Int?] = [45, 0, nil]
        for wait in waits {
            let provider = ThemeParksWikiRideStatus(entityId: "exact-ride", entityName: "Space Mountain",
                status: "OPERATING", sourceUpdatedAt: start, matchedBy: "ID", sourceAgeSeconds: 3601)
            let snapshot = makeSnapshot(sourceOffset: 3601,
                themeParksWiki: makeThemeParksWikiSummary(fetchedAt: now),
                ride: makeRide(status: .open, waitTime: wait, themeParksWikiStatus: provider))
            XCTAssertTrue(DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot,
                isLoading: false, refreshFailed: false, at: now).isLive)
            let value = RideWaitPresentation.resolve(rideID: 126, parkID: 6, snapshot: snapshot,
                refreshFailed: false, at: now)
            XCTAssertTrue(value.isCurrent, "An unchanged provider value is current when its matched park response is fresh")
            XCTAssertEqual(value.waitMinutes, wait)
            XCTAssertEqual(value.title, wait == nil ? "Open · wait not posted" : wait == 0 ? "0 min wait · walk-on" : "45 min wait")
        }
    }

    func testRideSearchUnchangedProviderWaitPreservesAvailabilityAndFreshnessGuards() {
        let now = start.addingTimeInterval(3601)
        func ride(status: RideStatus = .open, wait: Int? = 45, providerStatus: String? = "OPERATING",
                  changedAt: Date? = nil) -> LiveRide {
            let provider = providerStatus.map { ThemeParksWikiRideStatus(entityId: "exact-ride", entityName: "Space Mountain",
                status: $0, sourceUpdatedAt: changedAt ?? start, matchedBy: "ID", sourceAgeSeconds: 3601) }
            return makeRide(status: status, waitTime: wait, themeParksWikiStatus: provider)
        }
        let summary = makeThemeParksWikiSummary(fetchedAt: now)
        func snapshot(_ ride: LiveRide, summary: ThemeParksWikiSummary? = nil,
                      offset: TimeInterval = 3601, healthy: Bool = true, active: Bool = true) -> LiveParkSnapshot {
            makeSnapshot(sourceOffset: offset, feedHealthy: healthy, parkActive: active,
                themeParksWiki: summary, ride: ride)
        }
        let fresh = snapshot(ride(), summary: summary)
        struct GuardCase {
            let name: String
            let snapshot: LiveParkSnapshot?
            var rideID = 126
            var parkID: Int? = 6
            var failed = false
            let title: String
            var current = false
        }
        let cases: [GuardCase] = [
            .init(name: "missing snapshot", snapshot: nil, title: "Wait unavailable"),
            .init(name: "wrong ride", snapshot: fresh, rideID: -1, title: "Wait unavailable"),
            .init(name: "wrong park", snapshot: fresh, parkID: 5, title: "Wait unavailable"),
            .init(name: "no park", snapshot: fresh, parkID: nil, title: "Wait unavailable"),
            .init(name: "refresh failed", snapshot: fresh, failed: true, title: "Wait unavailable"),
            .init(name: "unhealthy feed", snapshot: snapshot(ride(), summary: summary, healthy: false), title: "Wait unavailable"),
            .init(name: "park inactive", snapshot: snapshot(ride(), summary: summary, active: false), title: "Park not active", current: true),
            .init(name: "legacy unknown provider", snapshot: snapshot(ride(providerStatus: nil), summary: summary), title: "Wait stale"),
            .init(name: "missing summary", snapshot: snapshot(ride()), title: "Wait stale"),
            .init(name: "summary has no fetch", snapshot: snapshot(ride(), summary: makeThemeParksWikiSummary(fetchedAt: now, hasFetchedAt: false)), title: "Wait stale"),
            .init(name: "summary not used for waits", snapshot: snapshot(ride(), summary: makeThemeParksWikiSummary(fetchedAt: now, usedForWaitTimes: false)), title: "Wait stale"),
            .init(name: "provider unavailable", snapshot: snapshot(ride(), summary: makeThemeParksWikiSummary(available: false, fetchedAt: now)), title: "Wait unavailable"),
            .init(name: "provider cache stale", snapshot: snapshot(ride(), summary: makeThemeParksWikiSummary(cacheStale: true, fetchedAt: now)), title: "Wait stale"),
            .init(name: "provider fetch expired", snapshot: snapshot(ride(), summary: makeThemeParksWikiSummary(fetchedAt: now.addingTimeInterval(-901))), title: "Wait stale"),
            .init(name: "park fetch expired", snapshot: snapshot(ride(), summary: summary, offset: 2700), title: "Wait stale"),
            .init(name: "future provider fetch", snapshot: snapshot(ride(), summary: makeThemeParksWikiSummary(fetchedAt: now.addingTimeInterval(121))), title: "Wait stale"),
            .init(name: "future snapshot", snapshot: snapshot(ride(), summary: makeThemeParksWikiSummary(fetchedAt: now.addingTimeInterval(121)), offset: 3722), title: "Wait unavailable"),
            .init(name: "future ride change", snapshot: snapshot(ride(changedAt: now.addingTimeInterval(121)), summary: summary), title: "Wait unavailable"),
            .init(name: "nonfinite ride change", snapshot: snapshot(ride(changedAt: Date(timeIntervalSince1970: .infinity)), summary: summary), title: "Wait unavailable"),
            .init(name: "explicit stale status", snapshot: snapshot(ride(status: .stale), summary: summary), title: "Wait stale"),
            .init(name: "contradictory provider", snapshot: snapshot(ride(providerStatus: "CLOSED"), summary: summary), title: "Wait unavailable"),
            .init(name: "invalid numeric wait", snapshot: snapshot(ride(wait: -1), summary: summary), title: "Wait unavailable"),
        ]
        for item in cases {
            let value = RideWaitPresentation.resolve(rideID: item.rideID, parkID: item.parkID,
                snapshot: item.snapshot, refreshFailed: item.failed, at: now)
            XCTAssertNil(value.waitMinutes, item.name)
            XCTAssertEqual(value.title, item.title, item.name)
            XCTAssertEqual(value.isCurrent, item.current, item.name)
            let point = ParkMapPoint(id: "exact-ride", name: "Space Mountain", category: .ride,
                latitude: 28.4, longitude: -81.5, rideId: item.rideID)
            XCTAssertNil(ParkMapRidePresentation.resolve(point: point, parkID: item.parkID,
                snapshot: item.snapshot, refreshFailed: item.failed, at: now).waitMinutes, "Map: " + item.name)
        }
    }
    @MainActor
    func testRideSearchRetainsQueryAcrossLiveWaitUpdatesAndFailures() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ride-search-\(UUID())"))
        defaults.set(6, forKey: "pivot.selectedPark")
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [AuditURLProtocol.self]
        let client = PivotAPIClient(baseURL: URL(string: "https://audit.invalid")!, session: URLSession(configuration: config))
        let store = DashboardStore(apiClient: client, defaults: defaults)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let payload = try encoder.encode(makeSnapshot(sourceOffset: 0, ride: makeRide(status: .open, waitTime: 45)))
        AuditURLProtocol.response = { _ in payload }
        defer { AuditURLProtocol.response = nil }
        await store.refreshNow()
        XCTAssertEqual(store.visibleRides(query: "  space  ", filter: .all, sort: .shortest).first?.waitTime, 45)
        XCTAssertEqual(RideWaitPresentation.resolve(rideID: 126, parkID: 6, snapshot: store.snapshot,
            refreshFailed: store.errorMessage != nil, at: start).waitMinutes, 45)
        let updated = try encoder.encode(makeSnapshot(sourceOffset: 1, ride: makeRide(status: .open, waitTime: 5)))
        AuditURLProtocol.response = { _ in updated }
        await store.refreshNow()
        XCTAssertEqual(store.visibleRides(query: "SPACE", filter: .all, sort: .shortest).first?.waitTime, 5)
        XCTAssertEqual(RideWaitPresentation.resolve(rideID: 126, parkID: 6, snapshot: store.snapshot,
            refreshFailed: store.errorMessage != nil, at: start.addingTimeInterval(1)).waitMinutes, 5)
        XCTAssertEqual(store.visibleRides(query: "Tomorrowland", filter: .all, sort: .shortest).first?.id, 126)
        AuditURLProtocol.response = { _ in throw URLError(.notConnectedToInternet) }
        await store.refreshNow()
        XCTAssertNotNil(store.visibleRides(query: "Space", filter: .all, sort: .shortest).first)
        XCTAssertNil(RideWaitPresentation.resolve(rideID: 126, parkID: 6, snapshot: store.snapshot,
            refreshFailed: store.errorMessage != nil, at: start.addingTimeInterval(1)).waitMinutes)
    }

    func testGeneratedIllustrationsAreBundledBoundedAndAttributed() throws {
        let records = RideIllustrationCatalog.records
        XCTAssertGreaterThanOrEqual(records.count, 6)
        XCTAssertEqual(Set(records.map(\.id)).count, records.count)
        for record in records {
            XCTAssertNotNil(FloridaPark(rawValue: record.parkId))
            XCTAssertFalse(record.rideName.isEmpty)
            XCTAssertFalse(record.references.isEmpty)
            if let license = record.license {
                XCTAssertFalse(license.isEmpty)
                XCTAssertEqual(record.licenseURL?.scheme, "https")
            } else {
                XCTAssertNil(record.licenseURL)
            }
            for reference in record.references {
                XCTAssertFalse(reference.credit.isEmpty)
                XCTAssertFalse(reference.license.isEmpty)
                XCTAssertEqual(reference.sourceURL.scheme, "https")
                XCTAssertEqual(reference.licenseURL.scheme, "https")
            }
            for detail in [false, true] {
                // Force every delivered JPEG through the production display decode,
                // releasing each bitmap before continuing through the full catalog.
                try autoreleasepool {
                    XCTAssertNil(record.fileURL(detail: detail), "Release resources contain metadata rather than the replaced illustration bundle")
                    let url = try XCTUnwrap(Bundle.main.url(forResource: detail ? record.detailFile : record.thumbnailFile,
                        withExtension: nil, subdirectory: "PIVOTArtworkTestOriginals"), record.id)
                    let image = try XCTUnwrap(UIImage(contentsOfFile: url.path), record.id)
                    let displayed = try XCTUnwrap(image.preparingForDisplay(), record.id)
                    let pixels = try XCTUnwrap(displayed.cgImage)
                    XCTAssertLessThanOrEqual(pixels.width, detail ? 768 : 256)
                    XCTAssertLessThanOrEqual(pixels.height, detail ? 960 : 320)
                    XCTAssertGreaterThan(pixels.width, 0)
                    XCTAssertGreaterThan(pixels.height, 0)
                    XCTAssertEqual(Double(pixels.width) / Double(pixels.height), 0.8, accuracy: 0.01)
                }
            }
        }
    }

    func testGlobalArtworkDeliveryMatchesAcceptedIDsAndKeepsBlockedFallbacks() throws {
        let records = RideIllustrationCatalog.records
        XCTAssertEqual(records.count, 1082, "Every accepted identity is independently downloadable without an intermediate app version")
        XCTAssertEqual(Set(records.map(\.id)).count, 1082)
        // The original illustration pack stays scoped to its 32 parks. Later
        // additions must never inherit art from similarly named rides.
        let illustratedParks = Set(FloridaPark.allCases.map(\.id)).subtracting([16, 17, 66, 1101, 1102, 1103, 1104])
        XCTAssertEqual(Set(records.map(\.parkId)), illustratedParks)
        let catalog = try ParkMapCatalog.load()
        let liveOnly: Set<String> = ["58-51320538612942", "58-261088229033589"]
        var observedLiveOnly = Set<String>()
        for record in records {
            XCTAssertEqual(RideIllustrationCatalog.ride(parkID: record.parkId, rideID: record.rideId)?.id, record.id)
            let points = try XCTUnwrap(catalog.parks[String(record.parkId)]).points
            if let point = points.first(where: { $0.rideId == record.rideId }) {
                XCTAssertEqual(point.name, record.rideName, record.id)
            } else {
                observedLiveOnly.insert(record.id)
            }
        }
        XCTAssertEqual(observedLiveOnly, liveOnly, "These approved live-only identities must not invent Map points")
        let excluded: Set<String> = [
            "7-117",
            "5-2679",
            "5-10914",
            "7-5477",
            "7-6361",
            "32-60144663924757",
            "32-188464574626467",
            "34-38558287601197",
            "34-158568328952689",
            "37-1803018357908",
            "37-149751189256202",
            "39-130166750718998",
            "43-112161848152920",
            "43-153791471959902",
            "43-173711916451594",
            "43-201853394465730",
            "43-224520076735759",
            "339-218858496121200",
            "5-466",
            "6-127",
            "6-135",
            "6-136",
            "6-142",
            "8-14943",
            "64-5985",
            "65-5995",
            "65-5984",
            "65-6005",
            "334-14683",
            "334-14689",
            "21-261100879756425",
            "21-156184637344042",
            "21-185875270501956",
            "33-243330476059929",
            "34-154498066496363",
            "58-75810765704637",
            "44-38291664119772",
            "44-159313949777504",
            "44-246468629641661",
            "43-30709173790630",
            "43-232317719821764",
            "43-257901768120457"
        ]
        XCTAssertEqual(excluded.count, 42)
        for key in excluded {
            let parts = key.split(separator: "-").compactMap { Int($0) }
            XCTAssertEqual(parts.count, 2)
            XCTAssertNil(RideIllustrationCatalog.ride(parkID: parts[0], rideID: parts[1]), key)
        }
        XCTAssertNil(RideIllustrationCatalog.ride(parkID: 5, rideID: 2679), "The older Frozen draft is not this accepted-style selection")
        XCTAssertNotNil(ParkArtworkCatalog.ride(parkID: 5, rideID: 10914), "The public Remy photograph remains an independent truthful fallback")
    }

    func testGeneratedIllustrationsRequireAnExactParkAndRideMatch() throws {
        let record = try XCTUnwrap(RideIllustrationCatalog.ride(parkID: 5, rideID: 10916))
        XCTAssertEqual(record.rideName, "Guardians of the Galaxy: Cosmic Rewind")
        XCTAssertNil(RideIllustrationCatalog.ride(parkID: nil, rideID: 10916))
        XCTAssertNil(RideIllustrationCatalog.ride(parkID: 6, rideID: 10916))
        XCTAssertNil(RideIllustrationCatalog.ride(parkID: 5, rideID: -1))
        // A photo remains available independently of illustration coverage.
        XCTAssertNotNil(ParkArtworkCatalog.ride(parkID: 5, rideID: 10916))
    }

    func testIllustrationCacheLoadsPackagedFilesAndHandlesMissingFiles() async throws {
        let record = try XCTUnwrap(RideIllustrationCatalog.ride(parkID: 5, rideID: 10916))
        let url = try XCTUnwrap(Bundle.main.url(forResource: record.thumbnailFile, withExtension: nil,
            subdirectory: "PIVOTArtworkTestOriginals"))
        let cache = RideIllustrationImageCache()
        let first = await cache.image(at: url)
        let repeated = await cache.image(at: url)
        XCTAssertNotNil(first)
        XCTAssertTrue(first === repeated, "Repeated rows should reuse a decoded thumbnail")
        let missing = await cache.image(at: url.deletingLastPathComponent().appendingPathComponent("missing-illustration.jpg"))
        XCTAssertNil(missing)
    }

    func testReferenceArtworkIsBundledAttributedAndNeverCrossesParks() throws {
        XCTAssertEqual(ParkArtworkCatalog.records.count, 11)
        for record in ParkArtworkCatalog.records {
            XCTAssertNotNil(FloridaPark(rawValue: record.parkId))
            XCTAssertNotNil(UIImage(named: record.assetName), "Missing bundled image: \(record.assetName)")
            XCTAssertFalse(record.credit.isEmpty)
            XCTAssertFalse(record.license.isEmpty)
            XCTAssertEqual(record.sourceURL.scheme, "https")
            XCTAssertEqual(record.licenseURL.scheme, "https")
            XCTAssertNil(ParkArtworkCatalog.ride(parkID: -1, rideID: record.rideId))
        }
        let catalog = try ParkMapCatalog.load()
        for park in FloridaPark.allCases {
            XCTAssertNotNil(UIImage(systemName: ParkArtworkCatalog.symbol(for: park)))
            if let hero = ParkArtworkCatalog.hero(for: park) {
                XCTAssertEqual(hero.parkId, park.id)
                XCTAssertTrue(catalog.parks[String(park.id)]!.points.contains { $0.rideId == hero.rideId })
            }
            let fixture = ReferenceParkUITestFixture.snapshot(for: park)
            XCTAssertEqual(fixture.parkId, park.id)
            XCTAssertEqual(fixture.park.name, park.name)
            XCTAssertFalse(fixture.rides.isEmpty)
            XCTAssertTrue(fixture.rides.allSatisfy { ride in
                catalog.parks[String(park.id)]!.points.contains { $0.rideId == ride.id }
            })
        }
    }

    func testAdaptiveAccentTextMeetsContrastInBothSystemAppearances() {
        func luminance(_ color: UIColor, traits: UITraitCollection) -> Double {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            XCTAssertTrue(color.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha))
            func linear(_ value: CGFloat) -> Double {
                let x = Double(value)
                return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            for accent in PivotAccent.allCases {
                let foreground = luminance(UIColor(accent.color), traits: traits)
                let background = luminance(.secondarySystemGroupedBackground, traits: traits)
                let contrast = (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05)
                XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(accent.label) must remain readable as normal text in \(style)")
            }
        }
    }

    func testMapZoomCommandsPreserveCoalescedPressesAndResetAfterFit() {
        let fit = ParkMapCameraCommand(action: .fit)
        let once = fit.zoomed(by: 1)
        let twice = once.zoomed(by: 1)
        XCTAssertEqual(twice.zoomFactor(since: fit), 4, "Two presses before a SwiftUI update must both be applied")
        XCTAssertEqual(twice.zoomFactor(since: once), 2, "An already consumed press must not be repeated")
        let cancelled = once.zoomed(by: -1)
        XCTAssertEqual(cancelled.zoomFactor(since: fit), 1, "Opposite coalesced presses cancel")
        let refit = ParkMapCameraCommand(action: .fit)
        XCTAssertEqual(refit.zoomed(by: -1).zoomFactor(since: twice), 0.5, "A new fit starts a fresh command sequence")
    }

    func testBundledMapCatalogCoversEveryParkWithValidUniquePlaces() throws {
        let catalog = try ParkMapCatalog.load()
        XCTAssertEqual(Set(catalog.parks.keys), Set(FloridaPark.allCases.map { String($0.id) }))
        for park in catalog.parks.values {
            XCTAssertFalse(park.points.isEmpty)
            XCTAssertEqual(Set(park.points.map(\.id)).count, park.points.count)
            for point in park.points {
                XCTAssertNotNil(UUID(uuidString: point.id))
                XCTAssertTrue(point.latitude.isFinite && (-90...90).contains(point.latitude))
                XCTAssertTrue(point.longitude.isFinite && (-180...180).contains(point.longitude))
                if point.category == .ride { XCTAssertNotNil(point.rideId) }
            }
        }
    }


    func testMapRefreshKeepsUnchangedWaitFromCurrentProviderSnapshot() {
        let now = start.addingTimeInterval(3601)
        let point = ParkMapPoint(id: "exact-ride", name: "Space Mountain", category: .ride,
            latitude: 28.4, longitude: -81.5, rideId: 126)
        let provider = ThemeParksWikiRideStatus(entityId: point.id, entityName: point.name,
            status: "OPERATING", sourceUpdatedAt: start, matchedBy: "ID", sourceAgeSeconds: 3601)
        let snapshot = makeSnapshot(sourceOffset: 3601,
            themeParksWiki: makeThemeParksWikiSummary(fetchedAt: now),
            ride: makeRide(status: .open, waitTime: 45, themeParksWikiStatus: provider))
        let value = ParkMapRidePresentation.resolve(point: point, parkID: 6,
            snapshot: snapshot, refreshFailed: false, at: now)
        XCTAssertEqual(value.waitMinutes, 45,
            "A fresh matched provider snapshot confirms the unchanged posted wait on Map too")
    }

    @MainActor
    func testMapSyntheticTransportUsesProductionDateContract() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MapRefreshTestURLProtocol.self]
        let client = PivotAPIClient(baseURL: URL(string: "https://map-refresh-test.invalid")!,
            session: URLSession(configuration: config))
        let snapshot = try await client.snapshot(for: .magicKingdom)
        let point = ParkMapPoint(id: "b2260923-9315-40fd-9c6b-44dd811dbe64", name: "Space Mountain", category: .ride,
            latitude: 28.4, longitude: -81.5, rideId: 138)
        XCTAssertNotNil(ParkMapRidePresentation.resolve(point: point, parkID: 6,
            snapshot: snapshot, refreshFailed: false, at: Date()).waitMinutes,
            "The synthetic HTTP transport must use the real ISO-8601 decoding contract")
    }

    @MainActor
    func testMapRefreshRequestsDecodeUpdateFailAndRecoverWithoutInventingWaits() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "map-refresh-\(UUID())"))
        defaults.set(6, forKey: "pivot.selectedPark")
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [AuditURLProtocol.self]
        let client = PivotAPIClient(baseURL: URL(string: "https://audit.invalid")!, session: URLSession(configuration: config))
        let store = DashboardStore(apiClient: client, defaults: defaults)
        let point = ParkMapPoint(id: "exact-ride", name: "Space Mountain", category: .ride,
            latitude: 28.4, longitude: -81.5, rideId: 126)
        let provider = ThemeParksWikiRideStatus(entityId: point.id, entityName: point.name,
            status: "OPERATING", sourceUpdatedAt: start, matchedBy: "ID", sourceAgeSeconds: 3601)
        let now = start.addingTimeInterval(3601)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        func data(wait: Int, providerAt: Date? = nil) throws -> Data {
            try encoder.encode(makeSnapshot(sourceOffset: 3601,
                themeParksWiki: makeThemeParksWikiSummary(fetchedAt: providerAt ?? now),
                ride: makeRide(status: .open, waitTime: wait, themeParksWikiStatus: provider)))
        }
        func mapWait() -> Int? {
            ParkMapRidePresentation.resolve(point: point, parkID: store.selectedPark?.id,
                snapshot: store.snapshot, refreshFailed: store.errorMessage != nil, at: now).waitMinutes
        }
        defer { AuditURLProtocol.response = nil }
        for wait in [35, 5, 0] {
            let payload = try data(wait: wait)
            AuditURLProtocol.response = { request in
                XCTAssertEqual(request.url?.path, "/api/live")
                XCTAssertEqual(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "6")
                XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
                return payload
            }
            await store.refreshNow()
            XCTAssertNil(store.errorMessage)
            XCTAssertEqual(mapWait(), wait)
        }
        for malformed in [false, true] {
            AuditURLProtocol.response = { _ in
                if malformed { return Data("invalid JSON".utf8) }
                throw URLError(.notConnectedToInternet)
            }
            await store.refreshNow()
            XCTAssertNotNil(store.errorMessage)
            XCTAssertEqual(store.snapshot?.rides.first?.waitTime, malformed ? 15 : 0, "Keep the last observation for provenance")
            XCTAssertNil(mapWait(), "Retained data cannot masquerade as a current wait after a failure")
            let recovered = try data(wait: 15)
            AuditURLProtocol.response = { _ in recovered }
            await store.refreshNow()
            XCTAssertNil(store.errorMessage)
            XCTAssertEqual(mapWait(), 15)
        }
        let stale = try data(wait: 99, providerAt: now.addingTimeInterval(-901))
        AuditURLProtocol.response = { _ in stale }
        await store.refreshNow()
        XCTAssertNil(store.errorMessage, "HTTP and decode success does not establish provider freshness")
        XCTAssertNil(mapWait())
    }

    func testMapRideWaitStatesNeverInventAWait() {
        let point = ParkMapPoint(id: "map-1", name: "Map ride", category: .ride,
                                 latitude: 28.4, longitude: -81.5, rideId: 1)
        let cases: [(RideStatus, Int?, String, Int?)] = [
            (.open, 35, "35 min", 35), (.open, 0, "0 min · walk-on", 0),
            (.open, nil, "Open · wait not posted", nil), (.open, -1, "Open · wait unavailable", nil),
            (.down, 99, "Down", nil), (.scheduled, 99, "Not operating now", nil),
            (.parkInactive, 99, "Park inactive", nil), (.stale, 99, "Wait unavailable", nil),
            (.unknown("NEW_STATUS"), 99, "Wait unavailable", nil)
        ]
        for (status, wait, title, expected) in cases {
            var ride = makeRide(id: 1, status: status, waitTime: wait)
            ride.waitTime = wait // A bad provider value must not leak from a closed ride.
            let value = ParkMapRidePresentation.resolve(point: point, parkID: 6,
                snapshot: makeSnapshot(sourceOffset: 0, ride: ride), refreshFailed: false, at: start)
            XCTAssertEqual(value.title, title)
            XCTAssertEqual(value.waitMinutes, expected)
        }
    }

    func testMapRideWaitRequiresExactRideParkAndHealthyRecentFeed() {
        let point = ParkMapPoint(id: "map-1", name: "Same name", category: .ride,
                                 latitude: 28.4, longitude: -81.5, rideId: 1)
        let ride = makeRide(id: 1, name: "Same name", status: .open, waitTime: 35)
        func resolve(_ snapshot: LiveParkSnapshot?, parkID: Int = 6, failed: Bool = false, now: Date? = nil) -> ParkMapRidePresentation {
            ParkMapRidePresentation.resolve(point: point, parkID: parkID, snapshot: snapshot,
                refreshFailed: failed, at: now ?? start)
        }
        let good = makeSnapshot(sourceOffset: 0, ride: ride)
        XCTAssertEqual(resolve(good).waitMinutes, 35)
        XCTAssertNil(resolve(nil).waitMinutes)
        XCTAssertNil(resolve(good, parkID: 5).waitMinutes)
        XCTAssertNil(resolve(good, failed: true).waitMinutes)
        XCTAssertNil(resolve(makeSnapshot(sourceOffset: 0, ride: makeRide(id: 2, name: "Same name", status: .open))).waitMinutes)
        XCTAssertNil(resolve(makeSnapshot(sourceOffset: 0, feedHealthy: false, ride: ride)).waitMinutes)
        XCTAssertNil(resolve(makeSnapshot(sourceOffset: 0, themeParksWiki: makeThemeParksWikiSummary(cacheStale: true), ride: ride)).waitMinutes)
        XCTAssertNil(resolve(makeSnapshot(sourceOffset: 0, themeParksWiki: makeThemeParksWikiSummary(available: false), ride: ride)).waitMinutes)
        XCTAssertNil(resolve(makeSnapshot(sourceOffset: 0, themeParksWiki: makeThemeParksWikiSummary(fetchedAt: start.addingTimeInterval(-901)), ride: ride)).waitMinutes)
        XCTAssertNil(resolve(good, now: start.addingTimeInterval(901)).waitMinutes)
        XCTAssertNil(resolve(makeSnapshot(sourceOffset: 121, ride: ride)).waitMinutes)
    }

    func testMapWaitAgesWhileFreshDowntimeRemainsDown() {
        let point = ParkMapPoint(id: "map-1", name: "Ride", category: .ride,
                                 latitude: 28.4, longitude: -81.5, rideId: 1)
        let later = start.addingTimeInterval(901)
        for status in [RideStatus.open, .down] {
            let snapshot = makeSnapshot(sourceOffset: 901, ride: makeRide(id: 1, status: status))
            let value = ParkMapRidePresentation.resolve(point: point, parkID: 6,
                snapshot: snapshot, refreshFailed: false, at: later)
            XCTAssertNil(value.waitMinutes)
            XCTAssertEqual(value.title, status == .open ? "Open · wait unavailable" : "Down")
        }
        let future = ParkMapRidePresentation.resolve(point: point, parkID: 6,
            snapshot: makeSnapshot(sourceOffset: -121, ride: makeRide(id: 1, status: .open)),
            refreshFailed: false, at: start.addingTimeInterval(-121))
        XCTAssertNil(future.waitMinutes)
    }

    func testMapWaitUsesProviderTimestampBeforeFallbackAndRequiresATimestamp() throws {
        let point = ParkMapPoint(id: "map-1", name: "Ride", category: .ride,
                                 latitude: 28.4, longitude: -81.5, rideId: 1)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        let encoded = try encoder.encode(makeRide(id: 1, status: .open, waitTime: 35))
        var row = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        row["themeParksWikiStatus"] = ["entityId": "map-1", "entityName": "Ride", "status": "OPERATING",
            "sourceUpdatedAt": start.addingTimeInterval(-901).timeIntervalSince1970, "matchedBy": "ID"]
        var ride = try decoder.decode(LiveRide.self, from: JSONSerialization.data(withJSONObject: row))
        var result = ParkMapRidePresentation.resolve(point: point, parkID: 6,
            snapshot: makeSnapshot(sourceOffset: 0, ride: ride), refreshFailed: false, at: start)
        XCTAssertNil(result.waitMinutes, "A fresh row timestamp must not replace an old provider wait timestamp")
        row.removeValue(forKey: "themeParksWikiStatus"); row.removeValue(forKey: "lastUpdated")
        ride = try decoder.decode(LiveRide.self, from: JSONSerialization.data(withJSONObject: row))
        result = ParkMapRidePresentation.resolve(point: point, parkID: 6,
            snapshot: makeSnapshot(sourceOffset: 0, ride: ride), refreshFailed: false, at: start)
        XCTAssertNil(result.waitMinutes)
        XCTAssertEqual(result.detail, "Wait update time unavailable")
    }

    // Frozen 1.15.5 decoder for reproducible same-process comparisons.
    private func baselineDateDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer(); let value = try c.decode(String.self)
            let fractional = ISO8601DateFormatter(); fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: value) { return date }
            let standard = ISO8601DateFormatter(); standard.formatOptions = [.withInternetDateTime]
            if let date = standard.date(from: value) { return date }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported ISO-8601 date: \(value)")
        }
        return decoder
    }

    private func baselineTime(_ date: Date, zone: TimeZone, template: String = "shortTime") -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.timeZone = zone
        if template == "shortTime" { f.dateStyle = .none; f.timeStyle = .short }
        else { f.setLocalizedDateFormatFromTemplate(template) }
        return f.string(from: date)
    }

    private func performanceSamples(_ body: () throws -> Void) rethrows -> [Double] {
        try body() // Warm up both implementations before recording.
        return try (0..<7).map { _ in
            let started = ProcessInfo.processInfo.systemUptime
            try autoreleasepool { try body() }
            return (ProcessInfo.processInfo.systemUptime - started) * 1000
        }
    }

    func testPerformanceComparisonUsesIdenticalSnapshotAndLabelOutputs() throws {
        var raw = makeSnapshot(sourceOffset: 0, ride: makeRide(status: .down))
        raw.rides = (0..<60).map { makeRide(id: 1000 + $0, status: .down) }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(raw)
        let old = try baselineDateDecoder().decode(LiveParkSnapshot.self, from: data)
        let new = try PivotAPIClient.makeDecoder().decode(LiveParkSnapshot.self, from: data)
        XCTAssertEqual(try encoder.encode(old), try encoder.encode(new))
        let beforeDecode = try performanceSamples { _ = try baselineDateDecoder().decode(LiveParkSnapshot.self, from: data) }
        let afterDecode = try performanceSamples { _ = try PivotAPIClient.makeDecoder().decode(LiveParkSnapshot.self, from: data) }
        let zone = TimeZone(identifier: "America/New_York")!
        let dates = (0..<240).map { start.addingTimeInterval(Double($0 * 60)) }
        XCTAssertEqual(dates.map { baselineTime($0, zone: zone) }, dates.map { ParkTimeFormatter.time($0, timeZone: zone) })
        let beforeLabels = performanceSamples { _ = dates.map { baselineTime($0, zone: zone) } }
        let afterLabels = performanceSamples { _ = dates.map { ParkTimeFormatter.time($0, timeZone: zone) } }
        let report: [String: Any] = ["snapshotBytes": data.count, "rides": 60, "labels": 240, "samples": 7,
            "decodeBeforeMs": beforeDecode, "decodeAfterMs": afterDecode,
            "labelsBeforeMs": beforeLabels, "labelsAfterMs": afterLabels,
            "environment": "iOS simulator; Debug XCTest; fixed payload; no network; warm samples"]
        print("PIVOT_PERF " + String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
    }

    func testCachedDisplayFormatsRetainTimezoneDSTAndLocaleChangeBehavior() throws {
        let decoder = PivotAPIClient.makeDecoder()
        for zoneID in ["America/New_York", "America/Los_Angeles", "Europe/London", "Asia/Tokyo"] {
            let zone = try XCTUnwrap(TimeZone(identifier: zoneID))
            for iso in ["2026-11-01T05:30:00Z", "2026-11-01T06:30:00Z", "2026-03-08T07:00:00Z", "2027-01-01T00:30:00Z"] {
                let date = try decoder.decode(Date.self, from: JSONEncoder().encode(iso))
                XCTAssertEqual(ParkTimeFormatter.time(date, timeZone: zone), baselineTime(date, zone: zone))
                XCTAssertEqual(ParkTimeFormatter.dateTime(date, timeZone: zone), baselineTime(date, zone: zone, template: "MMM d h:mm a z"))
                XCTAssertEqual(ParkTimeFormatter.observationTime(date, timeZone: zone), baselineTime(date, zone: zone, template: "h:mm:ss a z"))
                XCTAssertEqual(ParkTimeFormatter.parkDate(date, timeZone: zone), baselineTime(date, zone: zone, template: "EEEE MMMM d").uppercased())
            }
        }
        NotificationCenter.default.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        XCTAssertEqual(ParkTimeFormatter.time(start, timeZone: .gmt), baselineTime(start, zone: .gmt))
        XCTAssertEqual(ParkTimeFormatter.dateTime(nil), "Not available")
        XCTAssertEqual(ParkTimeFormatter.observationTime(nil), "Not available")
        for invalid in ["not-a-date", "2026-10-18", ""] {
            XCTAssertThrowsError(try decoder.decode(Date.self, from: JSONEncoder().encode(invalid)))
        }
    }

    @MainActor
    func testSelectedCrowdAndManualRefreshDoNotDuplicateInflightLiveRequest() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "perf-dedup-\(UUID())")); defaults.set(6, forKey: "pivot.selectedPark")
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(makeSnapshot(sourceOffset: 0, ride: makeRide(status: .open)))
        let began = expectation(description: "First live request started")
        var loader: AuditURLProtocol?; var requests = 0
        AuditURLProtocol.intercept = { request in Task { @MainActor in
            requests += 1; loader = request; began.fulfill()
        } }
        defer { AuditURLProtocol.intercept = nil; AuditURLProtocol.response = nil }
        let store = DashboardStore(apiClient: hhnTestClient(), defaults: defaults)
        let first = Task { await store.refreshNow() }
        await fulfillment(of: [began], timeout: 3)
        await store.refreshCrowd(for: .magicKingdom)
        await store.refreshNow()
        XCTAssertEqual(requests, 1)
        XCTAssertTrue(store.isCrowdLoading(for: .magicKingdom), "Sharing a request must retain the loading indicator")
        try XCTUnwrap(loader).finish(with: data)
        await first.value
        XCTAssertEqual(store.crowdSnapshot(for: .magicKingdom)?.parkId, 6)
        XCTAssertFalse(store.isRefreshing)
        XCTAssertFalse(store.isCrowdLoading(for: .magicKingdom))
        AuditURLProtocol.intercept = nil
        var laterRequests = 0
        AuditURLProtocol.response = { _ in laterRequests += 1; return data }
        await store.refreshNow() // A later refresh remains a real request; no TTL added.
        XCTAssertEqual(laterRequests, 1)
        XCTAssertNotNil(store.snapshot)
        print("PIVOT_PERF selected-park overlapping dashboard/crowd/manual requests=1; freshness cadence unchanged")
    }

    @MainActor
    func testParkSwitchStartsImmediatelyDespiteOldRequestAndOldCleanupCannotClearLoading() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "perf-switch-\(UUID())")); defaults.set(6, forKey: "pivot.selectedPark")
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let oldData = try encoder.encode(makeSnapshot(sourceOffset: 0, ride: makeRide(status: .open)))
        let newData = try encoder.encode(openingFixture(id: 155, at: "2026-10-18T14:00:00Z", source: "2026-10-18T13:59:00Z", status: "OPEN"))
        let oldBegan = expectation(description: "Old park request started")
        let newBegan = expectation(description: "New park starts while old park is held")
        var pending: [Int: AuditURLProtocol] = [:]
        AuditURLProtocol.intercept = { request in Task { @MainActor in
            let id = Int(URLComponents(url: request.request.url!, resolvingAgainstBaseURL: false)!.queryItems!.first(where: { $0.name == "park" })!.value!)!
            pending[id] = request
            (id == 6 ? oldBegan : newBegan).fulfill()
        } }
        defer { AuditURLProtocol.intercept = nil }
        let store = DashboardStore(apiClient: hhnTestClient(), defaults: defaults)
        let oldTask = Task { await store.refreshNow() }
        await fulfillment(of: [oldBegan], timeout: 3)
        let switchAt = ProcessInfo.processInfo.systemUptime
        store.selectPark(.epcot)
        let newTask = Task { await store.refreshNow() }
        await fulfillment(of: [newBegan], timeout: 3)
        print("PIVOT_PERF park-switch request-start ms=\((ProcessInfo.processInfo.systemUptime - switchAt) * 1000); old request still held; simulated transport")
        try XCTUnwrap(pending[6]).finish(with: oldData)
        await oldTask.value
        XCTAssertTrue(store.isRefreshing); XCTAssertTrue(store.isLoading)
        XCTAssertNil(store.snapshot, "Late old-park data must not be published")
        try XCTUnwrap(pending[5]).finish(with: newData)
        await newTask.value
        XCTAssertEqual(store.snapshot?.parkId, 5)
        XCTAssertFalse(store.isRefreshing); XCTAssertFalse(store.isLoading)
    }

    private func retirementFixture(status: RideStatus, parkID: Int = 65, at: String = "2026-10-18T14:00:00Z") throws -> LiveParkSnapshot {
        var raw = makeSnapshot(sourceOffset: 0, ride: makeRide(id: 6038, name: "Fast & Furious - Supercharged™", status: status))
        raw.rides.append(makeRide(id: 6000, name: "Revenge of the Mummy", status: .open, waitTime: 20))
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(raw)) as? [String: Any])
        json["parkId"] = parkID; json["fetchedAt"] = at
        return try PivotAPIClient.makeDecoder().decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testRetirementOverridesEveryUpstreamStatusAndStaleSnapshotWithoutErasingHistory() throws {
        for status in [RideStatus.open, .down, .scheduled, .stale, .parkInactive, .unknown("CLOSED")] {
            let raw = try retirementFixture(status: status, at: "2026-08-01T14:00:00Z")
            let result = NativeRetiredAttractions.applying(to: raw)
            XCTAssertEqual(result.rides.map(\.id), [6000])
            XCTAssertEqual(result.metrics.openCount, 1); XCTAssertEqual(result.metrics.downCount, 0)
            XCTAssertEqual(result.metrics.reportingCount, 1); XCTAssertEqual(result.metrics.averageWait, 20)
            XCTAssertFalse(result.rides.contains { $0.isRadarDown })
            XCTAssertEqual(raw.rides.count, 2); XCTAssertEqual(raw.rides[0].status, status)
            XCTAssertEqual(result.fetchedAt, raw.fetchedAt)
            XCTAssertEqual(NativeAlertObservation(snapshot: result).rides.map(\.id), [6000])
        }
    }

    func testRetirementMatchesIdentityAliasesButNotOtherParksOrHollywoodDrift() throws {
        for name in ["Fast & Furious – Supercharged™", "Fast and Furious: Supercharged", "Fast &amp; Furious - Supercharged Single Rider"] {
            XCTAssertTrue(NativeRetiredAttractions.excludes(parkID: 65, rideID: 999, name: name))
        }
        XCTAssertTrue(NativeRetiredAttractions.excludes(parkID: 65, rideID: 999, name: "renamed", entityID: "6a3ffac7-bef4-4a22-8ba6-f2963aac7f70"))
        XCTAssertFalse(NativeRetiredAttractions.excludes(parkID: 65, rideID: 999, name: "Fast & Furious: Hollywood Drift"))
        XCTAssertEqual(NativeRetiredAttractions.applying(to: try retirementFixture(status: .down, parkID: 64)).rides.count, 2)
    }

    func testRetirementRunsAtAPIEntryAndCannotGenerateReopeningAlert() async throws {
        let raw = try retirementFixture(status: .open)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let payload = try encoder.encode(raw)
        AuditURLProtocol.response = { _ in payload }
        defer { AuditURLProtocol.response = nil }
        let result = try await hhnTestClient().snapshot(for: .universalStudiosFlorida)
        XCTAssertEqual(result.rides.map(\.id), [6000])
        let baseline = RideTransitionEngine.evaluate(selectedParkId: 65, previous: nil,
            current: try retirementFixture(status: .down, at: "2026-10-18T13:55:00Z")).nextBaseline
        let transition = RideTransitionEngine.evaluate(selectedParkId: 65, previous: baseline, current: result)
        XCTAssertTrue(transition.alerts.isEmpty)
        XCTAssertNil(transition.nextBaseline?.rides[6038])
    }

    private func openingFixture(id: Int, at: String, source: String = "2026-10-18T09:50:22Z", status: String = "DOWN",
                                hours: Bool = true, sessions: [[String: String]]? = nil, forecastAt: String? = nil) throws -> LiveParkSnapshot {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let raw = makeSnapshot(sourceOffset: 0, ride: makeRide(id: id, status: .down,
            downSince: Date(timeIntervalSince1970: 1792285211.7), elapsedDownMinutes: 695))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(raw)) as? [String: Any])
        json["parkId"] = 5; json["fetchedAt"] = at
        var rides = try XCTUnwrap(json["rides"] as? [[String: Any]])
        rides[0]["lastUpdated"] = source; rides[0]["status"] = status; rides[0]["isOpen"] = status == "OPEN"
        rides[0]["themeParksWikiStatus"] = ["entityId":"fixture", "entityName":"fixture", "status": status == "OPEN" ? "OPERATING" : "CLOSED", "sourceUpdatedAt":source, "matchedBy":"id"]
        if let sessions {
            var provider = try XCTUnwrap(rides[0]["themeParksWikiStatus"] as? [String: Any])
            provider["operatingHours"] = sessions
            provider["status"] = status
            rides[0]["themeParksWikiStatus"] = provider
        }
        if let forecastAt {
            var estimate = try XCTUnwrap(rides[0]["estimate"] as? [String: Any])
            estimate["episodeAnchorAt"] = forecastAt
            estimate["issuedAt"] = forecastAt
            rides[0]["estimate"] = estimate
            rides[0]["downSince"] = source
        }
        json["rides"] = rides
        if hours {
            let calendar = makeParkHours(park: .epcot, date: "2026-10-18")
            var encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(calendar)) as? [String: Any])
            encoded["regular"] = ["openingTime":"2026-10-18T13:00:00Z", "closingTime":"2026-10-19T01:00:00Z", "label":"Regular", "type":"OPERATING"]
            encoded["earlyEntry"] = ["openingTime":"2026-10-18T12:30:00Z", "closingTime":"2026-10-18T13:00:00Z", "label":"Early", "type":"EARLY_ENTRY"]
            json["parkHours"] = encoded
        }
        return try PivotAPIClient.makeDecoder().decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testOpeningEligibilityProtectsThreeScheduledRidesAndRetainsRawForecast() throws {
        for id in [155, 156, 466] {
            let raw = try openingFixture(id: id, at: "2026-10-18T12:35:00Z")
            let originalAnchor = raw.rides[0].estimate?.episodeAnchorAt
            let result = NativeOpeningEligibility.applying(to: raw)
            let ride = result.rides[0]
            XCTAssertEqual(ride.status, .scheduled); XCTAssertFalse(ride.isRadarDown)
            XCTAssertEqual(ride.operatingWindow?.label, "Opens at 9:00 AM")
            XCTAssertNil(ride.estimate); XCTAssertNil(ride.downSince); XCTAssertNil(ride.elapsedDownMinutes)
            XCTAssertEqual(raw.rides[0].elapsedDownMinutes, 695)
            XCTAssertEqual(raw.rides[0].estimate?.episodeAnchorAt, originalAnchor)
            XCTAssertEqual(result.fetchedAt, raw.fetchedAt)
        }
    }

    func testEPCOTAttractionEarlyEntryKeepsTheLiveForecastThroughRegularOpening() throws {
        let sessions = [
            ["type":"OPERATING", "startTime":"2026-12-16T14:00:00Z", "endTime":"2026-12-17T02:00:00Z"],
            ["type":"Early Entry", "startTime":"2026-12-16T13:30:00Z", "endTime":"2026-12-16T14:00:00Z"],
        ]
        for at in ["2026-12-16T13:35:37.458Z", "2026-12-16T14:00:00Z", "2026-12-16T14:06:00Z"] {
            let raw = try openingFixture(id: 160, at: at, source: "2026-12-16T13:33:16.645Z", hours: false,
                                         sessions: sessions, forecastAt: "2026-12-16T13:35:37.458Z")
            let ride = NativeOpeningEligibility.applying(to: raw).rides[0]
            XCTAssertEqual(ride.status, .down)
            XCTAssertNotNil(ride.estimate)
            XCTAssertEqual(ride.estimate?.issuedAt, raw.rides[0].estimate?.issuedAt)
            XCTAssertEqual(ride.downSince, raw.rides[0].downSince)
        }
        let before = try openingFixture(id: 160, at: "2026-12-16T13:35:37Z", source: "2026-12-16T13:29:00Z",
                                        hours: false, sessions: sessions, forecastAt: "2026-12-16T13:35:37Z")
        XCTAssertEqual(NativeOpeningEligibility.applying(to: before).rides[0].status, .stale)
        XCTAssertNil(NativeOpeningEligibility.applying(to: before).rides[0].estimate)
    }

    func testEPCOTRequiresSpecificHoursAndDoesNotJoinSessionsAcrossBreaks() throws {
        let at = "2026-12-16T13:35:00Z", source = "2026-12-16T13:31:00Z"
        let regular = ["type":"OPERATING", "startTime":"2026-12-16T14:00:00Z", "endTime":"2026-12-17T02:00:00Z"]
        for extra in [
            ["type":"Unknown", "startTime":"2026-12-16T13:30:00Z", "endTime":"2026-12-16T14:00:00Z"],
            ["type":"Early Entry", "startTime":"2026-12-16T13:30:00Z"],
            ["type":"Early Entry", "startTime":"2026-12-16T13:30:00Z", "endTime":"2026-12-16T13:20:00Z"]
        ] {
            let raw = try openingFixture(id: 160, at: at, source: source, hours: false,
                                         sessions: [regular,extra], forecastAt: at)
            XCTAssertEqual(NativeOpeningEligibility.applying(to: raw).rides[0].status, .scheduled)
            XCTAssertNil(NativeOpeningEligibility.applying(to: raw).rides[0].estimate)
        }
        let early = ["type":"Early Entry","startTime":"2026-12-16T13:30:00Z","endTime":"2026-12-16T13:50:00Z"]
        let next = try openingFixture(id: 160, at: "2026-12-16T14:03:00Z", source: "2026-12-16T14:01:00Z",
                                      hours: false, sessions: [early,regular], forecastAt: at)
        XCTAssertEqual(NativeOpeningEligibility.applying(to: next).rides[0].status, .down)
        XCTAssertNil(NativeOpeningEligibility.applying(to: next).rides[0].estimate)
    }

    func testOpeningBoundaryCannotFabricateOpenOrFreshDowntime() throws {
        let before = try openingFixture(id: 155, at: "2026-10-18T12:59:00Z")
        let boundary = try openingFixture(id: 155, at: "2026-10-18T13:00:00Z")
        let result = NativeOpeningEligibility.applying(to: boundary)
        XCTAssertEqual(result.rides[0].status, .stale); XCTAssertFalse(result.rides[0].isOpen)
        XCTAssertNil(result.rides[0].estimate)
        let transition = RideTransitionEngine.evaluate(selectedParkId: 5, previous: nil, current: NativeOpeningEligibility.applying(to: before))
        XCTAssertTrue(RideTransitionEngine.evaluate(selectedParkId: 5, previous: transition.nextBaseline, current: result).alerts.isEmpty)
        let freshDown = try openingFixture(id: 155, at: "2026-10-18T13:06:00Z", source: "2026-10-18T13:05:00Z")
        let fresh = NativeOpeningEligibility.applying(to: freshDown).rides[0]
        XCTAssertEqual(fresh.status, .down)
        XCTAssertNil(fresh.estimate, "A new source update cannot validate a forecast issued before this session")
        XCTAssertNil(fresh.downSince, "An overnight display clock is not a daytime breakdown clock")
    }

    func testGuardiansIsEligibleButOldSourceIsNotBreakdownEvidence() throws {
        let raw = try openingFixture(id: 10916, at: "2026-10-18T12:35:00Z")
        XCTAssertEqual(NativeOpeningEligibility.applying(to: raw).rides[0].status, .stale)
        let opened = try openingFixture(id: 10916, at: "2026-10-18T12:41:15Z", source: "2026-10-18T12:35:20Z", status: "OPEN")
        XCTAssertEqual(NativeOpeningEligibility.applying(to: opened).rides[0].status, .open)
        XCTAssertEqual(NativeOpeningEligibility.applying(to: opened).rides[0].lastUpdated, opened.rides[0].lastUpdated)
    }

    func testMissingOpeningEvidenceDoesNotGrantEarlyEntry() throws {
        for id in [10916, 999] {
            let missing = try openingFixture(id: id, at: "2026-10-18T12:35:00Z", source: "2026-10-18T12:34:00Z", hours: false)
            XCTAssertEqual(NativeOpeningEligibility.applying(to: missing).rides[0].status, .stale)
            XCTAssertNil(NativeOpeningEligibility.applying(to: missing).rides[0].estimate)
        }
        let unknown = try openingFixture(id: 999, at: "2026-10-18T12:35:00Z", source: "2026-10-18T12:34:00Z")
        XCTAssertEqual(NativeOpeningEligibility.applying(to: unknown).rides[0].status, .stale)
    }

    func testOpeningGuardRunsOnAPIResponseBeforeNativeConsumers() async throws {
        let raw = try openingFixture(id: 155, at: "2026-10-18T12:35:00Z")
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let payload = try encoder.encode(raw)
        AuditURLProtocol.response = { _ in payload }
        defer { AuditURLProtocol.response = nil }
        let result = try await hhnTestClient().snapshot(for: .epcot)
        XCTAssertEqual(result.rides[0].status, .scheduled)
        XCTAssertFalse(result.rides[0].isRadarDown)
    }

    func testHHNRefreshRestoresPostedWaitFromFreshProviderAndBoundsRequests() async throws {
        let now = Date()
        let sourceAt = now.addingTimeInterval(-7200)
        let payload = try hhnServerPayload(at: now, sourceAt: sourceAt)
        let provider = try JSONSerialization.data(withJSONObject: ["id": NativeHorrorHouseFeed.parkEntityID, "liveData": [
            ["id": "house", "name": "House", "entityType": "ATTRACTION", "parkId": NativeHorrorHouseFeed.parkEntityID,
             "externalId": "uor.usf.rides.hhn_haunted_house_test", "status": "OPERATING",
             "lastUpdated": ISO8601DateFormatter().string(from: sourceAt), "queue": ["STANDBY": ["waitTime": 10]]]
        ]])
        var requests = 0
        AuditURLProtocol.response = { request in
            if request.url?.path == "/houses" { requests += 1; return provider }
            return payload
        }
        defer { AuditURLProtocol.response = nil }
        let client = hhnTestClient()
        for _ in 0..<2 {
            let result = try await client.snapshot(for: .universalStudiosFlorida)
            XCTAssertFalse(result.feedHealthy, "Regular-ride feed health must remain independent of HHN house observations")
            let event = try XCTUnwrap(result.halloweenHorrorNights)
            XCTAssertEqual(event.houses.first?.waitTime, 10)
            XCTAssertEqual(HorrorNightPresentation.liveWait(for: event.houses[0], event: event, now: Date(), refreshFailed: false), 10)
            XCTAssertEqual(event.houses.first?.sourceUpdatedAt.timeIntervalSince1970 ?? 0, sourceAt.timeIntervalSince1970, accuracy: 1)
        }
        XCTAssertEqual(requests, 1, "Rapid polls reuse the original successful observation for at most one minute")
    }

    func testFailedHHNProviderRefreshPreservesOriginalUnknownAndDoesNotRenewAge() async throws {
        let now = Date()
        let payload = try hhnServerPayload(at: now, sourceAt: now.addingTimeInterval(-7200))
        var requests = 0
        AuditURLProtocol.response = { request in
            if request.url?.path == "/houses" { requests += 1; throw URLError(.notConnectedToInternet) }
            return payload
        }
        defer { AuditURLProtocol.response = nil }
        let client = hhnTestClient()
        for _ in 0..<2 {
            let result = try await client.snapshot(for: .universalStudiosFlorida)
            let event = try XCTUnwrap(result.halloweenHorrorNights)
            XCTAssertNil(event.houses.first?.waitTime)
            XCTAssertEqual(event.fetchedAt.timeIntervalSince1970, now.timeIntervalSince1970, accuracy: 1)
        }
        XCTAssertEqual(requests, 1, "Failed provider attempts have a retry backoff")
    }

    private func hhnTestClient() -> PivotAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AuditURLProtocol.self]
        return PivotAPIClient(baseURL: URL(string: "https://audit.invalid")!, session: URLSession(configuration: configuration),
                              horrorHouseURL: URL(string: "https://audit.invalid/houses")!)
    }

    private func hhnServerPayload(at now: Date, sourceAt: Date) throws -> Data {
        let formatter = ISO8601DateFormatter()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(makeSnapshot(sourceOffset: 0, feedHealthy: false, ride: makeRide(status: .open)))) as? [String: Any])
        json["parkId"] = 65
        json["halloweenHorrorNights"] = [
            "night": ["date": "2026-10-10", "modeStartsAt": formatter.string(from: now.addingTimeInterval(-7200)),
                      "openingTime": formatter.string(from: now.addingTimeInterval(-3600)), "closingTime": formatter.string(from: now.addingTimeInterval(3600))],
            "scheduleCheckedAt": formatter.string(from: now), "fetchedAt": formatter.string(from: now),
            "houses": [["id": "house", "name": "House", "status": "OPEN", "waitTime": NSNull(), "sourceUpdatedAt": formatter.string(from: sourceAt)]]
        ]
        return try JSONSerialization.data(withJSONObject: json)
    }

    func testLightningPanelExpiresChecksSourceAgeAndFailedRefresh() throws {
        let snapshot = makeSnapshot(sourceOffset: 0, ride: makeRide(status: .open))
        let live = DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot, isLoading: false, refreshFailed: false, at: start)
        var data = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot.weather.lightning)) as? [String: Any])
        data["clearanceState"] = "VERIFIED"
        data["completeFrames30Minutes"] = 3
        func lightning() throws -> LightningDetails {
            try JSONDecoder().decode(LightningDetails.self, from: JSONSerialization.data(withJSONObject: data))
        }
        XCTAssertTrue(DashboardLightningHealth.presentation(lightning: try lightning(), feedHealth: live, at: start).isCurrent)
        for age in [DashboardLightningHealth.maximumCheckAge, DashboardLightningHealth.maximumCheckAge + 1] {
            let result = DashboardLightningHealth.presentation(lightning: try lightning(), feedHealth: live, at: start.addingTimeInterval(age))
            XCTAssertFalse(result.isCurrent)
            XCTAssertTrue(result.title.contains("Saved"))
        }
        let failed = DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot, isLoading: false, refreshFailed: true, at: start)
        XCTAssertFalse(DashboardLightningHealth.presentation(lightning: try lightning(), feedHealth: failed, at: start).isCurrent)
        for offset in [-DashboardLightningHealth.maximumDensityAge, 121] {
            data["sourceUpdatedAt"] = start.addingTimeInterval(offset).timeIntervalSinceReferenceDate
            XCTAssertFalse(DashboardLightningHealth.presentation(lightning: try lightning(), feedHealth: live, at: start).isCurrent)
        }
        data.removeValue(forKey: "sourceUpdatedAt")
        XCTAssertTrue(DashboardLightningHealth.presentation(lightning: try lightning(), feedHealth: live, at: start).title.contains("unavailable"))
    }

    func testColdFailureEmptyAndUnknownRideDataCannotAssertNoClosures() throws {
        let liveSnapshot = makeSnapshot(sourceOffset: 0, ride: makeRide(status: .open))
        let live = DashboardFeedHealth.presentation(parkSelected: true, snapshot: liveSnapshot, isLoading: false, refreshFailed: false, at: start)
        XCTAssertTrue(DashboardClosureHealth.canAssertNoClosures(snapshot: liveSnapshot, feedHealth: live))
        XCTAssertFalse(DashboardClosureHealth.canAssertNoClosures(snapshot: nil, feedHealth: live))
        var data = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(liveSnapshot)) as? [String: Any])
        data["rides"] = []
        let empty = try JSONDecoder().decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: data))
        XCTAssertFalse(DashboardClosureHealth.canAssertNoClosures(snapshot: empty, feedHealth: live))
        for status: RideStatus in [.stale, .unknown("UNAVAILABLE"), .down] {
            XCTAssertFalse(DashboardClosureHealth.canAssertNoClosures(snapshot: makeSnapshot(sourceOffset: 0, ride: makeRide(status: status)), feedHealth: live))
        }
        let failed = DashboardFeedHealth.presentation(parkSelected: true, snapshot: liveSnapshot, isLoading: false, refreshFailed: true, at: start)
        XCTAssertFalse(DashboardClosureHealth.canAssertNoClosures(snapshot: liveSnapshot, feedHealth: failed))
    }

    @MainActor
    func testLateStartupAndExplicitGPSCannotOverrideManualParkOrNoPark() async throws {
        for automatic in [true, false] {
            for manual: FloridaPark? in [.magicKingdom, .epcot, nil] {
                let defaults = try XCTUnwrap(UserDefaults(suiteName: "gps-race-\(UUID())"))
                if !automatic { defaults.set(FloridaPark.magicKingdom.rawValue, forKey: "pivot.selectedPark") }
                var pending: CheckedContinuation<ParkLocationRequest, Never>?
                let store = DashboardStore(defaults: defaults, locationRequest: {
                    await withCheckedContinuation { pending = $0 }
                })
                if automatic { await store.bootstrap() } else { store.requestParkFromLocation() }
                for _ in 0..<50 where pending == nil { await Task.yield() }
                let callback = try XCTUnwrap(pending)
                store.selectPark(manual)
                callback.resume(returning: .location(latitude: 28.4177, longitude: -81.5812))
                for _ in 0..<20 { await Task.yield() }
                XCTAssertEqual(store.selectedPark, manual)
                XCTAssertEqual(store.locationStatus, .idle)
            }
        }
    }

    @MainActor
    func testFailedParkCacheStaysSavedAcrossRepeatedSwitchesUntilRevalidation() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "cache-switch-\(UUID())"))
        defaults.set(6, forKey: "pivot.selectedPark")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AuditURLProtocol.self]
        let client = PivotAPIClient(baseURL: URL(string: "https://audit.invalid")!, session: URLSession(configuration: config))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let payload = try encoder.encode(makeSnapshot(sourceOffset: 0, ride: makeRide(status: .open)))
        AuditURLProtocol.response = { _ in payload }
        defer { AuditURLProtocol.response = nil }
        let store = DashboardStore(apiClient: client, defaults: defaults)
        await store.refreshNow()
        XCTAssertTrue(store.feedHealth(at: start).isLive)
        AuditURLProtocol.response = { _ in throw URLError(.notConnectedToInternet) }
        await store.refreshNow()
        XCTAssertEqual(store.feedHealth(at: start).badgeLabel, "Saved")
        for _ in 0..<3 {
            store.selectPark(.epcot)
            XCTAssertTrue(store.crowdRefreshFailed(for: .magicKingdom), "Crowd browsing retains the failed park state while another park is selected")
            store.selectPark(.magicKingdom)
            XCTAssertEqual(store.feedHealth(at: start).badgeLabel, "Saved")
            XCTAssertNotNil(store.errorMessage)
            XCTAssertFalse(store.canAssertNoClosures(at: start))
        }
        AuditURLProtocol.response = { _ in payload }
        await store.refreshNow()
        XCTAssertTrue(store.feedHealth(at: start).isLive)
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.crowdRefreshFailed(for: .magicKingdom))
    }

    func testFeedHealthFailureOverridesHealthyRetainedSnapshotAndRecovers() throws {
        let snapshot = makeSnapshot(sourceOffset: 0, ride: makeRide(status: .down))
        let healthy = DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot, isLoading: false, refreshFailed: false, at: start)
        XCTAssertTrue(healthy.isLive)
        XCTAssertEqual(healthy.badgeLabel, "Live")
        XCTAssertNil(healthy.retainedGuidance)

        // A retry must not turn the saved response green while it is in flight.
        for loading in [false, true] {
            let failed = DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot, isLoading: loading, refreshFailed: true, at: start.addingTimeInterval(5))
            XCTAssertFalse(failed.isLive)
            XCTAssertEqual(failed.badgeLabel, "Saved")
            XCTAssertTrue(failed.status.contains("last update retained"))
            XCTAssertTrue(try XCTUnwrap(failed.retainedGuidance).contains("reopening guidance"))
            XCTAssertNotNil(snapshot.rides.first?.estimate, "Keep the saved forecast available with the warning")
        }

        let recovered = DashboardFeedHealth.presentation(parkSelected: true, snapshot: makeSnapshot(sourceOffset: 10, ride: makeRide(status: .down)), isLoading: false, refreshFailed: false, at: start.addingTimeInterval(10))
        XCTAssertTrue(recovered.isLive)
        XCTAssertNil(recovered.retainedGuidance)
    }

    func testFeedHealthExpiresAtFreshnessBoundaryWithoutAnotherResponse() {
        let snapshot = makeSnapshot(sourceOffset: 0, ride: makeRide(status: .open))
        for age in [DashboardFeedHealth.maximumAge - 1, DashboardFeedHealth.maximumAge, DashboardFeedHealth.maximumAge + 1] {
            let health = DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot, isLoading: false, refreshFailed: false, at: start.addingTimeInterval(age))
            XCTAssertEqual(health.isLive, age < DashboardFeedHealth.maximumAge)
            XCTAssertEqual(health.retainedGuidance == nil, health.isLive)
            if !health.isLive { XCTAssertEqual(health.badgeLabel, "Saved") }
        }
    }

    func testFeedHealthChecksProviderFetchAgeAndRetainedCacheFlag() {
        for provider in [
            makeThemeParksWikiSummary(available: false),
            makeThemeParksWikiSummary(cacheStale: true),
            makeThemeParksWikiSummary(fetchedAt: start.addingTimeInterval(-DashboardFeedHealth.maximumAge)),
        ] {
            let snapshot = makeSnapshot(sourceOffset: 0, themeParksWiki: provider, ride: makeRide(status: .down))
            let health = DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot, isLoading: false, refreshFailed: false, at: start)
            XCTAssertFalse(health.isLive)
            XCTAssertEqual(health.badgeLabel, "Saved")
            XCTAssertNotNil(health.retainedGuidance)
        }
    }

    func testFeedHealthDoesNotConfuseOldSourceVersionWithOldFetch() {
        let snapshot = makeSnapshot(sourceOffset: 0, waitStatusSourceOffset: -3600, themeParksWiki: makeThemeParksWikiSummary(), ride: makeRide(status: .down))
        let health = DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot, isLoading: false, refreshFailed: false, at: start)
        XCTAssertTrue(health.isLive, "An unchanged closure is allowed when the provider was freshly checked")
        XCTAssertNil(health.retainedGuidance)
    }

    func testFeedHealthRejectsUnhealthyAndFutureDatedSnapshots() {
        for snapshot in [
            makeSnapshot(sourceOffset: 0, feedHealthy: false, ride: makeRide(status: .open)),
            makeSnapshot(sourceOffset: 121, ride: makeRide(status: .open)),
        ] {
            let health = DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot, isLoading: false, refreshFailed: false, at: start)
            XCTAssertFalse(health.isLive)
            XCTAssertNotNil(health.retainedGuidance)
        }
    }

    func testFeedHealthHandlesPausedLoadingAndMissingSnapshotFailures() {
        let paused = DashboardFeedHealth.presentation(parkSelected: false, snapshot: makeSnapshot(sourceOffset: 0, ride: makeRide(status: .open)), isLoading: false, refreshFailed: true, at: start)
        XCTAssertFalse(paused.isLive)
        XCTAssertEqual(paused.status, "Paused · choose a park")
        XCTAssertNil(paused.retainedGuidance)
        let loading = DashboardFeedHealth.presentation(parkSelected: true, snapshot: nil, isLoading: true, refreshFailed: false, at: start)
        XCTAssertFalse(loading.isLive)
        XCTAssertEqual(loading.status, "Refreshing")
        XCTAssertNil(loading.retainedGuidance)
        let failed = DashboardFeedHealth.presentation(parkSelected: true, snapshot: nil, isLoading: false, refreshFailed: true, at: start)
        XCTAssertFalse(failed.isLive)
        XCTAssertEqual(failed.status, "Refresh failed")
        XCTAssertNil(failed.retainedGuidance)
    }

    func testParkHoursExpireAtParkLocalMidnightNotDeviceOrUTCMidnight() throws {
        let formatter = ISO8601DateFormatter()
        let beforeEasternMidnight = try XCTUnwrap(formatter.date(from: "2026-09-30T03:59:59Z"))
        let easternMidnight = beforeEasternMidnight.addingTimeInterval(1)
        let easternHours = makeParkHours(date: "2026-09-29")
        let pacificHours = makeParkHours(park: .sixFlagsMagicMountain, date: "2026-09-29")
        XCTAssertTrue(easternHours.isCurrent(for: .magicKingdom, at: beforeEasternMidnight))
        XCTAssertFalse(easternHours.isCurrent(for: .magicKingdom, at: easternMidnight))
        XCTAssertTrue(pacificHours.isCurrent(for: .sixFlagsMagicMountain, at: easternMidnight))
        XCTAssertFalse(pacificHours.isCurrent(for: .sixFlagsMagicMountain, at: easternMidnight.addingTimeInterval(3 * 3600)))
        XCTAssertEqual(ParkHoursSnapshot.localDate(for: .magicKingdom, at: easternMidnight), "2026-09-30")
        XCTAssertEqual(ParkHoursSnapshot.localDate(for: .sixFlagsMagicMountain, at: easternMidnight), "2026-09-29")
    }

    func testParkHoursUseDaylightSavingAndYearBoundaries() throws {
        let formatter = ISO8601DateFormatter()
        for timestamp in ["2026-03-09T04:00:00Z", "2026-11-02T05:00:00Z", "2027-01-01T05:00:00Z"] {
            let midnight = try XCTUnwrap(formatter.date(from: timestamp))
            let date = ParkHoursSnapshot.localDate(for: .magicKingdom, at: midnight.addingTimeInterval(-1))
            let hours = makeParkHours(date: date)
            XCTAssertTrue(hours.isCurrent(for: .magicKingdom, at: midnight.addingTimeInterval(-1)))
            XCTAssertFalse(hours.isCurrent(for: .magicKingdom, at: midnight))
        }
    }

    func testParkHoursRejectWrongParkYesterdayAndTomorrowAndFindCurrentCache() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-30T16:00:00Z"))
        let yesterday = makeParkHours(date: "2026-09-29")
        let tomorrow = makeParkHours(date: "2026-10-01")
        let wrongPark = makeParkHours(park: .epcot)
        let current = makeParkHours(fetchedAt: now)
        XCTAssertNil(ParkHoursSnapshot.current(for: .magicKingdom, candidates: [nil, yesterday, tomorrow, wrongPark], at: now))
        let selected = try XCTUnwrap(ParkHoursSnapshot.current(for: .magicKingdom, candidates: [yesterday, current, wrongPark], at: now))
        XCTAssertEqual(selected.date, "2026-09-30")
        XCTAssertEqual(selected.fetchedAt, now)
    }

    func testParkHoursPreferFreshThenNewestButRetainCurrentDayStaleFallback() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-30T16:00:00Z"))
        let old = makeParkHours(fetchedAt: now.addingTimeInterval(-120))
        let recent = makeParkHours(fetchedAt: now.addingTimeInterval(-60))
        let stale = makeParkHours(fetchedAt: now, stale: true)
        for candidates in [[old, stale, recent], [recent, old, stale]] {
            let selected = try XCTUnwrap(ParkHoursSnapshot.current(for: .magicKingdom, candidates: candidates.map { Optional($0) }, at: now))
            XCTAssertFalse(selected.stale)
            XCTAssertEqual(selected.fetchedAt, recent.fetchedAt)
        }
        XCTAssertTrue(try XCTUnwrap(ParkHoursSnapshot.current(for: .magicKingdom, candidates: [stale], at: now)).stale)
    }

    func testHorrorNightSwitchesAtSixAndRemainsActiveAfterMidnight() throws {
        let formatter = ISO8601DateFormatter()
        let night = HorrorNight(date: "2026-09-26", modeStartsAt: try XCTUnwrap(formatter.date(from: "2026-09-26T22:00:00Z")), openingTime: try XCTUnwrap(formatter.date(from: "2026-09-26T22:30:00Z")), closingTime: try XCTUnwrap(formatter.date(from: "2026-09-27T06:00:00Z")))
        XCTAssertFalse(night.isActive(at: night.modeStartsAt.addingTimeInterval(-1)))
        XCTAssertTrue(night.isActive(at: night.modeStartsAt))
        XCTAssertTrue(night.isActive(at: night.closingTime.addingTimeInterval(-1)))
        XCTAssertFalse(night.isActive(at: night.closingTime))
        let stale = HorrorNightSnapshot(night: night, scheduleCheckedAt: night.modeStartsAt.addingTimeInterval(-37 * 3600), fetchedAt: night.modeStartsAt, houses: [])
        XCTAssertFalse(stale.isActive(at: night.modeStartsAt))
    }

    func testRidePhotoDecodesWithAttributionAndOldRecordsRemainCompatible() throws {
        let payload = #"{"reviewedAt":"2026-09-06","photo":{"url":"https://upload.wikimedia.org/test.jpg","sourceURL":"https://commons.wikimedia.org/wiki/File:Test.jpg","credit":"Photographer","license":"CC BY 2.0","licenseURL":"https://creativecommons.org/licenses/by/2.0/","alt":"Ride train"},"facts":[],"sources":[],"unverified":[],"riderNote":"Check posted restrictions."}"#
        let details = try JSONDecoder().decode(RideDetails.self, from: Data(payload.utf8))
        XCTAssertEqual(details.photo?.credit, "Photographer")
        XCTAssertEqual(details.photo?.alt, "Ride train")
        XCTAssertEqual(details.photo?.licenseURL.host, "creativecommons.org")
    }

    func testExpandedParkRideInformationSupportsPartialFacts() throws {
        let payload = #"{"reviewedAt":"2026-09-06","facts":[],"sources":[{"id":"operator","label":"Official ride information","url":"https://www.sixflags.com/cedarpoint/attractions/sky-ride"}],"unverified":["Ride height","Top speed","Manufacturer"],"riderNote":"Check posted restrictions."}"#
        let details = try JSONDecoder().decode(RideDetails.self, from: Data(payload.utf8))
        XCTAssertTrue(details.facts.isEmpty)
        XCTAssertEqual(details.unverified.count, 3)
        XCTAssertEqual(details.sources.first?.url.host, "www.sixflags.com")
    }

    func testRideDetailsDecodeWithoutChangingLiveStatus() throws {
        var ride = makeRide(status: .down, weatherExposure: "OUTDOOR")
        ride.details = try JSONDecoder().decode(RideDetails.self, from: Data(#"{"reviewedAt":"2026-09-06","facts":[{"id":"height","label":"Ride height","value":"110 ft","sourceId":"specs"}],"sources":[{"id":"specs","label":"RCDB","url":"https://rcdb.com/557.htm"}],"unverified":[],"riderNote":"Check posted restrictions."}"#.utf8))
        let decoded = try JSONDecoder().decode(LiveRide.self, from: JSONEncoder().encode(ride))
        XCTAssertEqual(decoded.details?.facts.first?.value, "110 ft")
        XCTAssertEqual(decoded.details?.sources.first?.url.host, "rcdb.com")
        XCTAssertEqual(decoded.status, .down)
        XCTAssertEqual(decoded.estimate?.windowEnd, ride.estimate?.windowEnd)
    }

    func testOlderPayloadWithoutRideDetailsStillDecodes() throws {
        let ride = makeRide(status: .open)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ride)) as? [String: Any])
        json.removeValue(forKey: "details")
        let decoded = try JSONDecoder().decode(LiveRide.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.details)
        XCTAssertEqual(decoded.status, .open)
    }

    func testCurrentWeatherHoldIsIndependentOfOriginalBreakdownForecast() throws {
        for name in ["Astro Orbiter", "Big Thunder Mountain Railroad", "Jungle Cruise", "Dumbo the Flying Elephant"] {
            var ride = makeRide(name: name, status: .down, weatherExposure: "OUTDOOR")
            let originalEnd = ride.estimate?.windowEnd
            ride.weatherHoldActive = true
            let decoded = try JSONDecoder().decode(LiveRide.self, from: JSONEncoder().encode(ride))
            XCTAssertEqual(decoded.weatherHoldActive, true)
            XCTAssertTrue(decoded.hasWeatherHold)
            let wait = RideWaitPresentation.resolve(rideID: decoded.id, parkID: 6,
                snapshot: makeSnapshot(sourceOffset: 0, ride: decoded), refreshFailed: false, at: start)
            XCTAssertEqual(wait.rowStatus(for: decoded.status, parkActive: true), "Down")
            XCTAssertEqual(wait.title, "Down")
            XCTAssertNil(wait.waitMinutes)
            XCTAssertEqual(decoded.downStatusLabel, "Weather delay · lightning hold")
            XCTAssertNotNil(decoded.retainedOperationalWeatherNote)
            XCTAssertEqual(decoded.delayType, "RIDE")
            XCTAssertEqual(decoded.estimate?.estimateKind, "OPERATIONAL")
            XCTAssertEqual(decoded.estimate?.windowEnd, originalEnd)
            XCTAssertEqual(decoded.statusDescription, "Ride delay · lightning nearby")
        }
    }

    func testMissingOrClearedWeatherFlagIsBackwardCompatible() throws {
        let ride = makeRide(status: .down, weatherExposure: "OUTDOOR")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ride)) as? [String: Any])
        json.removeValue(forKey: "weatherHoldActive")
        let decoded = try JSONDecoder().decode(LiveRide.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.weatherHoldActive)
        XCTAssertFalse(decoded.hasWeatherHold)
        XCTAssertEqual(decoded.downStatusLabel, "Temporarily down")
        XCTAssertNil(decoded.retainedOperationalWeatherNote)
        XCTAssertTrue(makeRide(status: .down, delayType: "WEATHER").hasWeatherHold)
        XCTAssertTrue(makeRide(status: .down, estimateKind: "WEATHER").hasWeatherHold)
    }

    func testCurrentHoldDoesNotOverrideReportedOpenScheduledOrStaleStatus() {
        for status: RideStatus in [.open, .scheduled, .stale, .parkInactive] {
            var ride = makeRide(status: status, weatherExposure: "OUTDOOR")
            ride.weatherHoldActive = true
            XCTAssertFalse(ride.hasWeatherHold)
            XCTAssertEqual(ride.downStatusLabel, "")
            XCTAssertNil(ride.retainedOperationalWeatherNote)
            XCTAssertEqual(ride.status, status)
        }
    }

    func testSortChoicesPersistWithoutChangingOtherPreferences() {
        let suite = "PIVOT-sort-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("purple", forKey: PivotAccent.storageKey)
        defaults.set(6, forKey: "pivot.selectedPark")
        for sort in RideSort.allCases {
            defaults.set(sort.rawValue, forKey: RideSort.storageKey)
            let reloaded = UserDefaults(suiteName: suite)!
            XCTAssertEqual(RideSort(rawValue: reloaded.string(forKey: RideSort.storageKey)!), sort)
            XCTAssertEqual(reloaded.integer(forKey: "pivot.selectedPark"), 6)
            XCTAssertEqual(reloaded.string(forKey: PivotAccent.storageKey), "purple")
        }
    }

    func testAccentChoicesMatchWebsiteAndRejectUnknownPreferences() {
        XCTAssertEqual(PivotAccent.allCases.map(\.rawValue), ["mint", "blue", "purple", "pink", "orange", "gold"])
        XCTAssertEqual(PivotAccent.allCases.map(\.hex), [0x78e3bf, 0x87c7ff, 0xc1a5ff, 0xff9fce, 0xffb477, 0xf2d369])
        XCTAssertEqual(PivotAccent.resolve("unknown"), .mint)
        XCTAssertEqual(PivotAccent.resolve(""), .mint)
        for accent in PivotAccent.allCases { XCTAssertEqual(PivotAccent.resolve(accent.rawValue), accent) }
    }

    func testAccentPreferenceSurvivesReloadWithoutChangingPark() {
        let suite = "PIVOT-accent-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(6, forKey: "pivot.selectedPark")
        defaults.set("purple", forKey: PivotAccent.storageKey)
        let reloaded = UserDefaults(suiteName: suite)!
        XCTAssertEqual(PivotAccent.resolve(reloaded.string(forKey: PivotAccent.storageKey) ?? ""), .purple)
        XCTAssertEqual(reloaded.integer(forKey: "pivot.selectedPark"), 6)
    }

    func testRefreshCadenceAccountsForRequestTimeWithoutOverlappingRequests() {
        XCTAssertEqual(DashboardStore.foregroundRefreshDelay(elapsed: 0), 5)
        XCTAssertEqual(DashboardStore.foregroundRefreshDelay(elapsed: 2), 3)
        XCTAssertEqual(DashboardStore.foregroundRefreshDelay(elapsed: 10), 1)
        XCTAssertEqual(DashboardStore.foregroundRefreshDelay(elapsed: .nan), 5)
    }

    private let start = Date(timeIntervalSince1970: 1_775_320_800) // 2026-04-05 17:00 UTC
    private let best = Date(timeIntervalSince1970: 1_775_321_700)
    private let end = Date(timeIntervalSince1970: 1_775_322_600)

    func testNativeParkCatalogMatchesTheExpandedServerReleaseManifest() {
        XCTAssertEqual(FloridaPark.allCases.map(\.rawValue), [
            5, 6, 7, 8, 16, 17, 21, 24,
            32, 33, 34, 35, 37, 38, 39, 41, 43, 44,
            50, 57, 58, 59, 60, 61, 62, 64, 65, 66, 67, 69,
            281, 282, 295, 334, 339,
            1101, 1102, 1103, 1104,
        ])
        XCTAssertEqual(FloridaPark.allCases.count, 39)
        XCTAssertEqual(Set(FloridaPark.allCases.map(\.name)).count, 39)
        XCTAssertTrue(FloridaPark.allCases.allSatisfy { !$0.destination.isEmpty && !$0.portfolioName.isEmpty })
        XCTAssertTrue(FloridaPark.allCases.allSatisfy { TimeZone(identifier: $0.timeZoneIdentifier) != nil })
        XCTAssertEqual(ParkLocationDetector.coordinates.count, FloridaPark.allCases.count)
        for park in FloridaPark.allCases {
            let coordinate = try! XCTUnwrap(ParkLocationDetector.coordinates[park])
            XCTAssertEqual(
                ParkLocationDetector.nearestPark(latitude: coordinate.latitude, longitude: coordinate.longitude)?.park,
                park,
                "Location matching must include \(park.name)"
            )
        }
    }

    func testExpandedParkMetadataPreservesPortfolioAndLocalTimeZone() {
        XCTAssertEqual(FloridaPark.seaWorldOrlando.operatorName, "United Parks & Resorts")
        XCTAssertEqual(FloridaPark.buschGardensTampaBay.portfolioName, "United Parks")
        XCTAssertEqual(FloridaPark.cedarPoint.portfolioName, "Legacy Cedar Fair")
        XCTAssertEqual(FloridaPark.sixFlagsMagicMountain.portfolioName, "Legacy Six Flags")
        XCTAssertEqual(FloridaPark.sixFlagsMagicMountain.timeZoneIdentifier, "America/Los_Angeles")
        XCTAssertEqual(FloridaPark.sixFlagsOverTexas.timeZoneIdentifier, "America/Chicago")
        XCTAssertEqual(FloridaPark.canadasWonderland.country, "Canada")
    }

    func testActiveFloridaMapMatchesTheReopeningCatalog() throws {
        let catalog = try ParkMapCatalog.load()
        let expected = [5: 11, 6: 23, 7: 9, 8: 7, 21: 18, 24: 25, 64: 18, 65: 12,
                        67: 13, 334: 11, 1101: 27, 1102: 6, 1103: 9, 1104: 9]
        var count = 0
        for park in FloridaPark.allCases where park.region == "FL" {
            let map = try XCTUnwrap(catalog.parks[String(park.id)])
            let rides = map.activePoints(for: park).filter { $0.category == .ride }
            XCTAssertEqual(Set(rides.compactMap(\.rideId)).count, try XCTUnwrap(expected[park.id]), park.name)
            XCTAssertFalse(rides.contains { $0.name == "Kumba" })
            count += rides.count
        }
        XCTAssertEqual(count, 198)
    }

    func testEveryMappedFloridaRideCanDisplayItsFirstProfileEstimate() throws {
        let catalog = try ParkMapCatalog.load()
        let issued = "2026-10-13T18:00:00Z"
        var tested = 0
        for park in FloridaPark.allCases where park.region == "FL" {
            let map = try XCTUnwrap(catalog.parks[String(park.id)])
            for point in map.activePoints(for: park) where point.category == .ride {
                let id = try XCTUnwrap(point.rideId)
                let profile: [String: Any] = [
                    "parkId": park.id, "rideId": id, "group": "Water ride", "source": "PEERS",
                    "elapsedMinutes": 0, "lowerMinutes": 5, "estimateMinutes": 20, "upperMinutes": 40,
                    "completed": 0, "comparable": 0, "peerCount": 24, "peerRides": 3, "distinctDays": 0,
                    "trainedThrough": "2026-10-13T16:50:00Z"
                ]
                let decision: [String: Any] = ["status": "PROFILE", "showRange": true,
                    "showBestGuess": true, "reason": "Based on other rides"]
                let estimate: [String: Any] = [
                    "modelVersion": RideRecoveryProfile.model, "issuedAt": issued, "episodeAnchorAt": issued,
                    "sameRideSampleSize": 0, "sampleSize": 24, "closureSignal": "first-seen",
                    "startQuality": "unknown", "reliability": decision, "recoveryProfile": profile
                ]
                let provider: [String: Any] = ["entityId": point.id, "entityName": point.name,
                    "status": "DOWN", "sourceUpdatedAt": issued, "matchedBy": "ENTITY_ID", "sourceAgeSeconds": 0]
                let snapshot = try reopeningFixture(estimate: estimate,
                    ride: ["id": id, "name": point.name, "providerEntityId": point.id, "themeParksWikiStatus": provider,
                           "statusObservedAt": issued, "statusEpisodeAnchorAt": issued],
                    snapshot: ["parkId": park.id])
                let result = reopeningGuidance(snapshot)
                XCTAssertNotNil(result.range, point.name)
                XCTAssertNotNil(result.estimatedBestPrediction, point.name)
                XCTAssertTrue(result.isRoughEstimate, point.name)
                let entry = FloridaRideDirectory.Ride(id: id, name: point.name, confirmedReopenings: 0,
                    profile: nil, status: "DOWN", reported: true, checkedAt: snapshot.fetchedAt)
                let live = try XCTUnwrap(FloridaRideDirectory.current(park: park, ride: entry, snapshot: snapshot,
                                                                      at: snapshot.fetchedAt), point.name)
                XCTAssertEqual(live.headline, result.bestPredictionLabel, point.name)
                XCTAssertEqual(live.range, result.range, point.name)
                tested += 1
            }
        }
        XCTAssertEqual(tested, 198)
    }

    func testFloridaInterruptionListExpiresReportsAndRetiresReopenings() throws {
        var snapshot = try reopeningFixture(snapshot: ["parkId": 6])
        let check = snapshot.fetchedAt
        let id = snapshot.rides[0].id
        var entry = FloridaRideDirectory.Ride(id: id, name: "Space Mountain", confirmedReopenings: 0,
            profile: nil, status: "DOWN", reported: true, checkedAt: check)
        let directory = FloridaRideDirectory(checkedAt: check, parks: [.init(id: 6, rides: [entry])])
        let current = [6: snapshot]
        XCTAssertEqual(directory.parksToCheck(at: check), [.magicKingdom])
        XCTAssertTrue(directory.expiredParks(in: current, excluding: [], at: check.addingTimeInterval(299)).isEmpty)
        let stale = check.addingTimeInterval(300)
        XCTAssertEqual(directory.expiredParks(in: current, excluding: [], at: stale), [.magicKingdom])
        XCTAssertTrue(directory.expiredParks(in: current, excluding: [6], at: stale).isEmpty)
        XCTAssertTrue(directory.parksToCheck(at: check.addingTimeInterval(721)).isEmpty)
        XCTAssertTrue(directory.parksToCheck(at: check.addingTimeInterval(-61)).isEmpty)
        XCTAssertTrue(FloridaRideDirectory.interruptions(in: directory.matching("epcot", preferred: nil),
                                                        snapshots: current, at: check).isEmpty)
        func row(_ park: FloridaPark = .magicKingdom, at time: Date? = nil) -> FloridaRideDirectory.Current? {
            FloridaRideDirectory.current(park: park, ride: entry, snapshot: snapshot, at: time ?? check)
        }
        XCTAssertNil(row(.epcot)?.range)
        XCTAssertNil(row(at: stale)?.range)
        entry.checkedAt = check.addingTimeInterval(1)
        XCTAssertNil(row()?.range)
        entry.checkedAt = check
        entry.notice = .init(lastNoticeAt: check)
        XCTAssertNil(row())
        entry.notice = nil
        entry.confirmedAfterCheckAt = check
        XCTAssertNil(row())
        entry.confirmedAfterCheckAt = nil
        entry.reported = false
        XCTAssertNil(row())
        entry.reported = true
        snapshot.rides = [makeRide(id: id, status: .open, reopenPending: true)]
        XCTAssertEqual(row()?.headline, "Checking the return")
        XCTAssertNil(row()?.range)
        snapshot.rides = [makeRide(id: id, status: .open)]
        XCTAssertNil(row())
        snapshot.rides = [makeRide(id: id, status: .scheduled)]
        XCTAssertNil(row())
    }

    func testFloridaFeedAdditionsMatchTheRightParkAndRideAtBothGatesAndOnTheMap() throws {
        let catalog = try ParkMapCatalog.load()
        XCTAssertEqual(FloridaPark.allCases.filter { $0.region == "FL" }.count, 14)
        XCTAssertEqual(FloridaPark.allCases.filter { ParkBrowser.matches($0, query: "Winter Haven") },
                       [.legolandFlorida, .peppaPigFlorida])
        for (park, count, rideID, name) in [
            (FloridaPark.legolandFlorida, 27, 164280134837040, "Galacticoaster"),
            (FloridaPark.peppaPigFlorida, 6, 205969208469883, "Daddy Pig's Roller Coaster"),
            (FloridaPark.blizzardBeach, 9, 228404367803254, "Summit Plummet"),
            (FloridaPark.typhoonLagoon, 9, 151128482084150, "Miss Adventure Falls")
        ] {
            XCTAssertEqual(park.timeZoneIdentifier, "America/New_York")
            XCTAssertEqual(park.portfolioName, park.id < 1103 ? "Merlin" : "Disney")
            let gate = try XCTUnwrap(ParkEntranceLocations.coordinates[park])
            XCTAssertEqual(ParkLocationDetector.nearestPark(latitude: gate.latitude, longitude: gate.longitude)?.park, park)
            let map = try XCTUnwrap(catalog.parks[String(park.id)])
            XCTAssertEqual(map.name, park.name)
            let rides = map.activePoints(for: park).filter { $0.category == .ride }
            XCTAssertEqual(Set(rides.compactMap(\.rideId)).count, count)
            XCTAssertEqual(rides.first { $0.rideId == rideID }?.name, name)
            for point in rides {
                XCTAssertEqual(ParkLocationDetector.nearestPark(latitude: point.latitude, longitude: point.longitude)?.park,
                               park, point.name)
            }
        }
    }

    func testCaliforniaResortParksUseTheirPortfolioAndMatchAtTheGate() throws {
        for park in [FloridaPark.disneyland, .disneyCaliforniaAdventure, .universalStudiosHollywood] {
            let isDisney = park != .universalStudiosHollywood
            XCTAssertEqual(park.portfolioName, isDisney ? "Disney" : "Universal")
            XCTAssertEqual(park.monogram, isDisney ? "D" : "U")
            XCTAssertEqual(park.region, "CA")
            XCTAssertEqual(park.timeZoneIdentifier, "America/Los_Angeles")
            let gate = try XCTUnwrap(ParkEntranceLocations.coordinates[park])
            XCTAssertEqual(ParkLocationDetector.nearestPark(latitude: gate.latitude, longitude: gate.longitude)?.park, park)
        }
    }

    func testCaliforniaMapsContainTheReviewedQueuesAndParkFacilities() throws {
        let catalog = try ParkMapCatalog.load()
        for (park, count, rideID, entity) in [
            (FloridaPark.disneyland, 37, 284, "9167db1d-e5e7-46da-a07f-ae30a87bc4c4"),
            (FloridaPark.disneyCaliforniaAdventure, 19, 295, "c60c768b-3461-465c-8f4f-b44b087506fc"),
            (FloridaPark.universalStudiosHollywood, 12, 6051, "513ae5d3-477d-4d95-82a1-f4ac99678a8d")
        ] {
            let map = try XCTUnwrap(catalog.parks[String(park.id)])
            let points = map.activePoints(for: park)
            XCTAssertEqual(Set(points.compactMap(\.rideId)).count, count)
            XCTAssertEqual(points.first { $0.rideId == rideID }?.id, entity)
            XCTAssertTrue(points.contains { $0.category == .show })
            XCTAssertTrue(points.contains { $0.category == .restaurant })
            XCTAssertNil(RideIllustrationCatalog.ride(parkID: park.id, rideID: rideID))
        }
    }

    func testCaliforniaParkSearch() {
        XCTAssertEqual(FloridaPark.allCases.filter { ParkBrowser.matches($0, query: "Universal Hollywood") }, [.universalStudiosHollywood])
        XCTAssertEqual(FloridaPark.allCases.filter { ParkBrowser.matches($0, query: "Disney California") }, [.disneyland, .disneyCaliforniaAdventure])
        XCTAssertEqual(FloridaPark.allCases.filter { ParkBrowser.matches($0, query: "Anaheim") }, [.disneyland, .disneyCaliforniaAdventure])
        XCTAssertTrue(ParkBrowser.matches(.disneyland, query: "Disneyland Park"))
        XCTAssertTrue(ParkBrowser.matches(.disneyCaliforniaAdventure, query: "DCA"))
        XCTAssertTrue(ParkBrowser.matches(.universalStudiosHollywood, query: "USH"))
    }

    func testExpandedLocationDetectorFindsARegionalParkAtItsCenter() {
        let match = ParkLocationDetector.nearestPark(
            latitude: 41.482612666666675,
            longitude: -82.68423844927537
        )

        XCTAssertEqual(match?.park, .cedarPoint)
        XCTAssertEqual(match?.distanceMiles ?? -1, 0, accuracy: 0.0001)
    }

    func testEverySupportedParkHasAValidEntranceRouteAnchor() throws {
        XCTAssertEqual(ParkEntranceLocations.coordinates.count, FloridaPark.allCases.count)
        for park in FloridaPark.allCases {
            let coordinate = try XCTUnwrap(
                ParkEntranceLocations.coordinates[park],
                "Missing entrance route anchor for \(park.name)"
            )
            XCTAssertTrue(coordinate.latitude.isFinite)
            XCTAssertTrue(coordinate.longitude.isFinite)
            XCTAssertTrue((-90...90).contains(coordinate.latitude))
            XCTAssertTrue((-180...180).contains(coordinate.longitude))
        }

        let magicKingdom = try XCTUnwrap(ParkEntranceLocations.coordinates[.magicKingdom])
        XCTAssertEqual(magicKingdom.latitude, 28.4160036778, accuracy: 0.0000000001)
        XCTAssertEqual(magicKingdom.longitude, -81.5811902834, accuracy: 0.0000000001)
    }

    func testDayPlannerUsesCoordinatesAndKeepsClosedRidesOutOfTheRoute() throws {
        let center = AttractionLocation(latitude: 28.4177, longitude: -81.5812)
        let nearby = makeRide(
            id: 1,
            name: "Nearby Ride",
            status: .open,
            waitTime: 20,
            trend: [35, 40, 45],
            location: AttractionLocation(latitude: 28.4180, longitude: -81.5810)
        )
        let distant = makeRide(
            id: 2,
            name: "Distant Ride",
            status: .open,
            waitTime: 20,
            trend: [35, 40, 45],
            location: AttractionLocation(latitude: 28.4060, longitude: -81.5700)
        )
        let closed = makeRide(
            id: 3,
            name: "Closed Ride",
            status: .down,
            location: AttractionLocation(latitude: 28.4178, longitude: -81.5811)
        )
        let plan = DayPlanner.build(
            rides: [distant, closed, nearby],
            requestedRideIDs: [nearby.id, distant.id, closed.id],
            startAt: start,
            endAt: start.addingTimeInterval(3 * 60 * 60),
            now: start.addingTimeInterval(-60),
            startLocation: center
        )

        XCTAssertEqual(try XCTUnwrap(plan.stops.first).rideName, "Nearby Ride")
        XCTAssertFalse(plan.stops.contains { $0.rideName == "Closed Ride" })
        XCTAssertLessThanOrEqual(plan.stops.last?.completeAt ?? .distantFuture, plan.endAt)
        XCTAssertEqual(plan.eligibleRideCount, 2)
        XCTAssertEqual(plan.locatedRideCount, 2)
        XCTAssertEqual(plan.unavailableRides.map(\.rideName), ["Closed Ride"])
    }

    func testDayPlannerAlwaysStartsWithTheNearestLocatedRideToTheEntrance() throws {
        let entrance = AttractionLocation(latitude: 28, longitude: -81)
        let closest = makeRide(
            id: 31,
            name: "Closest High Wait Ride",
            status: .open,
            waitTime: 60,
            trend: [10, 10, 10],
            location: AttractionLocation(latitude: 28, longitude: -81.001)
        )
        let farther = makeRide(
            id: 32,
            name: "Farther Low Wait Ride",
            status: .open,
            waitTime: 5,
            trend: [90, 90, 90],
            location: AttractionLocation(latitude: 28, longitude: -81.01)
        )
        let plan = DayPlanner.build(
            rides: [farther, closest],
            requestedRideIDs: [closest.id, farther.id],
            startAt: start,
            endAt: start.addingTimeInterval(3 * 60 * 60),
            now: start,
            startLocation: entrance
        )

        XCTAssertEqual(try XCTUnwrap(plan.stops.first).rideName, closest.name)
    }

    func testDayPlannerPrefersALocatedRideOverMissingLocationForTheFirstLeg() throws {
        let entrance = AttractionLocation(latitude: 28, longitude: -81)
        let located = makeRide(
            id: 33,
            name: "Located Ride",
            status: .open,
            waitTime: 50,
            trend: [10, 10, 10],
            location: AttractionLocation(latitude: 28, longitude: -81.005)
        )
        let missingLocation = makeRide(
            id: 34,
            name: "Unknown Location Ride",
            status: .open,
            waitTime: 0,
            trend: [100, 100, 100],
            location: nil
        )
        let plan = DayPlanner.build(
            rides: [missingLocation, located],
            requestedRideIDs: [located.id, missingLocation.id],
            startAt: start,
            endAt: start.addingTimeInterval(3 * 60 * 60),
            now: start,
            startLocation: entrance
        )

        XCTAssertEqual(try XCTUnwrap(plan.stops.first).rideName, located.name)
    }

    func testDayPlannerMovesAPastStartToNowWithoutExtendingDeparture() {
        let ride = makeRide(
            id: 4,
            name: "Current Ride",
            status: .open,
            waitTime: 10,
            location: AttractionLocation(latitude: 28.4180, longitude: -81.5810)
        )
        let now = start.addingTimeInterval(45 * 60)
        let end = start.addingTimeInterval(2 * 60 * 60)
        let plan = DayPlanner.build(
            rides: [ride],
            requestedRideIDs: [ride.id],
            startAt: start,
            endAt: end,
            now: now,
            startLocation: nil
        )

        XCTAssertEqual(plan.effectiveStartAt, now)
        XCTAssertTrue(plan.startsFromNow)
        XCTAssertLessThanOrEqual(plan.stops.last?.completeAt ?? .distantFuture, end)
    }

    func testDayPlannerKeepsAFutureRequestedStart() {
        let ride = makeRide(id: 40, name: "Future Ride", status: .open, waitTime: 15)
        let futureStart = start.addingTimeInterval(60 * 60)
        let plan = DayPlanner.build(
            rides: [ride],
            requestedRideIDs: [ride.id],
            startAt: futureStart,
            endAt: futureStart.addingTimeInterval(2 * 60 * 60),
            now: start,
            startLocation: nil
        )

        XCTAssertEqual(plan.effectiveStartAt, futureStart)
        XCTAssertFalse(plan.startsFromNow)
    }

    func testDayPlannerNeverAddsAnUnselectedLowPriorityRide() {
        let favorite = makeRide(id: 5, name: "Favorite Coaster", status: .open, waitTime: 35)
        let unselected = makeRide(id: 6, name: "Unselected Kiddie Ride", status: .open, waitTime: 0)
        let plan = DayPlanner.build(
            rides: [favorite, unselected],
            requestedRideIDs: [favorite.id],
            startAt: start,
            endAt: start.addingTimeInterval(2 * 60 * 60),
            now: start,
            startLocation: nil
        )

        XCTAssertEqual(plan.stops.map(\.rideName), ["Favorite Coaster"])
        XCTAssertTrue(plan.fitsAllRequested)
    }

    func testDayPlannerReturnsSpecificCutsWhenFavoritesDoNotFit() {
        let first = makeRide(id: 7, name: "Long Favorite", status: .open, waitTime: 60, trend: [80, 80, 80])
        let second = makeRide(id: 8, name: "Second Favorite", status: .open, waitTime: 55, trend: [70, 70, 70])
        let third = makeRide(id: 9, name: "Third Favorite", status: .open, waitTime: 45, trend: [60, 60, 60])
        let plan = DayPlanner.build(
            rides: [first, second, third],
            requestedRideIDs: [first.id, second.id, third.id],
            startAt: start,
            endAt: start.addingTimeInterval(90 * 60),
            now: start,
            startLocation: nil
        )

        XCTAssertFalse(plan.fitsAllRequested)
        XCTAssertFalse(plan.cutRides.isEmpty)
        XCTAssertEqual(plan.stops.count + plan.cutRides.count, 3)
        XCTAssertLessThanOrEqual(plan.stops.last?.completeAt ?? .distantFuture, plan.endAt)
        XCTAssertGreaterThan(plan.extraMinutesNeeded, 0)
    }

    func testDayPlannerKeepsNineteenFavoritesWhenTheyFitTheVisitWindow() {
        let entrance = AttractionLocation(latitude: 28, longitude: -81)
        let rides = (1...19).map { index in
            makeRide(
                id: 1_000 + index,
                name: "Favorite \(index)",
                status: .open,
                waitTime: 0,
                trend: [0, 0, 0],
                location: AttractionLocation(
                    latitude: 28,
                    longitude: -81 - Double(index) * 0.00001
                )
            )
        }
        let plan = DayPlanner.build(
            rides: rides,
            requestedRideIDs: Set(rides.map(\.id)),
            startAt: start,
            endAt: start.addingTimeInterval(4 * 60 * 60),
            now: start,
            startLocation: entrance
        )

        XCTAssertEqual(plan.stops.count, 19)
        XCTAssertTrue(plan.cutRides.isEmpty)
        XCTAssertTrue(plan.fitsAllRequested)
    }

    func testReopeningForecastCanRenderInTheSelectedParksLocalTime() {
        let estimate = makeEstimate(phase: .upcoming)
        let eastern = estimate.presentation(timeZone: FloridaPark.magicKingdom.timeZone)
        let pacific = estimate.presentation(timeZone: FloridaPark.sixFlagsMagicMountain.timeZone)

        XCTAssertNotEqual(eastern.range, pacific.range)
        XCTAssertEqual(
            pacific.range,
            "\(ParkTimeFormatter.time(estimate.windowStart, timeZone: FloridaPark.sixFlagsMagicMountain.timeZone))–\(ParkTimeFormatter.time(estimate.windowEnd, timeZone: FloridaPark.sixFlagsMagicMountain.timeZone))"
        )
        XCTAssertTrue(pacific.detail.contains("best guess \(pacific.bestGuess)"))
    }

    func testParkLocationDetectorFindsMagicKingdomAtParkCenter() {
        let match = ParkLocationDetector.nearestPark(latitude: 28.4177, longitude: -81.5812)

        XCTAssertEqual(match?.park, .magicKingdom)
        XCTAssertEqual(match?.distanceMiles ?? -1, 0, accuracy: 0.0001)
    }

    func testParkLocationDetectorFindsUniversalStudiosFloridaAtParkCenter() {
        let match = ParkLocationDetector.nearestPark(latitude: 28.4758, longitude: -81.4682)

        XCTAssertEqual(match?.park, .universalStudiosFlorida)
        XCTAssertEqual(match?.distanceMiles ?? -1, 0, accuracy: 0.0001)
    }

    func testParkLocationDetectorRejectsCoordinatesOutsideSupportedParkGeofences() {
        XCTAssertNil(ParkLocationDetector.nearestPark(latitude: 25.7617, longitude: -80.1918))
    }

    func testInWindowForecastKeepsFullWindowAndBestGuess() {
        let estimate = makeEstimate(phase: .inWindow)
        let presentation = estimate.presentation

        XCTAssertEqual(presentation.headline, "Inside predicted window")
        XCTAssertTrue(presentation.detail.contains(presentation.range))
        XCTAssertTrue(presentation.detail.contains("best guess \(presentation.bestGuess)"))
        XCTAssertTrue(presentation.inline.contains(presentation.range))
        XCTAssertTrue(presentation.inline.contains("best guess \(presentation.bestGuess)"))
    }

    func testMissedWindowRevisionClearlyPresentsTheFollowUpRange() {
        let upcoming = makeEstimate(
            phase: .upcoming,
            revision: 1,
            revisionReason: "WINDOW_MISSED"
        ).presentation
        let inWindow = makeEstimate(
            phase: .inWindow,
            revision: 2,
            revisionReason: "WINDOW_MISSED"
        ).presentation
        let missedAgain = makeEstimate(
            phase: .pastWindow,
            revision: 2,
            revisionReason: "WINDOW_MISSED"
        ).presentation

        XCTAssertEqual(upcoming.headline, "Revised reopening window")
        XCTAssertTrue(upcoming.inline.contains(upcoming.range))
        XCTAssertTrue(upcoming.inline.contains("best guess \(upcoming.bestGuess)"))
        XCTAssertEqual(inWindow.headline, "Inside revised window")
        XCTAssertEqual(missedAgain.headline, "Window ended · waiting for a fresh ride update")
        XCTAssertFalse(missedAgain.detail.contains("original"))
    }

    func testMinimumDowntimeUsesClearAtLeastWording() {
        let ride = makeRide(status: .down, minimumDownMinutes: 50)
        let display = ride.downTimePresentation

        XCTAssertEqual(display?.text, "Down for at least 50 min")
        XCTAssertFalse(display?.text.contains("+") ?? true)
        XCTAssertFalse(display?.text.localizedCaseInsensitiveContains("seen") ?? true)
        XCTAssertTrue(display?.accessibilityLabel.contains("at least 50 min") ?? false)
    }

    func testExactDowntimeUsesDownForWording() {
        let ride = makeRide(status: .down, elapsedDownMinutes: 42, minimumDownMinutes: 50)

        XCTAssertEqual(ride.downTimePresentation?.text, "Down for 42 min")
    }

    func testDowntimeFormatsHoursAndMinutes() {
        let exact = makeRide(status: .down, elapsedDownMinutes: 125)
        let minimum = makeRide(status: .down, minimumDownMinutes: 60)

        XCTAssertEqual(exact.downTimePresentation?.text, "Down for 2 hr 5 min")
        XCTAssertEqual(minimum.downTimePresentation?.text, "Down for at least 1 hr")
    }

    func testMissingDowntimeUsesExplicitUnavailableWording() {
        let ride = makeRide(status: .down)

        XCTAssertEqual(ride.downTimePresentation?.text, "Down · duration unavailable")
        XCTAssertFalse(ride.downTimePresentation?.text.localizedCaseInsensitiveContains("unknown") ?? true)
    }

    func testStableClosureTimestampOverridesStaleCounterAndAdvancesWithClock() {
        let closedAt = start.addingTimeInterval(-65 * 60)
        let ride = makeRide(
            status: .down,
            downSince: closedAt,
            elapsedDownMinutes: 2
        )

        XCTAssertEqual(
            ride.downTimePresentation(referenceDate: start)?.text,
            "Down for 1 hr 5 min"
        )
        XCTAssertEqual(
            ride.downTimePresentation(referenceDate: start.addingTimeInterval(60))?.text,
            "Down for 1 hr 6 min"
        )
    }

    @MainActor
    func testDowntimeAlertKeepsItsEventIdentityAndNamesTheTemporaryStatus() async throws {
        var submissions: [UNNotificationRequest] = []
        let service = NotificationService(authorizedForTest: .authorized) { submissions.append($0) }
        let alert = NativeSmartAlert(kind: .closed, parkId: 6, rideId: 138, rideName: "Space Mountain",
                                     waitTime: nil, observationAt: start)
        let delivered = await service.deliver(alerts: [alert], park: .magicKingdom, shouldDeliver: { _ in true })
        XCTAssertEqual(delivered, [alert])
        let request = try XCTUnwrap(submissions.first)
        XCTAssertEqual(request.content.title, "Space Mountain is down")
        XCTAssertTrue(request.content.body.contains("ride is down"))
        XCTAssertEqual(request.content.userInfo["kind"] as? String, "CLOSED")
    }

    @MainActor
    func testConfirmedForegroundReopeningSubmitsOneParkScopedNotification() async throws {
        let suite = "reopen-journey-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(6, forKey: "pivot.selectedPark")
        defaults.set(true, forKey: "pivot.alertsEnabled")
        NativeAlertPreferences(mode: .reopened).save(to: defaults)
        var submissions: [UNNotificationRequest] = []
        let service = NotificationService(authorizedForTest: .authorized) { submissions.append($0) }
        let store = DashboardStore(apiClient: hhnTestClient(), notificationService: service, defaults: defaults)
        defer {
            store.setSceneActive(false)
            AuditURLProtocol.response = nil
            defaults.removePersistentDomain(forName: suite)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let first = Date().timeIntervalSince(start) - 12
        func response(_ status: RideStatus, _ index: Int, pending: Bool = false) throws -> Data {
            try encoder.encode(makeSnapshot(sourceOffset: first + Double(index), ride: makeRide(status: status, reopenPending: pending)))
        }
        let closed = try response(.down, 0)
        AuditURLProtocol.response = { _ in closed }
        let baseline = expectation(description: "Foreground session applied its first closed observation")
        let subscription = store.$isRefreshing.dropFirst().filter { !$0 }.prefix(1).sink { _ in baseline.fulfill() }
        store.setSceneActive(true)
        await fulfillment(of: [baseline], timeout: 5)
        subscription.cancel()
        XCTAssertEqual(store.snapshot?.rides.first?.status, .down)
        XCTAssertTrue(submissions.isEmpty)
        let pending = try response(.open, 1, pending: true)
        AuditURLProtocol.response = { _ in pending }
        await store.refreshNow()
        XCTAssertTrue(submissions.isEmpty)
        let confirmed = try response(.open, 2)
        AuditURLProtocol.response = { _ in confirmed }
        await store.refreshNow()
        await store.refreshNow() // Replaying the same observation must stay quiet.
        XCTAssertEqual(submissions.count, 1)
        let request = try XCTUnwrap(submissions.first)
        XCTAssertEqual(request.content.title, "Space Mountain reopened")
        XCTAssertEqual(request.content.userInfo["parkId"] as? Int, 6)
        XCTAssertEqual(request.content.userInfo["rideId"] as? Int, 126)
        XCTAssertEqual(request.content.userInfo["kind"] as? String, "REOPENED")
        XCTAssertEqual(store.toastMessage, request.content.title)
    }

    func testRideTransitionsRequireBaselineAndConfirmedReopening() {
        let first = makeSnapshot(sourceOffset: 1, ride: makeRide(status: .open))
        let baselineResult = RideTransitionEngine.evaluate(selectedParkId: 6, previous: nil, current: first)
        XCTAssertTrue(baselineResult.alerts.isEmpty)

        let closed = makeSnapshot(sourceOffset: 2, ride: makeRide(status: .down))
        let closedResult = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: baselineResult.nextBaseline,
            current: closed
        )
        XCTAssertEqual(closedResult.alerts.map(\.kind), [.closed])

        let pendingOpen = makeSnapshot(sourceOffset: 3, ride: makeRide(status: .open, reopenPending: true))
        let pendingResult = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: closedResult.nextBaseline,
            current: pendingOpen
        )
        XCTAssertTrue(pendingResult.alerts.isEmpty)

        let confirmedOpen = makeSnapshot(sourceOffset: 4, ride: makeRide(status: .open))
        let reopenedResult = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: pendingResult.nextBaseline,
            current: confirmedOpen
        )
        XCTAssertEqual(reopenedResult.alerts.map(\.kind), [.reopened])
    }

    func testRideTransitionsSkipAnUnseenPollEvenWithinTwelveMinutes() {
        let down = makeSnapshot(sourceOffset: 0, ride: makeRide(status: .down))
        let previous = RideTransitionEngine.evaluate(selectedParkId: 6, previous: nil, current: down).nextBaseline
        var recovered = makeSnapshot(sourceOffset: 720, ride: makeRide(status: .open))
        recovered.previousPollAt = down.fetchedAt.addingTimeInterval(360)
        let resumed = RideTransitionEngine.evaluate(selectedParkId: 6, previous: previous, current: recovered)
        XCTAssertTrue(resumed.alerts.isEmpty)
        XCTAssertEqual(resumed.nextBaseline?.fetchedAt, recovered.fetchedAt)
        recovered.previousPollAt = down.fetchedAt
        XCTAssertEqual(RideTransitionEngine.evaluate(selectedParkId: 6, previous: previous,
            current: recovered).alerts.map(\.kind), [.reopened])
    }

    func testRideTransitionsAnEditOnTheSameFetchCanOnlyRemoveEvidence() {
        let down = makeSnapshot(sourceOffset: 0, ride: makeRide(status: .down))
        let previous = RideTransitionEngine.evaluate(selectedParkId: 6, previous: nil, current: down).nextBaseline
        let later = makeSnapshot(sourceOffset: 301, ride: makeRide(status: .open))
        for status: RideStatus? in [.scheduled, .stale, nil] {
            var cached = down
            cached.rides = status.map { [makeRide(status: $0)] } ?? []
            let interrupted = RideTransitionEngine.evaluate(selectedParkId: 6, previous: previous, current: cached)
            XCTAssertTrue(interrupted.alerts.isEmpty)
            let resumed = RideTransitionEngine.evaluate(selectedParkId: 6, previous: interrupted.nextBaseline, current: later)
            XCTAssertTrue(resumed.alerts.isEmpty)
        }
    }

    func testRideTransitionsRespectConfirmationWhenAClientMissedACalendarEdit() {
        let down = makeSnapshot(sourceOffset: 0, ride: makeRide(status: .down))
        let previous = RideTransitionEngine.evaluate(selectedParkId: 6, previous: nil, current: down).nextBaseline
        let pending = makeSnapshot(sourceOffset: 360, ride: makeRide(status: .open, reopenPending: true))
        let held = RideTransitionEngine.evaluate(selectedParkId: 6, previous: previous, current: pending).nextBaseline
        var later = makeSnapshot(sourceOffset: 720, ride: makeRide(status: .open))
        later.previousPollAt = pending.fetchedAt
        later.rides[0].reopenConfirmed = false
        XCTAssertTrue(RideTransitionEngine.evaluate(selectedParkId: 6, previous: held, current: later).alerts.isEmpty)
        later.rides[0].reopenConfirmed = true
        XCTAssertEqual(RideTransitionEngine.evaluate(selectedParkId: 6, previous: held, current: later).alerts.map(\.kind), [.reopened])
    }

    func testSameSnapshotFetchCannotReplayWhenProviderTimestampChanges() {
        let baseline = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: nil,
            current: makeSnapshot(
                sourceOffset: 2,
                waitStatusSourceOffset: 2,
                ride: makeRide(status: .open)
            )
        ).nextBaseline

        let repeated = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: baseline,
            current: makeSnapshot(
                sourceOffset: 2,
                waitStatusSourceOffset: 30,
                ride: makeRide(status: .down)
            )
        )

        XCTAssertTrue(repeated.alerts.isEmpty)
        XCTAssertEqual(repeated.nextBaseline, baseline)
    }

    func testScheduledClosureIsDecodedButNeverTreatedAsAnUnexpectedOutage() throws {
        let status = try JSONDecoder().decode(RideStatus.self, from: Data(#""SCHEDULED""#.utf8))
        XCTAssertEqual(status, .scheduled)

        let baseline = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: nil,
            current: makeSnapshot(sourceOffset: 1, ride: makeRide(status: .open))
        ).nextBaseline
        let scheduled = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: baseline,
            current: makeSnapshot(sourceOffset: 2, ride: makeRide(status: .scheduled))
        )

        XCTAssertTrue(scheduled.alerts.isEmpty)
        XCTAssertEqual(
            makeRide(status: .scheduled).statusDescription,
            "ThemeParks.wiki reports closed"
        )
    }

    func testAttractionOperatingWindowIsShownAsScheduledHours() {
        let window = AttractionOperatingWindow(
            state: "BEFORE_OPEN",
            openingTime: "10:00 AM",
            closingTime: nil,
            label: "Opens around 10:00 AM",
            source: "PIVOT_SCHEDULE_HINT",
            confidence: "HIGH",
            observedDays: 0
        )
        let ride = makeRide(status: .scheduled, operatingWindow: window)
        XCTAssertEqual(ride.statusDescription, "Opens around 10:00 AM")
    }

    func testProviderClosureAndConflictWordingRemainDistinct() {
        XCTAssertEqual(
            makeRide(status: .scheduled, scheduledReason: "CLOSED").statusDescription,
            "ThemeParks.wiki reports closed"
        )
        XCTAssertEqual(
            makeRide(status: .scheduled, scheduledReason: "REFURBISHMENT").statusDescription,
            "ThemeParks.wiki reports refurbishment"
        )
        XCTAssertEqual(
            makeRide(status: .stale, statusAgreement: "CONFLICT").statusDescription,
            "Status update pending · checking the newest source"
        )
        XCTAssertTrue(makeRide(status: .stale).statusDescription.hasPrefix("Source updated "))
    }

    func testForegroundRefreshAndOpenRideCopyUseThemeParksWiki() {
        XCTAssertEqual(DashboardStore.foregroundRefreshIntervalSeconds, 5)
        XCTAssertEqual(
            makeRide(status: .open, waitTime: 25).statusDescription,
            "ThemeParks.wiki reports open"
        )
        XCTAssertEqual(
            makeRide(status: .open, waitTime: 0).statusDescription,
            "Walk-on reported · ThemeParks.wiki"
        )
        XCTAssertEqual(
            makeRide(status: .open, waitTime: nil).statusDescription,
            "ThemeParks.wiki reports open · wait not recently posted"
        )
    }

    func testGlmDetectionClockDecodesWithoutLosingSourceMetadata() throws {
        let json = #"""
        {"status":"LIVE","sourceKind":"GLM","densityDetectedAt":[],"parkCoordinateDensityDetectedAt":[],"sampleRadiusMiles":5,"periodsDetected30Minutes":1,"coverageMinutes":1,"url":"https://nowcoast.noaa.gov/","glm":{"satellite":19,"status":"LIVE","lastDetectedAt":"2026-09-04T22:00:10.123Z","targetAt":"2026-09-04T22:30:10.123Z","observedThrough":"2026-09-04T22:01:00.000Z","state":"COUNTDOWN","clearMinutes":0,"boundaryUncertain":false}}
        """#
        let lightning = try PivotAPIClient.makeDecoder().decode(LightningDetails.self, from: Data(json.utf8))
        XCTAssertEqual(lightning.sourceKind, "GLM")
        let glm = try XCTUnwrap(lightning.glm)
        XCTAssertEqual(try XCTUnwrap(glm.targetAt).timeIntervalSince(try XCTUnwrap(glm.lastDetectedAt)), 1800, accuracy: 0.001)
        XCTAssertTrue(ParkTimeFormatter.observationTime(glm.lastDetectedAt, timeZone: TimeZone(secondsFromGMT: 0)).contains(":00:10"))
    }

    func testLaterLightningConstraintDoesNotRewriteTheRideClosureOrigin() {
        let evidence = makeDelayEvidence(closureTimingMatched: false)
        let ride = makeRide(
            status: .down,
            estimateKind: "WEATHER",
            delayType: "WEATHER",
            delayEvidence: evidence,
            weatherExposure: "OUTDOOR",
            forecastRevision: 1,
            forecastRevisionReason: "NEW_LIGHTNING"
        )

        XCTAssertTrue(ride.isPostOperationalWeatherConstraint)
        XCTAssertEqual(ride.statusDescription, "Ride delay · reopening now limited by lightning")
        XCTAssertEqual(ride.estimate?.estimateKind, "WEATHER")
        XCTAssertEqual(ride.delayEvidence?.closureTimingMatched, false)
        XCTAssertEqual(evidence.rideWeatherClearanceDescription, "Lightning clear clock reset")
    }

    func testRadarClosureWaveCopyDoesNotClaimVerifiedLightning() {
        let evidence = makeDelayEvidence(
            weatherOriginSignal: "RADAR_CLOSURE_WAVE",
            closureWaveUnknownRideCount: 1,
            clearanceState: "UNKNOWN"
        )

        XCTAssertEqual(
            evidence.rideWeatherClearanceDescription,
            "Provisional radar/NWS weather range · no verified strike"
        )
        XCTAssertEqual(evidence.closureWaveUnknownRideCount, 1)
        XCTAssertEqual(
            evidence.closureWaveOpenNonVetoDescription,
            "One contradictory OPEN row did not veto the park signal; its raw provider status was not overridden."
        )
    }

    func testRadarFallbackRejectedRevisionExplainsOperationalReplacement() throws {
        let estimate = makeEstimate(
            phase: .upcoming,
            revision: 1,
            revisionReason: "RADAR_FALLBACK_REJECTED"
        )
        let description = try XCTUnwrap(estimate.radarFallbackRejectedRevisionDescription)

        XCTAssertTrue(description.contains(
            "NOAA covering evidence rejected provisional park-weather classification, so a new operational estimate replaced it."
        ))
        XCTAssertNil(makeEstimate(phase: .upcoming).radarFallbackRejectedRevisionDescription)
    }

    func testReviewedRefurbishmentShowsOperatorAndExpectedReopenDate() {
        let closure = ScheduledClosure(
            parkId: 64,
            rideId: 5994,
            rideName: "Jurassic Park River Adventure",
            startsAt: Self.isoDate("2026-01-05T05:00:00.000Z"),
            expectedReopenAt: nil,
            expectedReopenLocalDate: "2026-12-17",
            source: ScheduledClosureSource(
                name: "Universal Orlando",
                url: "https://www.universalorlando.com/web/en/us/things-to-do/rides-attractions/jurassic-park-river-adventure",
                verifiedAt: Self.isoDate("2026-11-29T16:29:00.000Z")
            ),
            reason: "REFURBISHMENT"
        )
        let ride = makeRide(status: .scheduled, scheduledReason: "REFURBISHMENT", scheduledClosure: closure)

        XCTAssertEqual(ride.statusDescription, "Universal Orlando lists refurbishment")
        XCTAssertEqual(ParkTimeFormatter.scheduledReopenLabel(closure, timeZone: FloridaPark.islandsOfAdventure.timeZone), "Expected reopen Dec 17, 2026")
        let pending = makeRide(id: 5994, status: .stale, statusComparisonReason: "REFURBISHMENT_RETURN_UNCONFIRMED")
        XCTAssertEqual(pending.statusDescription, "Scheduled refurbishment period ended · awaiting an operating report")
        XCTAssertNil(pending.estimate)
    }

    func testScheduledReopeningUsesPublishedDatePrecisionAndPreservesConfirmedTimes() throws {
        var payload: [String: Any] = [
            "parkId": 64, "rideId": 5994, "rideName": "Jurassic Park River Adventure",
            "startsAt": "2026-01-05T05:00:00Z", "reason": "REFURBISHMENT",
            "source": ["name": "Universal Orlando", "url": "https://www.universalorlando.com"],
            "expectedReopenLocalDate": "2026-12-17", "expectedReopenAt": "2026-12-17T00:00:00Z"
        ]
        func label(in zone: TimeZone) throws -> String {
            let closure = try PivotAPIClient.makeDecoder().decode(ScheduledClosure.self, from: JSONSerialization.data(withJSONObject: payload))
            return ParkTimeFormatter.scheduledReopenLabel(closure, timeZone: zone)
        }
        let eastern = FloridaPark.islandsOfAdventure.timeZone
        XCTAssertEqual(try label(in: eastern), "Expected reopen Dec 17, 2026")
        XCTAssertEqual(try label(in: XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))), "Expected reopen Dec 17, 2026")
        payload["expectedReopenLocalDate"] = "2026-02-30"
        XCTAssertEqual(try label(in: eastern), "Expected reopen date not published")
        payload.removeValue(forKey: "expectedReopenLocalDate")
        payload["rideId"] = 8721
        payload["rideName"] = "Jurassic World VelociCoaster"
        let midnightUTC = Self.isoDate("2026-12-17T00:00:00.000Z")
        XCTAssertEqual(try label(in: eastern), "Expected reopen \(ParkTimeFormatter.dateTime(midnightUTC, timeZone: eastern))")
        XCTAssertTrue(try label(in: eastern).contains("7:00"))
        payload.removeValue(forKey: "expectedReopenAt")
        XCTAssertEqual(try label(in: eastern), "Expected reopen date not published")
    }

    func testReopeningEvidenceExplainsTheSecondObservationAndPreservesRevisionNumbers() {
        let initial = makeEstimate(phase: .upcoming)
        let second = makeEstimate(phase: .upcoming, revision: 1, revisionReason: "CLOSURE_CONFIRMED")
        let other = makeEstimate(phase: .upcoming, revision: 2, revisionReason: "FUTURE_REASON")
        XCTAssertEqual(initial.issuanceDescription, "Initial forecast issued \(ParkTimeFormatter.dateTime(initial.issuedAt)).")
        XCTAssertEqual(second.issuanceDescription, "Revision 1 issued \(ParkTimeFormatter.dateTime(second.issuedAt)) after a second live observation confirmed the ride was still down.")
        XCTAssertEqual(other.issuanceDescription, "Revision 2 issued \(ParkTimeFormatter.dateTime(other.issuedAt)).")
    }

    func testOpenToStaleToDownRetainsOpenAndEmitsEventualClosure() {
        let open = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: nil,
            current: makeSnapshot(sourceOffset: 1, ride: makeRide(status: .open))
        )
        let stale = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: open.nextBaseline,
            current: makeSnapshot(sourceOffset: 2, ride: makeRide(status: .stale))
        )

        XCTAssertTrue(stale.alerts.isEmpty)
        XCTAssertEqual(stale.nextBaseline?.rides[126]?.status, .open)

        let down = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: stale.nextBaseline,
            current: makeSnapshot(sourceOffset: 3, ride: makeRide(status: .down))
        )
        XCTAssertEqual(down.alerts.map(\.kind), [.closed])
    }

    func testDownToScheduledOrStaleToOpenCannotProveReopening() {
        for nonActionableStatus in [RideStatus.scheduled, .stale] {
            let down = RideTransitionEngine.evaluate(
                selectedParkId: 6,
                previous: nil,
                current: makeSnapshot(sourceOffset: 1, ride: makeRide(status: .down))
            )
            let intermediate = RideTransitionEngine.evaluate(
                selectedParkId: 6,
                previous: down.nextBaseline,
                current: makeSnapshot(
                    sourceOffset: 2,
                    ride: makeRide(status: nonActionableStatus, radarEligible: false)
                )
            )

            XCTAssertTrue(intermediate.alerts.isEmpty)
            XCTAssertEqual(intermediate.nextBaseline?.rides[126]?.status, nonActionableStatus)
            XCTAssertEqual(intermediate.nextBaseline?.rides[126]?.radarEligible, false)

            let open = RideTransitionEngine.evaluate(
                selectedParkId: 6,
                previous: intermediate.nextBaseline,
                current: makeSnapshot(sourceOffset: 3, ride: makeRide(status: .open))
            )
            XCTAssertTrue(open.alerts.isEmpty)
        }
    }

    func testDateDecoderAcceptsFractionalZAndOffsetDates() throws {
        struct Dates: Decodable {
            let fractional: Date
            let offset: Date
        }
        let json = #"{"fractional":"2026-08-02T14:37:43.154Z","offset":"2026-08-02T14:25:00+00:00"}"#
        let dates = try PivotAPIClient.makeDecoder().decode(Dates.self, from: Data(json.utf8))

        XCTAssertEqual(dates.fractional.timeIntervalSince(dates.offset), 763.154, accuracy: 0.001)
    }

    func testSnapshotDecodesBourneAndItsFullDailyScheduleSource() throws {
        let snapshot = try makeShowSnapshot(
            shows: [Self.bourneShowJSON],
            sourceWarning: nil
        )
        let bourne = try XCTUnwrap(snapshot.showList.first)

        XCTAssertEqual(bourne.name, "The Bourne Stuntacular")
        XCTAssertEqual(bourne.showtimes.count, 3)
        XCTAssertEqual(bourne.showtimes.map(\.startTime), [
            Self.isoDate("2026-08-03T15:15:00.000Z"),
            Self.isoDate("2026-08-03T16:00:00.000Z"),
            Self.isoDate("2026-08-03T17:00:00.000Z")
        ])
        XCTAssertEqual(snapshot.nextShowName, "The Bourne Stuntacular")
        XCTAssertEqual(snapshot.nextShowAt, Self.isoDate("2026-08-03T15:15:00.000Z"))
        XCTAssertEqual(snapshot.showsSource?.name, "Universal Orlando Resort")
        XCTAssertEqual(snapshot.showsSource?.scheduleDate, "2026-08-03")
        XCTAssertEqual(snapshot.showsSource?.updateCadenceMinutes, 5)
        XCTAssertFalse(snapshot.showsSource?.stale ?? true)
        XCTAssertEqual(snapshot.showScheduleSourceLabel, "Schedule data from Universal Orlando Resort")
        XCTAssertTrue(bourne.dailyScheduleText.contains("11:15"))
        XCTAssertTrue(bourne.dailyScheduleText.contains("12:00"))
        XCTAssertTrue(bourne.dailyScheduleText.contains("1:00"))
        XCTAssertEqual(bourne.dailyScheduleText.filter { $0 == "·" }.count, 2)
    }

    func testShowLineupFollowsActiveAndNextPerformancesAcrossBoundaries() throws {
        let now = Self.isoDate("2026-08-03T15:00:00.000Z")
        func show(_ id: String, _ starts: [Int]) -> LiveShow {
            let slots = starts.map { offset -> LiveShowtime in
                let start = now.addingTimeInterval(TimeInterval(offset))
                return LiveShowtime(type: "Performance Time", startTime: start,
                                    endTime: start.addingTimeInterval(300))
            }
            return LiveShow(id: id, name: id, status: nil, showtimes: slots,
                nextShowAt: slots.last?.startTime, nextShowEndAt: nil, nextShowType: nil, sourceUpdatedAt: now)
        }
        let park = FloridaPark.universalStudiosFlorida
        var snapshot = try makeShowSnapshot(shows: [], sourceWarning: nil)
        snapshot.shows = [
            show("Later", [3601]), show("Next", [3600]), show("Now", [600, -60, -900, 600]),
            show("Second", [61]), show("First", [52]), show("Untimed", []), show("Ended", [-300])
        ]
        func listings(after seconds: TimeInterval) -> [ShowLineup.Listing] {
            ShowLineup(snapshot: snapshot, park: park, refreshFailed: false, at: now.addingTimeInterval(seconds)).listings
        }
        let rows = listings(after: 0)
        let active = try XCTUnwrap(rows.first { $0.period == .now })
        XCTAssertEqual(active.id, "Now")
        XCTAssertEqual(active.countdown, "in 10 min")
        XCTAssertEqual(active.earlier.count, 1)
        XCTAssertEqual(active.remaining.count, 1, "Duplicate slots must not create duplicate actions")
        XCTAssertTrue(active.canPlan(try XCTUnwrap(active.next)))
        XCTAssertFalse(active.canPlan(try XCTUnwrap(active.active)))
        XCTAssertEqual(rows.filter { $0.period == .next }.map(\.id), ["First", "Second", "Next"])
        XCTAssertEqual(rows.filter { $0.period == .next }.compactMap(\.countdownMinutes), [1, 2, 60])
        XCTAssertEqual(rows.first { $0.period == .later }?.countdown, "in 1 hr 1 min")
        XCTAssertEqual(rows.first { $0.period == .later }?.spokenCountdown, "In 1 hour and 1 minute")
        XCTAssertEqual(rows.first { $0.id == "Next" }?.spokenCountdown, "In 1 hour")
        XCTAssertEqual(rows.first { $0.id == "First" }?.spokenCountdown, "In 1 minute")
        XCTAssertEqual(rows.first { $0.id == "Ended" }?.status, "Finished for today")
        XCTAssertNil(rows.first { $0.id == "Untimed" }?.countdown)
        let started = try XCTUnwrap(listings(after: 52).first { $0.id == "First" })
        XCTAssertEqual(started.period, .now)
        XCTAssertNil(started.countdown)
        XCTAssertTrue(started.remaining.isEmpty)
        XCTAssertEqual(listings(after: 240).first { $0.id == "Now" }?.period, .next)
        XCTAssertEqual(listings(after: 240).first { $0.id == "Now" }?.countdownMinutes, 6)
        XCTAssertEqual(listings(after: 600).first { $0.id == "Now" }?.period, .now)
    }

    func testShowLineupDoesNotInventARunningTimeWhenOnlyTheStartIsKnown() throws {
        let park = FloridaPark.universalStudiosFlorida
        let now = Self.isoDate("2026-08-03T15:00:00.000Z")
        var snapshot = try makeShowSnapshot(shows: [], sourceWarning: nil)
        let start = now.addingTimeInterval(60)
        for end in [nil, Optional(start)] {
            let slot = LiveShowtime(type: "Character Appearance", startTime: start, endTime: end)
            let later = LiveShowtime(type: "Performance Time", startTime: start.addingTimeInterval(3600), endTime: nil)
            snapshot.shows = [LiveShow(id: "entry", name: "Entry", status: "OPERATING",
                showtimes: [slot, later], nextShowAt: start, nextShowEndAt: end,
                nextShowType: slot.type, sourceUpdatedAt: now)]
            func listing(_ seconds: TimeInterval) throws -> ShowLineup.Listing {
                try XCTUnwrap(ShowLineup(snapshot: snapshot, park: park, refreshFailed: false,
                                         at: start.addingTimeInterval(seconds)).listings.first)
            }
            XCTAssertNil(slot.publishedEnd)
            XCTAssertEqual(try listing(-1).countdown, "in 1 min")
            XCTAssertTrue(try listing(-1).canPlan(slot))
            for second in [0.0, 59.0] {
                let row = try listing(second)
                XCTAssertEqual(row.period, .now)
                XCTAssertEqual(row.status, "Starting now")
                XCTAssertEqual(row.next?.id, later.id)
                XCTAssertFalse(row.canPlan(slot))
                XCTAssertTrue(row.canPlan(later))
            }
            let row = try listing(60)
            XCTAssertEqual(row.period, .next)
            XCTAssertNil(row.active)
            XCTAssertEqual(row.earlier.map(\.id), [slot.id])
            XCTAssertEqual(row.countdownMinutes, 59)
        }
    }

    func testShowLineupWithholdsCountdownAndPlanningForUnverifiedTimes() throws {
        let park = FloridaPark.universalStudiosFlorida
        let now = Self.isoDate("2026-08-03T15:00:00.000Z")
        var snapshot = try makeShowSnapshot(shows: [Self.bourneShowJSON], sourceWarning: nil)
        let source = try XCTUnwrap(snapshot.showsSource)
        let original = try XCTUnwrap(snapshot.showList.first)
        func row(failed: Bool = false, age: TimeInterval = 0) throws -> ShowLineup.Listing {
            try XCTUnwrap(ShowLineup(snapshot: snapshot, park: park, refreshFailed: failed,
                                     at: now.addingTimeInterval(age)).listings.first)
        }
        func verifyHidden(_ row: ShowLineup.Listing, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertNil(row.period, file: file, line: line)
            XCTAssertNil(row.countdown, file: file, line: line)
            XCTAssertNil(row.spokenCountdown, file: file, line: line)
            XCTAssertFalse(row.remaining.contains(where: row.canPlan), file: file, line: line)
        }
        XCTAssertEqual(try row().countdownMinutes, 15)
        XCTAssertEqual(try row(age: 899).countdownMinutes, 1)
        verifyHidden(try row(failed: true))
        verifyHidden(try row(age: 900))
        verifyHidden(try row(age: -1))
        XCTAssertTrue(ShowLineup(snapshot: snapshot, park: .epcot, refreshFailed: false, at: now).listings.isEmpty)
        for invalid in ["missing", "stale", "warning", "wrong day", "future"] {
            snapshot.showsSource = ShowScheduleSource(name: source.name, label: source.label, url: source.url,
                fetchedAt: invalid == "missing" ? nil : source.fetchedAt,
                sourceUpdatedAt: invalid == "future" ? now.addingTimeInterval(600) : source.sourceUpdatedAt,
                scheduleDate: invalid == "wrong day" ? "2026-08-02" : source.scheduleDate,
                stale: invalid == "stale", warning: invalid == "warning" ? "Refresh failed" : nil, updateCadenceMinutes: 5)
            verifyHidden(try row())
        }
        snapshot.showsSource = source
        for kind in ["At capacity", "Operating", "Unverified", "Cancelled", "Unknown"] {
            let time = LiveShowtime(type: kind, startTime: now.addingTimeInterval(120), endTime: now.addingTimeInterval(900))
            snapshot.shows = [LiveShow(id: original.id, name: original.name, status: nil, showtimes: [time],
                                       nextShowAt: time.startTime, nextShowEndAt: nil, nextShowType: kind, sourceUpdatedAt: now)]
            verifyHidden(try row())
        }
        snapshot.shows = [LiveShow(id: original.id, name: original.name, status: "CANCELLED",
                                  showtimes: original.showtimes, nextShowAt: original.nextShowAt,
                                  nextShowEndAt: nil, nextShowType: nil, sourceUpdatedAt: now)]
        verifyHidden(try row())
        snapshot.shows = [LiveShow(id: original.id, name: original.name, status: nil,
                                  showtimes: [], nextShowAt: original.nextShowAt,
                                  nextShowEndAt: nil, nextShowType: nil, sourceUpdatedAt: now)]
        let hint = try row()
        verifyHidden(hint)
        XCTAssertEqual(hint.status, "Time unverified")
        XCTAssertEqual(hint.next?.startTime, try XCTUnwrap(original.nextShowAt))
        XCTAssertEqual(hint.listedStart, original.nextShowAt)
        XCTAssertFalse(hint.verified)
        snapshot.shows = [LiveShow(id: original.id, name: original.name, status: nil,
                                  showtimes: [], nextShowAt: now.addingTimeInterval(86_400),
                                  nextShowEndAt: nil, nextShowType: nil, sourceUpdatedAt: now)]
        XCTAssertNil(try row().next)
    }

    func testShowLineupResolvesConflictingStartsOnceAndRespectsCapacity() throws {
        let park = FloridaPark.universalStudiosFlorida
        let now = Self.isoDate("2026-08-03T15:00:00.000Z")
        let start = now.addingTimeInterval(300)
        let end = start.addingTimeInterval(1200)
        let show = LiveShowtime(type: "Performance", startTime: start, endTime: end)
        let other = LiveShowtime(type: "Showtime", startTime: start, endTime: end.addingTimeInterval(60))
        let full = LiveShowtime(type: "At capacity", startTime: start, endTime: nil)
        var snapshot = try makeShowSnapshot(shows: [], sourceWarning: nil)
        func listing(_ times: [LiveShowtime], at date: Date) throws -> ShowLineup.Listing {
            snapshot.shows = [LiveShow(id: "entry", name: "Entry", status: nil,
                                       showtimes: times, nextShowAt: start, nextShowEndAt: end,
                                       nextShowType: nil, sourceUpdatedAt: now)]
            return try XCTUnwrap(ShowLineup(snapshot: snapshot, park: park, refreshFailed: false,
                                            at: date).listings.first)
        }
        let row = try listing([show, other], at: now)
        XCTAssertEqual(row.countdownMinutes, 5)
        XCTAssertEqual(row.remaining.filter(row.canPlan).count, 1)
        XCTAssertNil(row.next?.publishedEnd)
        XCTAssertNil(try listing([show, other], at: start.addingTimeInterval(60)).active)
        for times in [[full, show], [show, full]] {
            let blocked = try listing(times, at: now)
            XCTAssertEqual(blocked.remaining.count, 1)
            XCTAssertNil(blocked.countdown)
            XCTAssertNil(blocked.listedStart)
            XCTAssertFalse(blocked.canPlan(show))
            XCTAssertTrue(blocked.status?.contains("At capacity") == true)
        }
    }

    func testShowLineupRequiresAnActiveNightForAnAfterMidnightStart() throws {
        let park = FloridaPark.universalStudiosFlorida
        // Midnight in Orlando, still part of the previous evening's event.
        let now = Self.isoDate("2026-10-11T04:00:00.000Z")
        let night = HorrorNight(date: "2026-10-10", modeStartsAt: now.addingTimeInterval(-25_200),
                                openingTime: now.addingTimeInterval(-21_600), closingTime: now.addingTimeInterval(7200))
        var snapshot = try makeShowSnapshot(shows: [], sourceWarning: nil)
        snapshot.showsSource = ShowScheduleSource(name: "Event", label: "Event", url: "https://example.invalid",
            fetchedAt: now, sourceUpdatedAt: now, scheduleDate: night.date, stale: false, warning: nil, updateCadenceMinutes: 5)
        let start = LiveShowtime(type: "Performance", startTime: now.addingTimeInterval(240), endTime: nil)
        func listing(_ slot: LiveShowtime) throws -> ShowLineup.Listing {
            snapshot.shows = [LiveShow(id: "night", name: "Night show", status: "SCHEDULED",
                showtimes: [slot], nextShowAt: slot.startTime, nextShowEndAt: nil,
                nextShowType: slot.type, sourceUpdatedAt: now)]
            return try XCTUnwrap(ShowLineup(snapshot: snapshot, park: park, refreshFailed: false, at: now).listings.first)
        }
        XCTAssertNil(try listing(start).countdown)
        snapshot.halloweenHorrorNights = HorrorNightSnapshot(night: night, scheduleCheckedAt: now, fetchedAt: now, houses: [])
        let verified = try listing(start)
        XCTAssertEqual(verified.period, .next)
        XCTAssertEqual(verified.countdownMinutes, 4)
        XCTAssertTrue(verified.canPlan(start))
        let outside = LiveShowtime(type: "Performance", startTime: night.closingTime, endTime: nil)
        let unverified = try listing(outside)
        XCTAssertNil(unverified.countdown)
        XCTAssertFalse(unverified.canPlan(outside))
    }

    func testShowSchedulePresentationDistinguishesUpcomingFinishedEmptyAndUnavailable() throws {
        let bourneSnapshot = try makeShowSnapshot(
            shows: [Self.bourneShowJSON],
            sourceWarning: nil
        )
        let upcoming = bourneSnapshot.showSchedulePresentation(
            referenceDate: Self.isoDate("2026-08-03T15:30:00.000Z")
        )
        let finished = bourneSnapshot.showSchedulePresentation(
            referenceDate: Self.isoDate("2026-08-03T18:00:00.000Z")
        )
        let noSchedule = try makeShowSnapshot(shows: [], sourceWarning: nil)
            .showSchedulePresentation(referenceDate: Self.isoDate("2026-08-03T15:30:00.000Z"))
        let unavailable = try makeShowSnapshot(
            shows: [],
            sourceWarning: "Daily schedule provider did not respond"
        ).showSchedulePresentation(referenceDate: Self.isoDate("2026-08-03T15:30:00.000Z"))

        XCTAssertEqual(upcoming.state, .upcoming)
        XCTAssertEqual(upcoming.headline, "The Bourne Stuntacular")
        XCTAssertEqual(upcoming.nextShowAt, Self.isoDate("2026-08-03T16:00:00.000Z"))
        XCTAssertEqual(upcoming.upcomingShowCount, 1)
        XCTAssertEqual(finished.state, .finishedForToday)
        XCTAssertEqual(finished.headline, "Finished for today")
        XCTAssertEqual(noSchedule.state, .noScheduledPerformances)
        XCTAssertEqual(noSchedule.headline, "No scheduled performances today")
        XCTAssertEqual(unavailable.state, .providerUnavailable)
        XCTAssertEqual(unavailable.detail, "Daily schedule provider did not respond")
    }

    func testShowScheduleRowPresentationMatchesCompactWebsiteLabels() throws {
        let snapshot = try makeShowSnapshot(
            shows: [Self.bourneShowJSON, Self.untimedShowJSON],
            sourceWarning: nil
        )
        let bourne = try XCTUnwrap(snapshot.showList.first)
        let upcoming = ShowScheduleRowFormatter.presentation(
            for: bourne,
            referenceDate: Self.isoDate("2026-08-03T15:30:00.000Z")
        )
        let finished = ShowScheduleRowFormatter.presentation(
            for: bourne,
            referenceDate: Self.isoDate("2026-08-03T18:00:00.000Z")
        )
        let untimed = ShowScheduleRowFormatter.presentation(
            for: try XCTUnwrap(snapshot.showList.last),
            referenceDate: Self.isoDate("2026-08-03T15:30:00.000Z")
        )
        let operating = LiveShowtime(
            type: "Operating",
            startTime: Self.isoDate("2026-08-03T15:00:00.000Z"),
            endTime: Self.isoDate("2026-08-03T16:00:00.000Z")
        )
        let meridiemSpace = "\u{202F}"

        XCTAssertEqual(upcoming.statusLabel, "Next 12:00\(meridiemSpace)PM")
        XCTAssertEqual(upcoming.countLabel, "3 times")
        XCTAssertEqual(finished.statusLabel, "Finished for today")
        XCTAssertEqual(untimed.statusLabel, "Time not posted today")
        XCTAssertEqual(untimed.countLabel, "Schedule")
        XCTAssertEqual(
            ShowScheduleRowFormatter.pillLabel(for: bourne.sortedShowtimes[0]),
            "11:15\(meridiemSpace)AM"
        )
        XCTAssertEqual(
            ShowScheduleRowFormatter.pillLabel(for: operating),
            "Available 11:00\(meridiemSpace)AM–12:00\(meridiemSpace)PM"
        )
        XCTAssertEqual(
            ShowScheduleRowFormatter.accessibilityLabel(for: operating),
            "Available from 11:00\(meridiemSpace)AM to 12:00\(meridiemSpace)PM"
        )
    }

    func testAllPublishedEntertainmentEntriesRemainAvailableForDisplay() throws {
        let snapshot = try makeShowSnapshot(
            shows: [
                Self.starlightShowJSON,
                Self.happilyEverAfterShowJSON,
                Self.untimedShowJSON
            ],
            sourceWarning: nil
        )

        XCTAssertEqual(snapshot.showList.map(\.name), [
            "Disney Starlight: Dream the Night Away",
            "Happily Ever After",
            "Untimed entertainment"
        ])
        XCTAssertEqual(snapshot.showList.last?.dailyScheduleText, "No timed performances published")
    }

    func testProductionV6SnapshotContractDecodesProviderAndLearningMetadata() throws {
        let data = Data(Self.productionV6SnapshotJSON.utf8)
        let snapshot = try PivotAPIClient.makeDecoder().decode(LiveParkSnapshot.self, from: data)
        let ride = try XCTUnwrap(snapshot.rides.first)
        let estimate = try XCTUnwrap(ride.estimate)
        let aggregatePrior = try XCTUnwrap(estimate.aggregateReliabilityPrior)

        XCTAssertEqual(snapshot.parkId, FloridaPark.magicKingdom.rawValue)
        XCTAssertEqual(snapshot.metrics.scheduledCount, 0)
        XCTAssertEqual(snapshot.queueTimesUpdatedAt, Self.isoDate("2026-08-03T01:55:23.000Z"))
        XCTAssertEqual(snapshot.themeParksWikiUpdatedAt, Self.isoDate("2026-08-03T01:56:14.012Z"))
        XCTAssertEqual(snapshot.waitStatusUpdatedAt, Self.isoDate("2026-08-03T01:56:14.012Z"))
        XCTAssertEqual(snapshot.themeParksWiki?.matchedRideCount, 1)
        XCTAssertEqual(ride.themeParksWikiStatus?.status, "DOWN")
        XCTAssertEqual(ride.statusAgreement, "AGREES")
        XCTAssertEqual(ride.statusProvenance, "QUEUE_TIMES_CONFIRMED_BY_THEMEPARKS_WIKI")
        XCTAssertEqual(ride.statusComparisonReason, "AGREEMENT")
        XCTAssertEqual(estimate.modelVersion, "PIVOT Ride Recovery v6")
        XCTAssertEqual(estimate.sameRideSampleSize, 4)
        XCTAssertEqual(estimate.sameRideCensoredSampleSize, 1)
        XCTAssertEqual(estimate.survivalEstimator, "weighted Kaplan-Meier with empirical-Bayes prior")
        XCTAssertEqual(estimate.calibration?.version, "PIVOT-ONLINE-CALIBRATION-v1")
        XCTAssertEqual(estimate.calibration?.basis, "same-ride residuals")
        XCTAssertEqual(estimate.historyProvenance?.confirmedTransitionCount, 18)
        XCTAssertEqual(estimate.historicalPrior?.basis, "none")
        XCTAssertTrue(aggregatePrior.applied)
        XCTAssertEqual(aggregatePrior.availabilityPercent, 96.5)
        XCTAssertFalse(aggregatePrior.eventLevel)
        XCTAssertEqual(aggregatePrior.evidenceCount, 0)
        XCTAssertFalse(aggregatePrior.evidenceAccounting.countsAsObservedOutage)
        XCTAssertEqual(aggregatePrior.evidenceAccounting.sampleSizeContribution, 0)
    }

    func testWindowMissedRevisionDecodesWithoutANewForecastPhase() throws {
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(Self.productionV6SnapshotJSON.utf8)) as? [String: Any]
        )
        var rides = try XCTUnwrap(json["rides"] as? [[String: Any]])
        var ride = try XCTUnwrap(rides.first)
        var estimate = try XCTUnwrap(ride["estimate"] as? [String: Any])
        estimate["forecastPhase"] = "UPCOMING"
        estimate["revision"] = 1
        estimate["revisionReason"] = "WINDOW_MISSED"
        ride["estimate"] = estimate
        rides[0] = ride
        json["rides"] = rides

        let data = try JSONSerialization.data(withJSONObject: json)
        let snapshot = try PivotAPIClient.makeDecoder().decode(LiveParkSnapshot.self, from: data)
        let decoded = try XCTUnwrap(snapshot.rides.first?.estimate)

        XCTAssertEqual(decoded.forecastPhase, .upcoming)
        XCTAssertEqual(decoded.revision, 1)
        XCTAssertEqual(decoded.revisionReason, "WINDOW_MISSED")
        XCTAssertTrue(decoded.isMissedWindowRevision)
    }

    func testExpandedWeatherContractDecodesFiveMileClearanceAndRadar() throws {
        struct ExpandedWeatherContract: Decodable {
            let evidence: DelayEvidence
            let weather: WeatherSnapshot
        }

        let json = #"""
        {
          "evidence": {
            "label": "Five-mile NOAA lightning-density match",
            "phase": "ACTIVE",
            "closureTimingMatched": true,
            "correlatedClosureCount": 4,
            "minimumCorrelatedClosures": 2,
            "matchedLightningAt": "2026-08-03T18:00:00.000Z",
            "lastLightningDensityAt": "2026-08-03T18:00:00.000Z",
            "nearestPositiveSampleMiles": 5,
            "lightningPeriods30Minutes": 1,
            "observedThunderstorm": true,
            "forecastThunderstorm": true,
            "convectiveAlertLevel": null,
            "clearanceAt": "2026-08-03T18:30:00.000Z",
            "clearanceVerifiedAt": null,
            "clearanceState": "COUNTDOWN",
            "clearMinutes": 18,
            "requiredClearMinutes": 30,
            "radarTrend": "EXITING",
            "radarReflectivityDbz": 24.5,
            "radarProjectedClearAt": "2026-08-03T18:16:00.000Z"
          },
          "weather": {
            "location": { "parkId": 6, "parkName": "Magic Kingdom Park", "latitude": 28.4177, "longitude": -81.5812 },
            "fetchedAt": "2026-08-03T18:18:00.000Z",
            "condition": "Thunderstorm",
            "temperatureF": 86,
            "windMph": 12,
            "precipitationChance": 80,
            "observedThunderstorm": true,
            "forecastThunderstorm": true,
            "forecastThunderstormUntil": "2026-08-03T19:00:00.000Z",
            "convectiveAlertLevel": null,
            "activeAlerts": [],
            "nws": {
              "status": "LIVE", "observedAt": "2026-08-03T18:15:00.000Z", "forecastUpdatedAt": "2026-08-03T18:00:00.000Z",
              "alertsCheckedAt": "2026-08-03T18:18:00.000Z", "observationStatus": "LIVE", "forecastStatus": "LIVE",
              "alertsStatus": "LIVE", "stationName": "KMCO", "url": "https://api.weather.gov/"
            },
            "lightning": {
              "status": "LIVE", "checkedAt": "2026-08-03T18:18:00.000Z",
              "densityDetectedAt": ["2026-08-03T18:00:00.000Z"], "parkCoordinateDensityDetectedAt": [],
              "lastDensityDetectedAt": "2026-08-03T18:00:00.000Z", "nearestPositiveSampleMiles": 5,
              "sampleRadiusMiles": 5, "periodsDetected30Minutes": 1, "maximumStrikeDensity": 1.25,
              "coverageMinutes": 180, "sourceUpdatedAt": "2026-08-03T18:18:00.000Z", "url": "https://nowcoast.noaa.gov/",
              "clearSinceAt": "2026-08-03T18:00:00.000Z", "clearMinutes": 18, "requiredClearMinutes": 30,
              "clearanceAt": "2026-08-03T18:30:00.000Z", "clearanceVerifiedAt": null,
              "clearanceState": "COUNTDOWN", "completeFrames30Minutes": 2, "gridResolutionMiles": 5
            },
            "radar": {
              "status": "LIVE", "checkedAt": "2026-08-03T18:18:00.000Z", "sourceUpdatedAt": "2026-08-03T18:16:00.000Z",
              "sampleRadiusMiles": 5, "maximumReflectivityDbz": 24.5, "trend": "EXITING", "trendDbzPerMinute": -0.7,
              "projectedClearAt": "2026-08-03T18:16:00.000Z", "coverageMinutes": 28, "url": "https://nowcoast.noaa.gov/"
            }
          }
        }
        """#

        let contract = try PivotAPIClient.makeDecoder().decode(ExpandedWeatherContract.self, from: Data(json.utf8))

        XCTAssertEqual(contract.evidence.clearanceState, "COUNTDOWN")
        XCTAssertEqual(contract.evidence.clearMinutes, 18)
        XCTAssertEqual(contract.evidence.requiredClearMinutes, 30)
        XCTAssertEqual(contract.evidence.radarTrend, "EXITING")
        XCTAssertNil(contract.evidence.closureWaveUnknownRideCount)
        XCTAssertEqual(contract.weather.lightning.sampleRadiusMiles, 5)
        XCTAssertEqual(contract.weather.lightning.completeFrames30Minutes, 2)
        XCTAssertEqual(contract.weather.radar?.trend, "EXITING")
        XCTAssertEqual(contract.weather.radar?.maximumReflectivityDbz, 24.5)

        var hardenedJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        )
        var hardenedEvidence = try XCTUnwrap(hardenedJSON["evidence"] as? [String: Any])
        hardenedEvidence["closureWaveUnknownRideCount"] = 2
        hardenedJSON["evidence"] = hardenedEvidence
        let hardenedData = try JSONSerialization.data(withJSONObject: hardenedJSON)
        let hardenedContract = try PivotAPIClient.makeDecoder().decode(ExpandedWeatherContract.self, from: hardenedData)
        XCTAssertEqual(hardenedContract.evidence.closureWaveUnknownRideCount, 2)
    }

    func testLegacySnapshotStillDecodesWithoutSupplementaryOrV6Metadata() throws {
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(Self.productionV6SnapshotJSON.utf8)) as? [String: Any]
        )
        json.removeValue(forKey: "sourceUpdatedAtByProvider")
        json.removeValue(forKey: "themeParksWiki")

        var metrics = try XCTUnwrap(json["metrics"] as? [String: Any])
        metrics.removeValue(forKey: "scheduledCount")
        json["metrics"] = metrics

        var rides = try XCTUnwrap(json["rides"] as? [[String: Any]])
        var ride = try XCTUnwrap(rides.first)
        for key in [
            "themeParksWikiStatus",
            "statusAgreement",
            "statusProvenance",
            "statusComparisonReason",
            "scheduledReason",
            "waitTimeSource",
            "scheduledClosure"
        ] {
            ride.removeValue(forKey: key)
        }
        var estimate = try XCTUnwrap(ride["estimate"] as? [String: Any])
        for key in [
            "sameRideSampleSize",
            "sameRideCensoredSampleSize",
            "survivalEstimator",
            "calibration",
            "historyProvenance",
            "historicalPrior",
            "aggregateReliabilityPrior"
        ] {
            estimate.removeValue(forKey: key)
        }
        ride["estimate"] = estimate
        rides[0] = ride
        json["rides"] = rides

        let legacyData = try JSONSerialization.data(withJSONObject: json)
        let snapshot = try PivotAPIClient.makeDecoder().decode(LiveParkSnapshot.self, from: legacyData)

        XCTAssertNil(snapshot.sourceUpdatedAtByProvider)
        XCTAssertEqual(snapshot.queueTimesUpdatedAt, snapshot.sourceUpdatedAt)
        XCTAssertEqual(snapshot.waitStatusUpdatedAt, snapshot.sourceUpdatedAt)
        XCTAssertNil(snapshot.themeParksWiki)
        XCTAssertNil(snapshot.metrics.scheduledCount)
        XCTAssertNil(snapshot.rides[0].statusAgreement)
        XCTAssertNil(snapshot.rides[0].estimate?.calibration)
        XCTAssertNil(snapshot.rides[0].estimate?.aggregateReliabilityPrior)
    }

    func testNewSnapshotFetchAllowsTransitionWhenProviderTimestampIsUnchanged() {
        let baseline = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: nil,
            current: makeSnapshot(
                sourceOffset: 1,
                waitStatusSourceOffset: 5,
                ride: makeRide(status: .open)
            )
        ).nextBaseline

        let newerSnapshot = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: baseline,
            current: makeSnapshot(
                sourceOffset: 20,
                waitStatusSourceOffset: 5,
                ride: makeRide(status: .down)
            )
        )

        XCTAssertEqual(newerSnapshot.alerts.map(\.kind), [.closed])
        XCTAssertEqual(newerSnapshot.nextBaseline?.fetchedAt, start.addingTimeInterval(20))
    }

    func testNewSnapshotFetchAllowsTransitionWhenProviderTimestampRegresses() {
        let baseline = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: nil,
            current: makeSnapshot(
                sourceOffset: 1,
                waitStatusSourceOffset: 10,
                ride: makeRide(status: .open)
            )
        ).nextBaseline

        let newerSnapshot = RideTransitionEngine.evaluate(
            selectedParkId: 6,
            previous: baseline,
            current: makeSnapshot(
                sourceOffset: 2,
                waitStatusSourceOffset: 5,
                ride: makeRide(status: .down)
            )
        )

        XCTAssertEqual(newerSnapshot.alerts.map(\.kind), [.closed])
        XCTAssertEqual(newerSnapshot.nextBaseline?.fetchedAt, start.addingTimeInterval(2))
    }

    func testLiveActivitySelectsTheHighestDemandCurrentClosure() {
        let weatherClosure = makeRide(
            id: 1,
            name: "Weather ride",
            status: .down,
            trend: [20, 25, 30]
        )
        let popularClosure = makeRide(
            id: 2,
            name: "Popular ride",
            status: .down,
            trend: [70, 80, 90]
        )
        let openRide = makeRide(
            id: 3,
            name: "Open ride",
            status: .open,
            trend: [100, 110, 120]
        )

        let selected = PIVOTLiveActivityRideSelector.mostPopularClosedRide(
            in: [weatherClosure, popularClosure, openRide]
        )

        XCTAssertEqual(selected?.id, popularClosure.id)
    }

    func testLiveActivityTargetKeepsClosureButWithholdsUnsupportedLegacyWindow() {
        let ride = makeRide(status: .down, downSince: start, elapsedDownMinutes: 42)
        let snapshot = makeSnapshot(sourceOffset: 42 * 60, ride: ride)
        let target = PIVOTLiveActivityTargetBuilder.makeTarget(
            selectedPark: .magicKingdom,
            snapshot: snapshot,
            featuredRide: ride
        )

        XCTAssertEqual(target?.attributes.parkID, FloridaPark.magicKingdom.rawValue)
        XCTAssertEqual(target?.attributes.parkName, "Magic Kingdom Park")
        XCTAssertEqual(target?.state.rideID, ride.id)
        XCTAssertEqual(target?.state.animationKey, target?.episodeIdentifier)
        XCTAssertEqual(target?.state.closureStartedAt, start)
        XCTAssertEqual(target?.state.closureDurationIsMinimum, false)
        XCTAssertEqual(target?.state.closureDurationText, "Down for 42 min")
        XCTAssertEqual(target?.state.closureDurationAccessibilityLabel, "Down for 42 min")
        XCTAssertEqual(target?.state.statusSummary, "Down · cause not published")
        XCTAssertNil(target?.state.windowStart)
        XCTAssertNil(target?.state.bestGuess)
        XCTAssertNil(target?.state.windowEnd)
        XCTAssertEqual(target?.state.forecastPhase, "UPCOMING")
        XCTAssertEqual(target?.state.forecastRevision, 0)
        XCTAssertEqual(target?.state.forecastRevisionReason, "INITIAL")
        XCTAssertEqual(target?.state.lastUpdated, snapshot.fetchedAt)
        XCTAssertEqual(target?.staleDate, snapshot.fetchedAt.addingTimeInterval(300))
        XCTAssertEqual(
            target?.episodeIdentifier,
            "6:126:\(Int(start.addingTimeInterval(-1_200).timeIntervalSince1970))"
        )
    }

    func testLiveActivityCarriesSelectedAccentAndDecodesLegacyAttributes() throws {
        let ride = makeRide(status: .down)
        let snapshot = makeSnapshot(sourceOffset: 0, ride: ride)
        let palette: [String: UInt32] = ["mint": 0x78e3bf, "blue": 0x87c7ff, "purple": 0xc1a5ff,
                                        "pink": 0xff9fce, "orange": 0xffb477, "gold": 0xf2d369]
        for (name, rgb) in palette {
            let target = try XCTUnwrap(PIVOTLiveActivityTargetBuilder.makeTarget(
                selectedPark: .magicKingdom, snapshot: snapshot, featuredRide: ride, accentName: name
            ))
            XCTAssertEqual(target.attributes.accentRGB, rgb)
            let decoded = try JSONDecoder().decode(PIVOTLiveActivityAttributes.self,
                                                   from: JSONEncoder().encode(target.attributes))
            XCTAssertEqual(decoded.accentName, name)
        }
        let legacy = Data(#"{"parkID":6,"parkName":"Magic Kingdom","timeZoneIdentifier":"America/New_York"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(PIVOTLiveActivityAttributes.self, from: legacy).accentRGB, 0x78e3bf)
    }

    func testLiveActivityFreshnessUsesFreshSnapshotForALongClosure() throws {
        let ride = makeRide(status: .down, elapsedDownMinutes: 45)
        let snapshot = makeSnapshot(sourceOffset: 20 * 60, ride: ride)
        let target = try XCTUnwrap(PIVOTLiveActivityTargetBuilder.makeTarget(
            selectedPark: .magicKingdom,
            snapshot: snapshot,
            featuredRide: ride
        ))

        XCTAssertEqual(ride.lastUpdated, start)
        XCTAssertGreaterThan(snapshot.fetchedAt.timeIntervalSince(ride.lastUpdated ?? snapshot.fetchedAt), 15 * 60)
        XCTAssertEqual(target.state.lastUpdated, snapshot.fetchedAt)
        XCTAssertEqual(target.staleDate, snapshot.fetchedAt.addingTimeInterval(300))
    }

    func testLiveActivityUpdatesTheSameClosureForAMissedWindowRevision() throws {
        let initialRide = makeRide(status: .down)
        let revisedRide = makeRide(
            status: .down,
            forecastRevision: 1,
            forecastRevisionReason: "WINDOW_MISSED"
        )
        let snapshot = makeSnapshot(sourceOffset: 5, ride: revisedRide)
        let initialTarget = try XCTUnwrap(PIVOTLiveActivityTargetBuilder.makeTarget(
            selectedPark: .magicKingdom,
            snapshot: makeSnapshot(sourceOffset: 4, ride: initialRide),
            featuredRide: initialRide
        ))
        let revisedTarget = try XCTUnwrap(PIVOTLiveActivityTargetBuilder.makeTarget(
            selectedPark: .magicKingdom,
            snapshot: snapshot,
            featuredRide: revisedRide
        ))

        XCTAssertEqual(revisedTarget.episodeIdentifier, initialTarget.episodeIdentifier)
        XCTAssertEqual(revisedTarget.state.forecastRevision, 1)
        XCTAssertEqual(revisedTarget.state.forecastRevisionReason, "WINDOW_MISSED")
        XCTAssertTrue(revisedTarget.state.isMissedWindowRevision)
        XCTAssertTrue(revisedTarget.requiresActivityUpdate(
            currentState: initialTarget.state,
            currentStaleDate: initialTarget.staleDate
        ))
    }

    func testLegacyLiveActivityStateDecodesWithoutRevisionFields() throws {
        let json = #"""
        {
          "rideID": 126,
          "episodeIdentifier": "6:126:1775320800",
          "rideName": "Space Mountain",
          "landName": "Tomorrowland",
          "closureStartedAt": "2026-04-05T16:40:00.000Z",
          "closureDurationIsMinimum": false,
          "closureDurationText": "Closed for 20 min",
          "closureDurationAccessibilityLabel": "Closed for 20 min",
          "delayType": "RIDE",
          "statusSummary": "Ride delay",
          "forecastPhase": "UPCOMING",
          "windowStart": "2026-04-05T17:00:00.000Z",
          "bestGuess": "2026-04-05T17:15:00.000Z",
          "windowEnd": "2026-04-05T17:30:00.000Z",
          "evidenceStrength": "Moderate",
          "lastUpdated": "2026-04-05T16:55:00.000Z"
        }
        """#

        let state = try PivotAPIClient.makeDecoder().decode(
            PIVOTLiveActivityAttributes.ContentState.self,
            from: Data(json.utf8)
        )

        XCTAssertNil(state.forecastRevision)
        XCTAssertNil(state.forecastRevisionReason)
        XCTAssertFalse(state.isMissedWindowRevision)
    }

    func testLiveActivityMinimumDurationUsesAContinuingTimerAnchor() {
        let ride = makeRide(status: .down, minimumDownMinutes: 8)
        let snapshot = makeSnapshot(sourceOffset: 30, ride: ride)
        let target = PIVOTLiveActivityTargetBuilder.makeTarget(
            selectedPark: .magicKingdom,
            snapshot: snapshot,
            featuredRide: ride
        )

        XCTAssertEqual(target?.state.closureDurationIsMinimum, true)
        XCTAssertEqual(
            target?.state.closureStartedAt,
            ride.estimate?.episodeAnchorAt
        )
        XCTAssertEqual(target?.state.closureDurationText, "Down for at least 8 min")

        let laterSnapshot = makeSnapshot(sourceOffset: 70, ride: ride)
        let laterTarget = PIVOTLiveActivityTargetBuilder.makeTarget(
            selectedPark: .magicKingdom,
            snapshot: laterSnapshot,
            featuredRide: ride
        )
        XCTAssertEqual(laterTarget?.state.closureStartedAt, target?.state.closureStartedAt)
        XCTAssertEqual(laterTarget?.state.animationKey, target?.state.animationKey)
    }

    func testLiveActivityAnimationKeyChangesForAnotherFeaturedRide() {
        let firstRide = makeRide(id: 126, name: "Space Mountain", status: .down)
        let secondRide = makeRide(id: 999, name: "Seven Dwarfs Mine Train", status: .down)
        let firstTarget = PIVOTLiveActivityTargetBuilder.makeTarget(
            selectedPark: .magicKingdom,
            snapshot: makeSnapshot(sourceOffset: 1, ride: firstRide),
            featuredRide: firstRide
        )
        let secondTarget = PIVOTLiveActivityTargetBuilder.makeTarget(
            selectedPark: .magicKingdom,
            snapshot: makeSnapshot(sourceOffset: 2, ride: secondRide),
            featuredRide: secondRide
        )

        XCTAssertNotEqual(firstTarget?.state.animationKey, secondTarget?.state.animationKey)
    }

    func testLiveActivitySkipsAnIdenticalContentUpdate() {
        let ride = makeRide(status: .down, elapsedDownMinutes: 42)
        let target = PIVOTLiveActivityTargetBuilder.makeTarget(
            selectedPark: .magicKingdom,
            snapshot: makeSnapshot(sourceOffset: 5, ride: ride),
            featuredRide: ride
        )!

        XCTAssertFalse(target.requiresActivityUpdate(
            currentState: target.state,
            currentStaleDate: target.staleDate
        ))
        XCTAssertTrue(target.requiresActivityUpdate(
            currentState: target.state,
            currentStaleDate: target.staleDate.addingTimeInterval(-1)
        ))
    }

    func testLiveActivityTargetEndsForPausedOrClearPark() {
        let closedRide = makeRide(status: .down, minimumDownMinutes: 8)
        let closedSnapshot = makeSnapshot(sourceOffset: 1, ride: closedRide)
        let openRide = makeRide(status: .open)
        let clearSnapshot = makeSnapshot(sourceOffset: 2, ride: openRide)

        XCTAssertNil(PIVOTLiveActivityTargetBuilder.makeTarget(
            selectedPark: nil,
            snapshot: closedSnapshot,
            featuredRide: closedRide
        ))
        XCTAssertNil(PIVOTLiveActivityTargetBuilder.makeTarget(
            selectedPark: .magicKingdom,
            snapshot: clearSnapshot,
            featuredRide: nil
        ))
    }

    @MainActor
    func testAppDrivenLiveActivityEndAllowsTheSameClosureToStartAgain() {
        let suiteName = "PIVOTTests.LiveActivity.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.set("6:126:episode", forKey: "pivot.liveActivity.lastRequestedEpisode")

        let service = LiveActivityService(defaults: defaults)
        service.synchronize(nil)

        XCTAssertNil(defaults.string(forKey: "pivot.liveActivity.lastRequestedEpisode"))
        defaults.removePersistentDomain(forName: suiteName)
    }

    private static var bourneShowJSON: [String: Any] {
        [
            "id": "uor.usf.shows.the_bourne_stuntacular",
            "name": "The Bourne Stuntacular",
            "status": "CLOSED",
            "showtimes": [
                [
                    "type": "Performance Time",
                    "startTime": "2026-08-03T15:15:00.000Z",
                    "endTime": NSNull()
                ],
                [
                    "type": "Performance Time",
                    "startTime": "2026-08-03T16:00:00.000Z",
                    "endTime": NSNull()
                ],
                [
                    "type": "Performance Time",
                    "startTime": "2026-08-03T17:00:00.000Z",
                    "endTime": NSNull()
                ]
            ],
            "nextShowAt": "2026-08-03T15:15:00.000Z",
            "nextShowEndAt": NSNull(),
            "nextShowType": "Performance Time",
            "sourceUpdatedAt": "2026-08-03T14:58:00.000Z"
        ]
    }

    private static func timedShowJSON(id: String, name: String, times: [String]) -> [String: Any] {
        [
            "id": id,
            "name": name,
            "status": "OPERATING",
            "showtimes": times.map { time in
                [
                    "type": "Performance Time",
                    "startTime": time,
                    "endTime": NSNull()
                ]
            },
            "nextShowAt": times.first ?? NSNull(),
            "nextShowEndAt": NSNull(),
            "nextShowType": "Performance Time",
            "sourceUpdatedAt": "2026-08-03T14:58:00.000Z"
        ]
    }

    private static var starlightShowJSON: [String: Any] {
        timedShowJSON(
            id: "mk.starlight",
            name: "Disney Starlight: Dream the Night Away",
            times: ["2026-08-03T21:00:00.000Z", "2026-08-03T23:00:00.000Z"]
        )
    }

    private static var happilyEverAfterShowJSON: [String: Any] {
        timedShowJSON(
            id: "mk.happily-ever-after",
            name: "Happily Ever After",
            times: ["2026-08-03T22:00:00.000Z"]
        )
    }

    private static var untimedShowJSON: [String: Any] {
        timedShowJSON(id: "mk.untimed", name: "Untimed entertainment", times: [])
    }

    private func makeShowSnapshot(
        shows: [[String: Any]],
        sourceWarning: String?
    ) throws -> LiveParkSnapshot {
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(Self.productionV6SnapshotJSON.utf8)) as? [String: Any]
        )
        json["parkId"] = FloridaPark.universalStudiosFlorida.rawValue
        json["park"] = [
            "name": "Universal Studios Florida",
            "destination": "Universal Orlando Resort",
            "operator": "Universal",
            "country": "United States",
            "timezone": "America/New_York"
        ]
        json["shows"] = shows
        if shows.isEmpty {
            json["nextShowAt"] = NSNull()
            json["nextShowName"] = NSNull()
        } else {
            json["nextShowAt"] = "2026-08-03T15:15:00.000Z"
            json["nextShowName"] = "The Bourne Stuntacular"
        }
        json["showsSourceUpdatedAt"] = "2026-08-03T14:58:00.000Z"
        var showSource: [String: Any] = [
            "name": "Universal Orlando Resort",
            "label": "Schedule data from Universal Orlando Resort",
            "url": "https://www.universalorlando.com/web/en/us/things-to-do/entertainment",
            "fetchedAt": "2026-08-03T15:00:00.000Z",
            "sourceUpdatedAt": "2026-08-03T14:58:00.000Z",
            "scheduleDate": "2026-08-03",
            "stale": false,
            "updateCadenceMinutes": 5
        ]
        if let sourceWarning {
            showSource["warning"] = sourceWarning
        } else {
            showSource["warning"] = NSNull()
        }
        json["showsSource"] = showSource

        let data = try JSONSerialization.data(withJSONObject: json)
        return try PivotAPIClient.makeDecoder().decode(LiveParkSnapshot.self, from: data)
    }

    private func reopeningFixture(estimate changes: [String: Any] = [:], lightning: [String: Any]? = nil,
                                  ride rideChanges: [String: Any] = [:], snapshot snapshotChanges: [String: Any] = [:],
                                  at referenceDate: Date? = nil) throws -> LiveParkSnapshot {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Self.productionV6SnapshotJSON.utf8)) as? [String: Any])
        let now = referenceDate ?? Self.isoDate("2026-10-13T18:00:00.000Z")
        func iso(_ offset: TimeInterval) -> String { ISO8601DateFormatter().string(from: now.addingTimeInterval(offset)) }
        json["fetchedAt"] = iso(0)
        json["sourceUpdatedAt"] = iso(0)
        var provider = try XCTUnwrap(json["themeParksWiki"] as? [String: Any])
        provider["fetchedAt"] = iso(0)
        provider["cacheStale"] = false
        provider["available"] = true
        json["themeParksWiki"] = provider
        var rows = try XCTUnwrap(json["rides"] as? [[String: Any]])
        var ride = rows[0]
        ride["status"] = "DOWN"
        ride["delayType"] = lightning == nil ? "RIDE" : "WEATHER"
        ride["weatherHoldActive"] = lightning != nil
        var estimate = try XCTUnwrap(ride["estimate"] as? [String: Any])
        estimate["issuedAt"] = iso(-30)
        estimate["windowStart"] = iso(300)
        estimate["historicalMedianAt"] = iso(1200)
        estimate["windowEnd"] = iso(2400)
        estimate["forecastPhase"] = "UPCOMING"
        estimate["sameRideSampleSize"] = 8
        estimate["effectiveSampleSize"] = 8
        estimate["recentSampleSize"] = 8
        estimate["distinctDayCount"] = 4
        estimate["startQuality"] = "observed"
        estimate["closureSignal"] = "confirmed"
        estimate["calibration"] = NSNull()
        var provenance = try XCTUnwrap(estimate["historyProvenance"] as? [String: Any])
        provenance["trainedThrough"] = iso(-86_400)
        estimate["historyProvenance"] = provenance
        if let lightning {
            var weather = try XCTUnwrap(json["weather"] as? [String: Any])
            var feed = try XCTUnwrap(weather["lightning"] as? [String: Any])
            feed["status"] = "LIVE"
            feed["sourceKind"] = "DENSITY"
            feed["checkedAt"] = iso(0)
            feed["sourceUpdatedAt"] = iso(-60)
            feed["completeFrames30Minutes"] = 3
            feed["clearanceState"] = "ACTIVE"
            feed["clearanceAt"] = iso(-120)
            feed["clearanceVerifiedAt"] = iso(-120)
            feed.merge(lightning) { _, new in new }
            weather["lightning"] = feed
            json["weather"] = weather
            estimate["estimateKind"] = "WEATHER"
            estimate["weatherClearanceAt"] = iso(-120)
            estimate["weatherRestartLagSampleSize"] = 8
        }
        estimate.merge(changes) { _, new in new }
        ride["estimate"] = estimate
        ride.merge(rideChanges) { _, new in new }
        rows[0] = ride
        json["rides"] = rows
        json.merge(snapshotChanges) { _, new in new }
        return try PivotAPIClient.makeDecoder().decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private var reopeningCalibration: [String: Any] {
        ["version": "PIVOT-ONLINE-CALIBRATION-v4", "basis": "same-ride residuals", "sampleSize": 25,
         "effectiveSampleSize": 20, "distinctRideCount": 1, "distinctParkCount": 1, "historicalCoverage": 0.8,
         "medianAdjustmentMinutes": 0, "intervalPaddingMinutes": 0, "trainedThrough": "2026-10-12T18:00:00Z"]
    }

    // ICU may use nonbreaking spacing before AM/PM. Keep clock values and
    // park time zones exact while accepting that display-only variation.
    private func normalizedDisplaySpaces(_ value: String?) -> String? {
        value?.replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    private func reopeningGuidance(_ snapshot: LiveParkSnapshot, at date: Date? = nil, failed: Bool = false) -> ReopeningGuidance {
        let now = date ?? snapshot.fetchedAt
        return ReopeningGuidance.presentation(ride: snapshot.rides[0], snapshot: snapshot,
            feedHealth: DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot,
                isLoading: false, refreshFailed: failed, at: now), at: now, timeZone: FloridaPark.magicKingdom.timeZone)
    }

    func testRadarEvidenceDistinguishesMissingSparseStaleAndUnavailable() throws {
        let missing = try reopeningFixture(estimate: ["sameRideSampleSize": NSNull()])
        let none = try reopeningFixture(estimate: ["sameRideSampleSize": 0,
            "sameRideHistory": ["completed": 0, "recent": 0, "distinctDays": 0, "effectiveSampleSize": 0]])
        let long = try reopeningFixture(estimate: ["sameRideSampleSize": 0,
            "sameRideHistory": ["completed": 12, "recent": 0, "distinctDays": 0, "effectiveSampleSize": 0]])
        let concentrated = try reopeningFixture(estimate: ["sameRideHistory": [
            "completed": 12, "recent": 8, "distinctDays": 1, "effectiveSampleSize": 8, "trainedThrough": "2026-10-12T18:00:00Z"
        ]])
        let absent = try reopeningFixture(ride: ["estimate": NSNull()])
        XCTAssertEqual(reopeningGuidance(missing).headline, "Ride history unavailable")
        XCTAssertEqual(reopeningGuidance(none).headline, "Ride history unavailable")
        XCTAssertTrue(reopeningGuidance(long).detail.contains("lasted this long"))
        XCTAssertTrue(reopeningGuidance(concentrated).detail.contains("across recent days"))
        XCTAssertTrue(reopeningGuidance(absent).detail.contains("No reliable reopening estimate"))
        for item in [missing, none, long, concentrated, absent] {
            XCTAssertNil(reopeningGuidance(item).range)
            XCTAssertNil(reopeningGuidance(item).estimatedBestPrediction)
            XCTAssertEqual(reopeningGuidance(item, failed: true).headline, "Current status unavailable")
        }
    }

    func testReopeningLogSurvivesZeroWaitSamplesAndZeroComparables() throws {
        let original = try reopeningFixture()
        let ride = original.rides[0]
        let event: [String: Any] = ["reopenedAt": "2026-10-12T17:00:00Z",
                                    "confirmedAt": "2026-10-12T17:05:00Z", "kind": "OPERATIONAL"]
        let log: [String: Any] = ["parkId": original.parkId, "rideId": ride.id, "reopeningCount": 1,
                                  "latestReopenings": [event]]
        func render(_ learning: [String: Any], _ evidence: [String: Any] = [:]) throws -> ReopeningGuidance {
            let empty: [String: Any] = ["sampleSize": 0, "sameRideSampleSize": 0]
            let item = try reopeningFixture(estimate: empty.merging(evidence) { _, new in new },
                                            ride: ["learning": learning, "waitHistory": [Any]()])
            return reopeningGuidance(item)
        }
        let older = try render(log)
        XCTAssertEqual(older.headline, "Reopening time uncertain")
        XCTAssertEqual(older.recordedHistory, "1 confirmed reopening for this ride")
        XCTAssertTrue(older.detail.contains("qualified"))
        let long = try render(log, ["sameRideHistory": ["completed": 1, "recent": 0,
            "distinctDays": 0, "effectiveSampleSize": 0]])
        XCTAssertEqual(long.recordedHistory, older.recordedHistory)
        XCTAssertTrue(long.detail.contains("lasted this long"))
        let reason = "This outage has already lasted longer than this ride’s longest recorded operational closure."
        let verified = try render(log, ["reliability": ["status": "NO_COMPARABLES",
            "showRange": false, "showBestGuess": false, "reason": reason]])
        XCTAssertEqual(verified.recordedHistory, older.recordedHistory)
        XCTAssertEqual(verified.detail, reason)
        let one: [String: Any] = ["completed": 1, "recent": 1, "distinctDays": 1, "effectiveSampleSize": 1]
        let later: [String: Any] = ["sampleSize": 1, "sameRideSampleSize": 1, "sameRideHistory": one,
            "reliability": ["status": "OUTLASTED_HISTORY", "showRange": false, "showBestGuess": false, "reason": reason]]
        let outlasted = try render(log, later)
        XCTAssertEqual(outlasted.detail, reason)
        XCTAssertEqual(outlasted.recordedHistory, older.recordedHistory)
        XCTAssertNil(outlasted.range)
        XCTAssertNil(outlasted.estimatedBestPrediction)
        let earlier = try render(log, ["sampleSize": 1, "sameRideSampleSize": 1, "sameRideHistory": one])
        XCTAssertTrue(earlier.detail.contains("at forecast time"))
        let conflict = try render(log, ["reliability": ["status": "NO_COMPARABLES",
            "showRange": true, "showBestGuess": true, "reason": reason]])
        XCTAssertEqual(conflict.detail, older.detail)
        let none = try render(["parkId": original.parkId, "rideId": ride.id, "reopeningCount": 0,
                               "latestReopenings": [Any]()])
        XCTAssertEqual(none.recordedHistory, "No confirmed reopenings recorded yet")
        let bulletin = try reopeningFixture(ride: ["learning": log, "estimate": NSNull(),
            "estimateUnavailableReason": "HISTORY_UNAVAILABLE"])
        XCTAssertEqual(reopeningGuidance(bulletin).recordedHistory, older.recordedHistory)
        XCTAssertEqual(reopeningGuidance(bulletin).headline, "Forecast unavailable")
        XCTAssertNil(reopeningGuidance(bulletin, failed: true).recordedHistory)
        for result in [older, long, verified, conflict, none, reopeningGuidance(bulletin)] {
            XCTAssertNil(result.range)
            XCTAssertNil(result.estimatedBestPrediction)
            XCTAssertNil(result.bestGuess)
        }
        var future = event
        future["confirmedAt"] = "2026-10-14T18:00:00Z"
        let invalid: [[String: Any]] = [
            ["parkId": original.parkId + 1], ["rideId": ride.id + 1], ["reopeningCount": -1],
            ["reopeningCount": 2], ["latestReopenings": [future]],
            ["reopeningCount": 2, "latestReopenings": [event, event]], ["latestReopenings": NSNull()]
        ]
        for changes in invalid {
            XCTAssertNil(try render(log.merging(changes) { _, new in new }).recordedHistory)
        }
    }

    func testRadarEvidenceUsesOnlyTheUniqueCurrentRideAndExpiresAt300Seconds() throws {
        let original = try reopeningFixture(estimate: ["calibration": reopeningCalibration])
        XCTAssertEqual(DashboardFeedHealth.maximumAge, 300)
        let time = original.fetchedAt
        XCTAssertNotNil(reopeningGuidance(original, at: time.addingTimeInterval(299)).range)
        for age: Double in [300, 301] {
            let saved = reopeningGuidance(original, at: time.addingTimeInterval(age))
            XCTAssertEqual(saved.headline, "Current status unavailable")
            XCTAssertNil(saved.range)
            XCTAssertNil(saved.estimatedBestPrediction)
        }
        var latest = original
        let feed = DashboardFeedHealth.presentation(parkSelected: true, snapshot: original,
            isLoading: false, refreshFailed: false, at: time)
        func render() -> ReopeningGuidance {
            ReopeningGuidance.presentation(ride: original.rides[0], snapshot: latest, feedHealth: feed,
                at: time, timeZone: FloridaPark.magicKingdom.timeZone)
        }
        latest.rides[0].estimate = nil
        XCTAssertNil(render().range)
        latest = original
        latest.rides[0].statusObservedAt = time.addingTimeInterval(-300)
        XCTAssertNil(render().range)
        latest = original
        latest.rides[0].statusEpisodeAnchorAt = time
        XCTAssertNil(render().range)
        latest = original
        latest.rides.append(latest.rides[0])
        XCTAssertNil(render().range)
        latest.rides = []
        XCTAssertNil(render().range)
    }

    // Status, entity IDs, clock and coordinates from the Dec 11 /api/live?park=64
    // response. Changes below exercise one invalid candidate at a time.
    func testRadarEvidenceVerifiedNearbyStandbyAndMissingRow() throws {
        let fetched = Self.isoDate("2026-12-11T22:09:47.815Z")
        let changed = Self.isoDate("2026-12-11T22:08:59.570Z")
        let now = Self.isoDate("2026-12-11T22:10:34.906Z")
        let downID = "3daca54f-50f0-44e9-a993-d706ce7520a0"
        let openID = "6af80308-647d-4d8b-bcf6-37517a93bdbc"
        let origin = AttractionLocation(latitude: 28.470164, longitude: -81.472939)
        let nearby = AttractionLocation(latitude: 28.472265, longitude: -81.4735195)
        var closed = makeRide(id: 5999, name: "Pteranodon Flyers", land: "Jurassic Park", status: .down,
            location: origin, themeParksWikiStatus: ThemeParksWikiRideStatus(entityId: downID, entityName: "Pteranodon Flyers",
                status: "DOWN", sourceUpdatedAt: Self.isoDate("2026-12-11T15:53:59.149Z"), matchedBy: "ENTITY_ID", sourceAgeSeconds: 22581))
        closed.providerEntityId = downID
        closed.estimate = nil
        let name = "Harry Potter and the Forbidden Journey™"
        func option(wait: Int? = 35, age: TimeInterval = 0, location: AttractionLocation? = nil, status: String = "OPERATING",
                    pending: Bool = false, entity: String? = nil, posted: Int = 35, label: String? = nil,
                    sourceAge: Int = 80) throws -> LiveRide {
            let modified = changed.addingTimeInterval(-age)
            let r = makeRide(id: 5992, name: label ?? name, land: "Hogsmeade", status: .open, waitTime: wait,
                reopenPending: pending, location: location ?? nearby, themeParksWikiStatus: ThemeParksWikiRideStatus(
                    waitTime: posted, entityId: entity ?? openID, entityName: name, status: status,
                    sourceUpdatedAt: modified, matchedBy: "ENTITY_ID", sourceAgeSeconds: sourceAge))
            var row = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(r)) as? [String: Any])
            row["lastUpdated"] = modified.timeIntervalSinceReferenceDate
            row["providerEntityId"] = openID
            return try JSONDecoder().decode(LiveRide.self, from: JSONSerialization.data(withJSONObject: row))
        }
        let base = makeSnapshot(sourceOffset: fetched.timeIntervalSince(start),
            themeParksWiki: makeThemeParksWikiSummary(fetchedAt: fetched), ride: closed)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(base)) as? [String: Any])
        json["parkId"] = 64
        var snapshot = try JSONDecoder().decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        func advice(_ options: [LiveRide], at time: Date = now, failed: Bool = false) throws -> ClosedRideAdvice {
            snapshot.rides = [closed] + options
            return try XCTUnwrap(ClosedRideAdvice.presentation(ride: closed, parkID: 64, snapshot: snapshot,
                feedHealth: DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot, isLoading: false,
                    refreshFailed: failed, at: time), refreshFailed: failed, at: time, timeZone: FloridaPark.islandsOfAdventure.timeZone))
        }
        let valid = try option()
        let result = try advice([valid])
        XCTAssertTrue(result.alternative?.contains(name) == true)
        XCTAssertTrue(result.alternative?.contains("35 min standby") == true)
        XCTAssertTrue(result.lastVerified?.contains("Last verified · Down ·") == true)
        XCTAssertTrue(normalizedDisplaySpaces(result.lastVerified)?.contains("5:09 PM") == true)
        XCTAssertTrue(try advice([option(wait: 0, posted: 0)]).alternative?.contains("0 min standby") == true)
        for rows in try [[option(wait: nil)], [option(age: 310)], [option(status: "CLOSED")], [option(pending: true)],
                         [option(location: AttractionLocation(latitude: 28.51, longitude: -81.47))],
                         [option(entity: downID)], [option(posted: 0)], [option(label: "Forbidden Journey Single Rider")],
                         [option(sourceAge: 300)], [valid, valid], []] {
            XCTAssertEqual(try advice(rows).alternative, "No nearby ride has a verified live wait.")
        }
        XCTAssertTrue(try advice([valid], at: changed.addingTimeInterval(299)).alternative?.contains(name) == true)
        XCTAssertEqual(try advice([valid], at: changed.addingTimeInterval(300)).alternative, "No nearby ride has a verified live wait.")
        let expired = try advice([valid], at: fetched.addingTimeInterval(300))
        XCTAssertNil(expired.alternative)
        XCTAssertEqual(expired.lastVerified, result.lastVerified)
        XCTAssertNil(try advice([valid], failed: true).alternative)
        closed.status = .stale
        closed.lastVerifiedStatus = VerifiedRideStatus(status: "CLOSED", observedAt: fetched)
        // A saved generic closure alone cannot establish a current outage.
        XCTAssertTrue(try advice([valid]).lastVerified?.contains("Last verified · Closed ·") == true)
        XCTAssertEqual(RadarObservation.savedClosure(in: snapshot, pinned: nil, at: now)?.id, closed.id)
        XCTAssertNil(PIVOTLiveActivityRideSelector.featuredClosedRide(in: snapshot.rides, pinnedRideID: closed.id))
        XCTAssertFalse(closed.isRadarDown)
        XCTAssertNil(reopeningGuidance(snapshot, at: now).range)
        XCTAssertNil(RadarObservation.savedClosure(in: snapshot, pinned: closed.id, at: fetched.addingTimeInterval(-1)))
        closed.lastVerifiedStatus = nil
        XCTAssertEqual(try advice([valid]).lastVerified, "No verified ride observation available.")
        XCTAssertNil(RadarObservation.savedClosure(in: snapshot, pinned: closed.id, at: now))
    }

    func testClosedRideAdviceRejectsOptionsWithoutVerifiedWaitOrLocation() throws {
        var snapshot = try reopeningFixture()
        let down = snapshot.rides[0]
        let now = snapshot.fetchedAt
        func advice(parkID: Int = 6, failed: Bool = false) -> ClosedRideAdvice? {
            ClosedRideAdvice.presentation(ride: down, parkID: parkID, snapshot: snapshot,
                feedHealth: DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot,
                    isLoading: false, refreshFailed: failed, at: now), refreshFailed: failed, at: now,
                timeZone: FloridaPark.magicKingdom.timeZone)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        func option(_ id: Int, _ name: String, _ land: String, _ wait: Int, pending: Bool = false) throws -> LiveRide {
            let ride = makeRide(id: id, name: name, land: land, status: .open, waitTime: wait, reopenPending: pending)
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(ride)) as? [String: Any])
            json["lastUpdated"] = ISO8601DateFormatter().string(from: now)
            return try PivotAPIClient.makeDecoder().decode(LiveRide.self, from: JSONSerialization.data(withJSONObject: json))
        }
        snapshot.rides += [try option(9001, "Other land", "Elsewhere", 0),
                           try option(9002, "In this land", down.land, 10),
                           try option(9003, "Unconfirmed", down.land, 2, pending: true)]
        let result = try XCTUnwrap(advice())
        XCTAssertTrue(result.decision.contains("estimated window"))
        XCTAssertEqual(result.alternative, "No nearby ride has a verified live wait.")
        XCTAssertNil(advice(failed: true)?.alternative)
        XCTAssertNil(advice(parkID: 65)?.alternative)
        snapshot.rides = [down]
        XCTAssertEqual(advice()?.alternative, "No nearby ride has a verified live wait.")
    }

    func testFloridaProfileCoversFirstReportsLongDelaysAndColdStarts() throws {
        let issued = "2026-10-13T18:00:00Z"
        let anchor = "2026-10-13T17:00:00Z"
        func make(_ fields: [String: Any] = [:], estimate: [String: Any] = [:]) throws -> LiveParkSnapshot {
            var profile: [String: Any] = [
                "parkId": 6, "rideId": 126, "group": "Roller coaster", "source": "PEERS",
                "elapsedMinutes": 60, "lowerMinutes": 5, "estimateMinutes": 20, "upperMinutes": 105,
                "completed": 0, "comparable": 0, "peerCount": 24, "peerRides": 3, "distinctDays": 0,
                "trainedThrough": "2026-10-13T16:50:00Z"]
            profile.merge(fields) { _, new in new }
            let decision: [String: Any] = ["status": "PROFILE", "showRange": true, "showBestGuess": true,
                                           "reason": "Based on other rides"]
            var changes: [String: Any] = [
                "modelVersion": RideRecoveryProfile.model, "issuedAt": issued, "episodeAnchorAt": anchor,
                "sameRideSampleSize": 0, "sampleSize": 24, "windowEnd": "2026-10-13T19:45:00Z",
                "closureSignal": "first-seen", "startQuality": "unknown", "reliability": decision, "recoveryProfile": profile]
            changes.merge(estimate) { _, new in new }
            return try reopeningFixture(estimate: changes, ride: ["statusObservedAt": issued, "statusEpisodeAnchorAt": anchor])
        }
        let pooled = try make()
        let result = reopeningGuidance(pooled)
        XCTAssertEqual(normalizedDisplaySpaces(result.range), "2:05 PM–3:45 PM")
        XCTAssertEqual(normalizedDisplaySpaces(result.bestPredictionLabel), "Rough estimate · 2:20 PM")
        XCTAssertTrue(result.detail.contains("3 other Florida rides"))
        XCTAssertTrue(reopeningGuidance(try make(["completed": 8])).detail.contains("outlasted"))
        let own = try make(["source": "RIDE", "comparable": 8, "completed": 9, "distinctDays": 4],
                           estimate: ["startQuality": "observed", "closureSignal": "confirmed",
                                      "sampleSize": 32, "sameRideSampleSize": 8])
        XCTAssertFalse(reopeningGuidance(own).isRoughEstimate)
        XCTAssertNotNil(reopeningGuidance(own).bestGuess)
        let baseline = try make(["source": "BASELINE", "peerCount": 0, "peerRides": 0, "trainedThrough": NSNull()],
                                estimate: ["sampleSize": 0])
        XCTAssertTrue(reopeningGuidance(baseline).detail.contains("General baseline"))
        XCTAssertNil(reopeningGuidance(pooled, failed: true).range)
        XCTAssertNil(reopeningGuidance(pooled, at: pooled.fetchedAt.addingTimeInterval(301)).range)
        let invalid: [[String: Any]] = [["parkId": 5], ["rideId": 129], ["elapsedMinutes": 10], ["peerRides": 25],
            ["estimateMinutes": 21], ["source": "RIDE"], ["source": "OTHER"], ["trainedThrough": "2026-10-14T16:50:00Z"]]
        for fields in invalid { XCTAssertNil(reopeningGuidance(try make(fields)).range, "\(fields)") }
        let closed = try make(estimate: ["serviceEndsAt": "2026-10-13T18:15:00Z"])
        XCTAssertNil(reopeningGuidance(closed).bestGuess)
        XCTAssertTrue(reopeningGuidance(closed).headline.contains("closing"))
        let short = try make(estimate: ["serviceEndsAt": "2026-10-13T18:30:00Z"])
        XCTAssertEqual(normalizedDisplaySpaces(reopeningGuidance(short).range), "2:05 PM–2:30 PM")
        let target = try XCTUnwrap(PIVOTLiveActivityTargetBuilder.makeTarget(selectedPark: .magicKingdom,
            snapshot: short, featuredRide: short.rides[0]))
        XCTAssertEqual(target.state.windowEnd, short.rides[0].estimate?.serviceEndsAt)
        XCTAssertEqual(target.state.bestGuess, short.rides[0].estimate?.historicalMedianAt)
    }

    func testSparseReopeningHistoryCannotShowAnExactGuess() throws {
        for count in [0, 1, 3] {
            let snapshot = try reopeningFixture(estimate: ["sameRideSampleSize": count])
            let result = reopeningGuidance(snapshot)
            XCTAssertNil(result.range)
            XCTAssertNil(result.bestGuess)
            XCTAssertTrue(result.detail.contains("lasted this long"))
        }
        XCTAssertNil(reopeningGuidance(try reopeningFixture(estimate: ["startQuality": "unknown"])).range)
        XCTAssertNil(reopeningGuidance(try reopeningFixture(estimate: ["closureSignal": "first-seen"])).range)
    }

    func testReopeningWindowAtTheModelWidthLimitNeedsScoredEvidence() throws {
        for (strength, end) in [("Moderate", "18:45"), ("Limited", "18:55"), ("Baseline", "19:05")] {
            var data: [String: Any] = ["modelVersion": "PIVOT Ride Recovery v8", "evidenceStrength": strength,
                "windowEnd": "2026-10-13T\(end):00Z"]
            XCTAssertNil(reopeningGuidance(try reopeningFixture(estimate: data)).range)
            data["calibration"] = reopeningCalibration
            XCTAssertNotNil(reopeningGuidance(try reopeningFixture(estimate: data)).range)
            var sparse = reopeningCalibration
            sparse["sampleSize"] = 8
            sparse["effectiveSampleSize"] = 8
            sparse["historicalCoverage"] = 0.495
            data["calibration"] = sparse
            XCTAssertNil(reopeningGuidance(try reopeningFixture(estimate: data)).range)
        }
    }

    func testReopeningRangeNeedsHistoryAndPointNeedsScoredSameRideSupport() throws {
        let supported = try reopeningFixture()
        XCTAssertNotNil(reopeningGuidance(supported).range)
        XCTAssertNil(reopeningGuidance(supported).bestGuess)
        XCTAssertNil(reopeningGuidance(supported).estimatedBestPrediction, "An unscored range does not justify a point")
        let calibration = reopeningCalibration
        let calibrated = reopeningGuidance(try reopeningFixture(estimate: ["calibration": calibration]))
        XCTAssertNotNil(calibrated.bestGuess)
        XCTAssertEqual(calibrated.bestPredictionLabel, "Best prediction · \(calibrated.bestGuess!) (estimate)")
        var poor = calibration
        poor["historicalCoverage"] = 0.3
        XCTAssertNil(reopeningGuidance(try reopeningFixture(estimate: ["calibration": poor])).range)
        poor = calibration
        poor["version"] = "PIVOT-ONLINE-CALIBRATION-v3"
        XCTAssertNil(reopeningGuidance(try reopeningFixture(estimate: ["calibration": poor])).bestGuess)
        poor = calibration
        poor["basis"] = "network residuals"
        XCTAssertNil(reopeningGuidance(try reopeningFixture(estimate: ["calibration": poor])).bestGuess)
    }

    func testBestReopeningPredictionUsesForecastMedianAndParkLocalTime() throws {
        let snapshot = try reopeningFixture(estimate: ["calibration": reopeningCalibration,
            "historicalMedianAt": "2026-10-13T18:17:00Z"])
        let now = snapshot.fetchedAt
        let health = DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot,
            isLoading: false, refreshFailed: false, at: now)
        for (zone, expectedTime, expectedRange) in [
            ("America/New_York", "2:17 PM", "2:05 PM–2:40 PM"),
            ("America/Los_Angeles", "11:17 AM", "11:05 AM–11:40 AM")
        ] {
            let guidance = ReopeningGuidance.presentation(ride: snapshot.rides[0], snapshot: snapshot,
                feedHealth: health, at: now, timeZone: try XCTUnwrap(TimeZone(identifier: zone)))
            XCTAssertEqual(normalizedDisplaySpaces(guidance.range), expectedRange)
            XCTAssertEqual(normalizedDisplaySpaces(guidance.bestPredictionLabel), "Best prediction · \(expectedTime) (estimate)")
            XCTAssertFalse(guidance.bestPredictionHasPassed)
            XCTAssertTrue(guidance.detail.contains("The park has not announced a reopening time"))
        }
    }

    func testBestReopeningPredictionMarksPassedPointWithinCurrentWindow() throws {
        let snapshot = try reopeningFixture(estimate: ["calibration": reopeningCalibration,
            "windowStart": "2026-10-13T18:02:00Z", "historicalMedianAt": "2026-10-13T18:05:00Z",
            "issuedAt": "2026-10-13T18:00:00Z"], at: Self.isoDate("2026-10-13T18:10:00.000Z"))
        let result = reopeningGuidance(snapshot)
        XCTAssertNotNil(result.range)
        XCTAssertTrue(result.bestPredictionHasPassed)
        XCTAssertEqual(normalizedDisplaySpaces(result.bestPredictionLabel), "Earlier best prediction · 2:05 PM (estimate)")
    }

    func testReopeningDisplayDisambiguatesDSTFallbackRangeAndBestPrediction() throws {
        let zone = FloridaPark.magicKingdom.timeZone
        let cases = [
            (now: "2026-11-01T05:46:00.000Z", start: "2026-11-01T05:51:00Z", best: "2026-11-01T06:01:00Z",
             end: "2026-11-01T06:21:00Z", range: "1:51 AM EDT–1:21 AM EST", bestLabel: "1:01 AM EST"),
            (now: "2026-11-01T05:57:00.000Z", start: "2026-11-01T06:00:00Z", best: "2026-11-01T06:10:00Z",
             end: "2026-11-01T06:30:00Z", range: "1:00 AM EST–1:30 AM EST", bestLabel: "1:10 AM EST")
        ]
        for sample in cases {
            let now = Self.isoDate(sample.now)
            for version in ["PIVOT-ONLINE-CALIBRATION-v4", "PIVOT-ONLINE-CALIBRATION-v3"] {
                var calibration = reopeningCalibration
                calibration["version"] = version
                let snapshot = try reopeningFixture(estimate: ["calibration": calibration,
                    "windowStart": sample.start, "historicalMedianAt": sample.best, "windowEnd": sample.end], at: now)
                let estimate = try XCTUnwrap(snapshot.rides[0].estimate)
                XCTAssertLessThan(estimate.windowStart, estimate.historicalMedianAt)
                XCTAssertLessThan(estimate.historicalMedianAt, estimate.windowEnd)
                XCTAssertEqual(zone.secondsFromGMT(for: now), -4 * 3600)
                XCTAssertEqual(zone.secondsFromGMT(for: estimate.windowEnd), -5 * 3600)
                let guidance = reopeningGuidance(snapshot)
                XCTAssertEqual(normalizedDisplaySpaces(guidance.range), sample.range)
                XCTAssertEqual(normalizedDisplaySpaces(guidance.estimatedBestPrediction), sample.bestLabel)
                XCTAssertEqual(normalizedDisplaySpaces(guidance.bestPredictionLabel), "Best prediction · \(sample.bestLabel) (estimate)")
                XCTAssertFalse(guidance.bestPredictionHasPassed)
                let forecast = estimate.presentation(timeZone: zone)
                XCTAssertEqual(forecast.range, guidance.range)
                XCTAssertEqual(forecast.bestGuess, guidance.estimatedBestPrediction)
                let target = try XCTUnwrap(PIVOTLiveActivityTargetBuilder.makeTarget(selectedPark: .magicKingdom,
                    snapshot: snapshot, featuredRide: snapshot.rides[0]))
                XCTAssertEqual(target.state.windowStart, estimate.windowStart)
                XCTAssertEqual(target.state.windowEnd, estimate.windowEnd)
                if version == "PIVOT-ONLINE-CALIBRATION-v4" {
                    XCTAssertEqual(normalizedDisplaySpaces(guidance.bestGuess), sample.bestLabel)
                    XCTAssertEqual(target.state.bestGuess, estimate.historicalMedianAt)
                } else {
                    XCTAssertNil(guidance.bestGuess)
                    XCTAssertNil(target.state.bestGuess, "DST formatting must not promote a v3 point into ActivityKit guidance")
                }
            }
        }
    }

    func testReopeningDisplayKeepsSameOffsetStringsUnchanged() throws {
        for (timestamp, zoneID, expectedRange, expectedBest) in [
            ("2026-11-01T05:00:00.000Z", "America/New_York", "1:05 AM–1:40 AM", "1:20 AM"),
            ("2026-11-01T06:05:00.000Z", "America/New_York", "1:10 AM–1:45 AM", "1:25 AM"),
            ("2026-11-01T05:46:00.000Z", "America/Los_Angeles", "10:51 PM–11:26 PM", "11:06 PM")
        ] {
            let now = Self.isoDate(timestamp)
            let zone = try XCTUnwrap(TimeZone(identifier: zoneID))
            let snapshot = try reopeningFixture(estimate: ["calibration": reopeningCalibration], at: now)
            let estimate = try XCTUnwrap(snapshot.rides[0].estimate)
            let guidance = ReopeningGuidance.presentation(ride: snapshot.rides[0], snapshot: snapshot,
                feedHealth: DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot,
                    isLoading: false, refreshFailed: false, at: now), at: now, timeZone: zone)
            let priorRange = "\(ParkTimeFormatter.time(estimate.windowStart, timeZone: zone))–\(ParkTimeFormatter.time(estimate.windowEnd, timeZone: zone))"
            let priorBest = ParkTimeFormatter.time(estimate.historicalMedianAt, timeZone: zone)
            XCTAssertEqual(guidance.range, priorRange)
            XCTAssertEqual(guidance.estimatedBestPrediction, priorBest)
            XCTAssertEqual(guidance.bestGuess, priorBest)
            XCTAssertEqual(normalizedDisplaySpaces(guidance.range), expectedRange)
            XCTAssertEqual(normalizedDisplaySpaces(guidance.estimatedBestPrediction), expectedBest)
            let forecast = estimate.presentation(timeZone: zone)
            XCTAssertEqual(forecast.range, priorRange)
            XCTAssertEqual(forecast.bestGuess, priorBest)
        }
    }

    func testBestReopeningPredictionUsesReleasedV3ForecastWithoutPromotingActivityGuidance() throws {
        var calibration = reopeningCalibration
        calibration["version"] = "PIVOT-ONLINE-CALIBRATION-v3"
        let snapshot = try reopeningFixture(estimate: ["calibration": calibration,
            "historicalMedianAt": "2026-10-13T18:17:00Z"])
        let guidance = reopeningGuidance(snapshot)
        XCTAssertEqual(normalizedDisplaySpaces(guidance.estimatedBestPrediction), "2:17 PM")
        XCTAssertEqual(normalizedDisplaySpaces(guidance.bestPredictionLabel), "Best prediction · 2:17 PM (estimate)")
        XCTAssertNil(guidance.bestGuess)
        let target = try XCTUnwrap(PIVOTLiveActivityTargetBuilder.makeTarget(selectedPark: .magicKingdom,
            snapshot: snapshot, featuredRide: snapshot.rides[0]))
        XCTAssertNil(target.state.bestGuess)
        XCTAssertNotNil(target.state.windowStart)
    }

    func testBestReopeningPredictionWithholdsUnavailableAndUnverifiedTimes() throws {
        let supported = try reopeningFixture(estimate: ["calibration": reopeningCalibration])
        var unavailable = [
            reopeningGuidance(supported, failed: true),
            reopeningGuidance(supported, at: supported.fetchedAt.addingTimeInterval(901)),
            reopeningGuidance(try reopeningFixture(ride: ["estimate": NSNull()])),
            reopeningGuidance(try reopeningFixture(snapshot: ["parkActive": false])),
            reopeningGuidance(try reopeningFixture(snapshot: ["feedHealthy": false])),
            reopeningGuidance(try reopeningFixture(ride: ["status": "STALE"])),
            reopeningGuidance(try reopeningFixture(lightning: [:]))
        ]
        let changes: [[String: Any]] = [
            ["sameRideSampleSize": 3], ["startQuality": "unknown"], ["closureSignal": "first-seen"],
            ["historicalMedianAt": "2026-10-13T19:00:00Z"],
            ["issuedAt": "2026-10-14T18:00:00Z"],
            ["reliability": ["status": "UNCERTAIN", "showRange": false, "showBestGuess": false, "reason": "Unavailable"]],
            ["reliability": ["status": "HISTORICAL_RANGE", "showRange": true, "showBestGuess": false, "reason": "Range only"]],
            ["windowStart": "2026-10-13T17:10:00Z", "historicalMedianAt": "2026-10-13T17:15:00Z",
             "windowEnd": "2026-10-13T17:30:00Z", "issuedAt": "2026-10-13T17:00:00Z"]
        ]
        for change in changes {
            var estimate: [String: Any] = ["calibration": reopeningCalibration]
            estimate.merge(change) { _, new in new }
            unavailable.append(reopeningGuidance(try reopeningFixture(estimate: estimate)))
        }
        for result in unavailable {
            XCTAssertNil(result.bestGuess)
            XCTAssertNil(result.estimatedBestPrediction)
            XCTAssertEqual(result.bestPredictionLabel, "Best prediction unavailable")
            XCTAssertFalse(result.bestPredictionHasPassed)
        }
    }

    func testExpiredReopeningWindowCannotRemainUpcomingBetweenRefreshes() throws {
        let snapshot = try reopeningFixture()
        let now = try XCTUnwrap(snapshot.rides[0].estimate).windowEnd.addingTimeInterval(1)
        // Keep the status observation current while retaining the issued window.
        let data = try JSONEncoder().encode(snapshot)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["fetchedAt"] = now.timeIntervalSinceReferenceDate
        var provider = try XCTUnwrap(json["themeParksWiki"] as? [String: Any])
        provider["fetchedAt"] = now.timeIntervalSinceReferenceDate
        json["themeParksWiki"] = provider
        let current = try JSONDecoder().decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        let result = reopeningGuidance(current, at: now)
        XCTAssertEqual(result.headline, "Window ended · waiting for a fresh ride update")
        XCTAssertNil(result.bestGuess)
        XCTAssertNil(result.range)
    }

    func testFailedExpiredAndFutureDataWithholdReopeningGuidance() throws {
        let snapshot = try reopeningFixture()
        XCTAssertNil(reopeningGuidance(snapshot, failed: true).range)
        XCTAssertNil(reopeningGuidance(snapshot, at: snapshot.fetchedAt.addingTimeInterval(16 * 60)).range)
        XCTAssertNil(reopeningGuidance(try reopeningFixture(estimate: ["issuedAt": "2026-10-14T18:00:00Z"])).range)
        XCTAssertNil(reopeningGuidance(try reopeningFixture(estimate: ["windowStart": "2026-10-14T18:00:00Z"])).range)
    }

    func testOctober17FigmentRevisionWaitsForSameEpisodeObservation() throws {
        let base = try reopeningFixture()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(base)) as? [String: Any])
        let now = Self.isoDate("2026-10-17T20:45:15.564Z")
        let beforeEnd = Self.isoDate("2026-10-17T20:40:00.000Z")
        let anchor = Self.isoDate("2026-10-17T18:40:47.924Z")
        json["fetchedAt"] = beforeEnd.timeIntervalSinceReferenceDate
        var provider = try XCTUnwrap(json["themeParksWiki"] as? [String: Any])
        provider["fetchedAt"] = beforeEnd.timeIntervalSinceReferenceDate
        json["themeParksWiki"] = provider
        var rides = try XCTUnwrap(json["rides"] as? [[String: Any]])
        var estimate = try XCTUnwrap(rides[0]["estimate"] as? [String: Any])
        for (key, value) in ["issuedAt": "2026-10-17T19:54:46.625Z", "windowStart": "2026-10-17T19:54:46.625Z",
                             "historicalMedianAt": "2026-10-17T20:09:46.625Z", "windowEnd": "2026-10-17T20:44:46.625Z"] {
            estimate[key] = Self.isoDate(value).timeIntervalSinceReferenceDate
        }
        estimate["episodeAnchorAt"] = anchor.timeIntervalSinceReferenceDate
        estimate["revision"] = 1
        estimate["revisionReason"] = "WINDOW_MISSED"
        rides[0]["estimate"] = estimate
        rides[0]["statusObservedAt"] = beforeEnd.timeIntervalSinceReferenceDate
        rides[0]["statusEpisodeAnchorAt"] = anchor.timeIntervalSinceReferenceDate
        func result() throws -> ReopeningGuidance {
            json["rides"] = rides
            let snapshot = try JSONDecoder().decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
            return reopeningGuidance(snapshot, at: now)
        }
        // The saved park fetch is 315 seconds old. A local redraw cannot
        // turn that into an observation of the end of the window.
        XCTAssertEqual(try result().headline, "Current status unavailable")
        json["fetchedAt"] = now.timeIntervalSinceReferenceDate
        provider["fetchedAt"] = now.timeIntervalSinceReferenceDate
        json["themeParksWiki"] = provider
        XCTAssertEqual(try result().headline, "Current ride status unavailable")
        rides[0]["statusObservedAt"] = now.timeIntervalSinceReferenceDate
        XCTAssertEqual(try result().headline, "Still down on the latest source update")
        XCTAssertTrue(try result().detail.contains("Result pending"))
        rides[0]["statusEpisodeAnchorAt"] = now.timeIntervalSinceReferenceDate
        XCTAssertEqual(try result().headline, "Window ended · waiting for a fresh ride update")
    }

    func testActiveAndUnobservedLightningCannotPromiseAReopening() throws {
        let active = try reopeningFixture(lightning: [:])
        XCTAssertEqual(reopeningGuidance(active).headline, "Weather timing uncertain")
        let cases: [[String: Any]] = [ ["status": "UNAVAILABLE"], ["completeFrames30Minutes": 0],
            ["sourceUpdatedAt": "2026-10-13T16:00:00Z"], ["checkedAt": "2026-10-14T18:00:00Z"], ["sourceKind": "GLM"] ]
        for override in cases {
            let result = reopeningGuidance(try reopeningFixture(lightning: override))
            XCTAssertEqual(result.headline, "Weather timing unavailable")
            XCTAssertNil(result.range)
        }
    }

    func testMappedClearanceNeedsCurrentSupportedRestartEvidence() throws {
        let clear: [String: Any] = ["clearanceState": "VERIFIED"]
        XCTAssertNil(reopeningGuidance(try reopeningFixture(lightning: clear)).range, "Legacy weather clocks are conditional, not reopening estimates")
        let reliability: [String: Any] = ["status": "HISTORICAL_RANGE", "showRange": true, "showBestGuess": false, "reason": "Observed restarts"]
        let supported = try reopeningFixture(estimate: ["reliability": reliability], lightning: clear)
        XCTAssertNotNil(reopeningGuidance(supported).range)
        XCTAssertNil(reopeningGuidance(supported).bestGuess)
        let changedStorm = try reopeningFixture(estimate: ["reliability": reliability], lightning: ["clearanceState": "VERIFIED", "clearanceAt": "2026-10-13T17:50:00Z"])
        XCTAssertNil(reopeningGuidance(changedStorm).range)
        let fewRestarts = try reopeningFixture(estimate: ["reliability": reliability, "weatherRestartLagSampleSize": 1], lightning: clear)
        XCTAssertNil(reopeningGuidance(fewRestarts).range)
    }

    func testLiveActivityRetainsRangeWithoutUnsupportedPointAndMarksItsContract() throws {
        let snapshot = try reopeningFixture()
        let target = try XCTUnwrap(PIVOTLiveActivityTargetBuilder.makeTarget(selectedPark: .magicKingdom,
            snapshot: snapshot, featuredRide: snapshot.rides[0]))
        XCTAssertNotNil(target.state.windowStart)
        XCTAssertNil(target.state.bestGuess)
        XCTAssertEqual(target.state.guidanceVersion, 1)
        let saved = try JSONDecoder().decode(PIVOTLiveActivityAttributes.ContentState.self, from: JSONEncoder().encode(target.state))
        XCTAssertEqual(saved.guidanceVersion, 1)
        let ending = try reopeningFixture(estimate: ["windowStart": "2026-10-13T18:01:00Z",
            "historicalMedianAt": "2026-10-13T18:03:00Z", "windowEnd": "2026-10-13T18:05:00Z"])
        let endingTarget = try XCTUnwrap(PIVOTLiveActivityTargetBuilder.makeTarget(selectedPark: .magicKingdom,
            snapshot: ending, featuredRide: ending.rides[0]))
        XCTAssertEqual(endingTarget.staleDate, ending.rides[0].estimate?.windowEnd,
                       "ActivityKit must expire the window without waiting for another push or view redraw")
    }

    private static let productionV6SnapshotJSON = #"""
    {
      "parkId": 6,
      "park": {
        "name": "Magic Kingdom Park",
        "destination": "Walt Disney World",
        "operator": "Disney",
        "country": "United States",
        "timezone": "America/New_York"
      },
      "parkActive": true,
      "feedHealthy": true,
      "fetchedAt": "2026-08-03T01:57:39.613Z",
      "sourceUpdatedAt": "2026-08-03T01:55:23.000Z",
      "sourceUpdatedAtByProvider": {
        "queueTimes": "2026-08-03T01:55:23.000Z",
        "themeParksWiki": "2026-08-03T01:56:14.012Z"
      },
      "cacheAgeSeconds": 136,
      "rides": [{
        "id": 126,
        "name": "Space Mountain",
        "land": "Tomorrowland",
        "status": "DOWN",
        "isOpen": false,
        "waitTime": null,
        "lastUpdated": "2026-08-03T01:55:23.000Z",
        "downSince": "2026-08-03T01:45:16.000Z",
        "elapsedDownMinutes": 12,
        "minimumDownMinutes": null,
        "estimate": {
          "modelVersion": "PIVOT Ride Recovery v6",
          "estimateKind": "OPERATIONAL",
          "windowStart": "2026-08-03T02:00:00.000Z",
          "historicalMedianAt": "2026-08-03T02:25:00.000Z",
          "windowEnd": "2026-08-03T03:25:00.000Z",
          "evidenceStrength": "Moderate",
          "sampleSize": 28,
          "effectiveSampleSize": 15.2,
          "distinctDayCount": 3,
          "recentSampleSize": 28,
          "distinctRideCount": 46,
          "distinctParkCount": 8,
          "censoredSampleSize": 74,
          "sameRideSampleSize": 4,
          "sameRideCensoredSampleSize": 1,
          "basis": "same-ride blend",
          "intervalCoverage": "hierarchical conditional range with source uncertainty",
          "method": "empirical-Bayes conditional ride recovery",
          "priorVersion": "PIVOT-FL-COLDSTART-2026-08-01",
          "startQuality": "observed",
          "closureSignal": "confirmed",
          "priorTrainedThrough": null,
          "survivalEstimator": "weighted Kaplan-Meier with empirical-Bayes prior",
          "calibration": {
            "version": "PIVOT-ONLINE-CALIBRATION-v1",
            "basis": "same-ride residuals",
            "sampleSize": 8,
            "effectiveSampleSize": 7.5,
            "distinctRideCount": 1,
            "distinctParkCount": 1,
            "historicalCoverage": 0.75,
            "medianAdjustmentMinutes": 5,
            "intervalPaddingMinutes": 10,
            "trainedThrough": "2026-08-02T23:20:23.000Z"
          },
          "historyProvenance": {
            "trainedThrough": "2026-08-02T23:20:23.000Z",
            "confirmedTransitionCount": 18,
            "forecastLifecycleCount": 84,
            "activeCensoredCount": 3,
            "legacyCount": 0
          },
          "historicalPrior": {
            "version": null,
            "trainedThrough": null,
            "basis": "none",
            "sourceName": null,
            "sourceReference": null,
            "license": null,
            "sampleSize": 0,
            "distinctDayCount": 0,
            "firstObserved": null,
            "lastObserved": null,
            "continuity": null,
            "continuityWeight": null,
            "intervalUncertaintyMinutes": 0.5
          },
          "aggregateReliabilityPrior": {
            "applied": true,
            "role": "aggregate-cold-start-only",
            "provenance": {
              "version": "ROPE-DROP-AGGREGATE-2026-08-03",
              "publisher": "Rope Drop News",
              "sourceUrl": "https://ropedropnews.com/reliability.csv",
              "reliabilityPageUrl": "https://ropedropnews.com/reliability",
              "documentationUrl": "https://github.com/RopeDropNews/theme-park-open-data",
              "repositoryCommit": "7ba382fb4e63f06e9be0446757ab7ee9e4117c88",
              "sourceSha256": "fixture",
              "license": "Creative Commons Attribution 4.0 International (CC BY 4.0)",
              "licenseUrl": "https://creativecommons.org/licenses/by/4.0/",
              "attribution": "Data from Rope Drop News, CC BY 4.0",
              "sourceFreshAsOf": "2026-08-02T23:06:29Z",
              "retrievedAt": "2026-08-02T23:41:11Z",
              "availableFrom": "2026-08-03T00:24:00Z",
              "documentedRollingWindowDays": 90,
              "role": "aggregate-cold-start-only",
              "eventLevelGroundTruth": false
            },
            "meanOutageMinutes": 32,
            "aggregateOutageCount": 52,
            "operatingDays": 53,
            "availabilityPercent": 96.5,
            "timeScale": 0.9125,
            "totalWeight": 0.175,
            "pointCount": 14,
            "matchKind": "normalized-exact",
            "sourceRideName": "Space Mountain",
            "exposure": "INDOOR",
            "eventLevel": false,
            "evidenceCount": 0,
            "evidenceAccounting": {
              "countsAsObservedOutage": false,
              "sampleSizeContribution": 0,
              "distinctDayCountContribution": 0,
              "distinctRideCountContribution": 0,
              "recentSampleSizeContribution": 0
            }
          },
          "weatherClearanceAt": null,
          "weatherRestartLagSampleSize": null,
          "weatherClosureSampleSize": null,
          "issuedAt": "2026-08-03T01:47:13.379Z",
          "anchorAt": "2026-08-03T01:47:13.379Z",
          "episodeAnchorAt": "2026-08-03T01:45:16.000Z",
          "forecastPhase": "IN_WINDOW",
          "lateMinutes": 0,
          "revision": 0,
          "revisionReason": "INITIAL",
          "lockedForOutage": true
        },
        "estimateReason": null,
        "delayType": "RIDE",
        "delayEvidence": null,
        "weatherExposure": "INDOOR",
        "radarEligible": true,
        "radarCategory": "RIDE",
        "reopenPending": false,
        "trend": [35, 45, 50],
        "themeParksWikiStatus": {
          "entityId": "fixture-entity",
          "entityName": "Space Mountain",
          "status": "DOWN",
          "sourceUpdatedAt": "2026-08-03T01:56:14.012Z",
          "matchedBy": "NORMALIZED_EXACT",
          "sourceAgeSeconds": 85
        },
        "statusAgreement": "AGREES",
        "statusProvenance": "QUEUE_TIMES_CONFIRMED_BY_THEMEPARKS_WIKI",
        "statusComparisonReason": "AGREEMENT",
        "scheduledReason": null
      }],
      "metrics": {
        "openCount": 0,
        "downCount": 1,
        "scheduledCount": 0,
        "averageWait": null,
        "reportingCount": 1
      },
      "source": {
        "name": "Queue-Times.com",
        "url": "https://queue-times.com/",
        "updateCadenceMinutes": 5
      },
      "themeParksWiki": {
        "available": true,
        "cacheStale": false,
        "fetchedAt": "2026-08-03T01:57:39.613Z",
        "sourceUpdatedAt": "2026-08-03T01:56:14.012Z",
        "cacheAgeSeconds": 85,
        "cacheHit": true,
        "matchedRideCount": 1,
        "unmatchedRides": [],
        "warning": null,
        "role": "SUPPLEMENTARY_STATUS",
        "statusSemantics": "RAW_PROVIDER_STATUS",
        "usedForWaitTimes": false,
        "usedForOperationalEligibility": true,
        "usedForOperationalTraining": false,
        "source": {
          "name": "ThemeParks.wiki",
          "label": "Powered by ThemeParks.wiki",
          "url": "https://www.themeparks.wiki/",
          "termsUrl": "https://www.themeparks.wiki/terms",
          "updateCadenceMinutes": 5
        }
      },
      "weather": {
        "location": {
          "parkId": 6,
          "parkName": "Magic Kingdom Park",
          "latitude": 28.4177,
          "longitude": -81.5812
        },
        "fetchedAt": "2026-08-03T01:57:39.613Z",
        "condition": "Partly Cloudy",
        "temperatureF": 84,
        "windMph": 8,
        "precipitationChance": 20,
        "observedThunderstorm": false,
        "forecastThunderstorm": false,
        "forecastThunderstormUntil": null,
        "convectiveAlertLevel": null,
        "activeAlerts": [],
        "nws": {
          "status": "LIVE",
          "observedAt": "2026-08-03T01:50:00.000Z",
          "forecastUpdatedAt": "2026-08-03T01:45:00.000Z",
          "alertsCheckedAt": "2026-08-03T01:57:39.613Z",
          "observationStatus": "LIVE",
          "forecastStatus": "LIVE",
          "alertsStatus": "LIVE",
          "stationName": "KMCO",
          "url": "https://weather.gov/"
        },
        "lightning": {
          "status": "LIVE",
          "checkedAt": "2026-08-03T01:57:39.613Z",
          "densityDetectedAt": [],
          "parkCoordinateDensityDetectedAt": [],
          "lastDensityDetectedAt": null,
          "nearestPositiveSampleMiles": null,
          "sampleRadiusMiles": 6.5,
          "periodsDetected30Minutes": 0,
          "maximumStrikeDensity": null,
          "coverageMinutes": 30,
          "sourceUpdatedAt": "2026-08-03T01:45:00.000Z",
          "url": "https://nowcoast.noaa.gov/"
        }
      }
    }
    """#

    private static func isoDate(_ value: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)!
    }

    private func makeEstimate(
        phase: ForecastPhase,
        estimateKind: String = "OPERATIONAL",
        revision: Int = 0,
        revisionReason: String = "INITIAL"
    ) -> ReopeningEstimate {
        ReopeningEstimate(
            modelVersion: "PIVOT Ride Recovery v6",
            estimateKind: estimateKind,
            windowStart: start,
            historicalMedianAt: best,
            windowEnd: end,
            evidenceStrength: "Moderate",
            sampleSize: 12,
            effectiveSampleSize: 8.4,
            distinctDayCount: 5,
            recentSampleSize: 8,
            distinctRideCount: 3,
            distinctParkCount: 1,
            censoredSampleSize: 1,
            sameRideSampleSize: 4,
            sameRideCensoredSampleSize: 1,
            basis: "same-ride blend",
            intervalCoverage: "hierarchical conditional range with source uncertainty",
            method: "empirical-Bayes conditional ride recovery",
            priorVersion: "test",
            startQuality: "observed",
            closureSignal: "confirmed",
            priorTrainedThrough: nil,
            survivalEstimator: "weighted Kaplan-Meier with empirical-Bayes prior",
            calibration: nil,
            historyProvenance: nil,
            historicalPrior: nil,
            aggregateReliabilityPrior: nil,
            weatherClearanceEarliestAt: nil,
            weatherClearanceAt: nil,
            weatherClearanceVerifiedAt: nil,
            radarProjectedClearAt: nil,
            radarTrend: nil,
            weatherRestartLagSampleSize: nil,
            weatherClosureSampleSize: nil,
            issuedAt: start.addingTimeInterval(-600),
            anchorAt: start.addingTimeInterval(-600),
            episodeAnchorAt: start.addingTimeInterval(-1_200),
            forecastPhase: phase,
            lateMinutes: phase == .pastWindow ? 12 : 0,
            revision: revision,
            revisionReason: revisionReason,
            lockedForOutage: true
        )
    }

    private func makeDelayEvidence(
        weatherOriginSignal: String? = "LIGHTNING",
        closureTimingMatched: Bool = true,
        closureWaveUnknownRideCount: Int? = 0,
        clearanceState: String? = "ACTIVE"
    ) -> DelayEvidence {
        DelayEvidence(
            label: "Selected-park weather delay",
            phase: "ACTIVE",
            weatherOriginSignal: weatherOriginSignal,
            weatherOriginAt: start,
            closureTimingMatched: closureTimingMatched,
            correlatedClosureCount: 4,
            minimumCorrelatedClosures: 2,
            closureWaveExposedRideCount: 3,
            closureWaveRecentClosureCount: 2,
            closureWaveOpenRideCount: 1,
            closureWaveUnknownRideCount: closureWaveUnknownRideCount,
            closureWaveIgnoredOpenOutliers: 1,
            matchedLightningAt: weatherOriginSignal == "LIGHTNING" ? start : nil,
            lastLightningDensityAt: weatherOriginSignal == "LIGHTNING" ? start : nil,
            nearestPositiveSampleMiles: weatherOriginSignal == "LIGHTNING" ? 2 : nil,
            lightningPeriods30Minutes: weatherOriginSignal == "LIGHTNING" ? 2 : 0,
            observedThunderstorm: true,
            forecastThunderstorm: true,
            convectiveAlertLevel: nil,
            clearanceAt: weatherOriginSignal == "LIGHTNING" ? start.addingTimeInterval(30 * 60) : nil,
            clearanceVerifiedAt: nil,
            clearanceState: clearanceState,
            clearMinutes: 0,
            requiredClearMinutes: 30,
            radarTrend: "EXITING",
            radarReflectivityDbz: 28,
            radarProjectedClearAt: start.addingTimeInterval(10 * 60)
        )
    }

    @MainActor
    func testCrowdBrowsingDoesNotChangeSelectionAndFailureKeepsDataUnavailable() async throws {
        let suite = "crowd-browse-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(6, forKey: "pivot.selectedPark")
        let now = Date()
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(makeSnapshot(sourceOffset: now.timeIntervalSince(start), ride: makeRide(status: .open)))) as? [String: Any])
        json["parkId"] = 5
        let payload = try JSONSerialization.data(withJSONObject: json)
        AuditURLProtocol.response = { request in
            XCTAssertTrue(request.url?.query?.contains("park=5") == true)
            return payload
        }
        defer { AuditURLProtocol.response = nil }
        let store = DashboardStore(apiClient: hhnTestClient(), defaults: defaults)
        await store.refreshCrowd(for: .epcot)
        XCTAssertEqual(store.selectedPark, .magicKingdom)
        XCTAssertEqual(defaults.integer(forKey: "pivot.selectedPark"), 6)
        XCTAssertEqual(store.crowdSnapshot(for: .epcot)?.parkId, 5)
        XCTAssertFalse(store.crowdRefreshFailed(for: .epcot))
        AuditURLProtocol.response = { _ in throw URLError(.notConnectedToInternet) }
        await store.refreshCrowd(for: .epcot)
        XCTAssertTrue(store.crowdRefreshFailed(for: .epcot))
        XCTAssertEqual(store.crowdSnapshot(for: .epcot)?.parkId, 5)
        XCTAssertFalse(store.crowdLoading.contains(5))
        store.selectPark(nil)
        XCTAssertNil(store.selectedPark)
        XCTAssertEqual(store.crowdSnapshot(for: .epcot)?.parkId, 5)
    }

    func testWaitLearningRecordsOnlyHealthyValidWaitsWithoutPollInflation() throws {
        let now = start.addingTimeInterval(300)
        let rides = (1...6).map { makeRide(id: $0, status: .open, waitTime: $0 * 10) }
        var observation = makeSnapshot(sourceOffset: 300, ride: rides[0])
        let helper = NativeWaitForecastTests()
        observation.parkHours = helper.hours(open: "2026-04-04T13:00:00Z", close: "2026-04-05T01:00:00Z", at: now)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(observation)) as? [String: Any])
        json["rides"] = try JSONSerialization.jsonObject(with: encoder.encode(rides))
        func decode() throws -> LiveParkSnapshot { try PivotAPIClient.makeDecoder().decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: json)) }
        observation = try decode()
        var history = WaitLearningHistory()
        XCTAssertTrue(history.record(observation, now: now))
        XCTAssertFalse(history.record(observation, now: now), "Repeated polls have one vote per quarter-hour")
        XCTAssertEqual(history.bins.count, 6)
        XCTAssertEqual(history.liveCrowd(park: .magicKingdom, snapshot: observation, failed: false, now: now)?.typicalWait, 35)
        XCTAssertNil(history.liveCrowd(park: .magicKingdom, snapshot: observation, failed: true, now: now))
        XCTAssertNil(history.liveCrowd(park: .magicKingdom, snapshot: observation, failed: false, now: now.addingTimeInterval(900)))
        for (field, value) in [("feedHealthy", false), ("parkActive", false)] {
            json[field] = value
            var empty = WaitLearningHistory()
            XCTAssertFalse(empty.record(try decode(), now: now))
            XCTAssertNil(empty.liveCrowd(park: .magicKingdom, snapshot: try decode(), failed: false, now: now))
            json[field] = true
        }
        for day in ["2026-04-03", "2026-04-02", "2026-04-01"] {
            for id in 1...6 {
                let bin = WaitLearningBin(parkID: 6, rideID: id, day: day, weekday: 7, hour: 12,
                    quarters: [0: Double(id * 5)], lastSeen: start.addingTimeInterval(-86400))
                history.bins["6:\(id):\(day):12"] = bin
                history.eligibleCounts["6:\(day):12"] = 6
            }
        }
        let adjusted = history.forecast(rideID: 1, park: .magicKingdom, hours: observation.parkHours,
            snapshot: observation, failed: false, now: now)
        XCTAssertEqual(adjusted.first?.minutes, 10, "Twice normal park waits scales the baseline")
        XCTAssertEqual(adjusted.first?.crowdAdjusted, true)
        let saved = history.forecast(rideID: 1, park: .magicKingdom, hours: observation.parkHours,
            snapshot: observation, failed: true, now: now)
        XCTAssertEqual(saved.first?.minutes, 5)
        XCTAssertEqual(saved.first?.crowdAdjusted, false, "Failed data never supplies the crowd adjustment")
        var rows = try XCTUnwrap(json["rides"] as? [[String: Any]])
        rows[0]["lastUpdated"] = ISO8601DateFormatter().string(from: now.addingTimeInterval(121))
        rows[1]["waitTime"] = NSNull()
        rows[2]["status"] = "DOWN"; rows[2]["isOpen"] = false
        json["rides"] = rows
        json["fetchedAt"] = ISO8601DateFormatter().string(from: now.addingTimeInterval(120))
        rows[0]["lastUpdated"] = ISO8601DateFormatter().string(from: now.addingTimeInterval(220))
        json["rides"] = rows
        XCTAssertNil(WaitLearningHistory.currentWaits(try decode(), now: now)[1], "Fetch clock skew must not extend permitted source skew")
        json["fetchedAt"] = ISO8601DateFormatter().string(from: now)
        rows[0]["lastUpdated"] = ISO8601DateFormatter().string(from: now.addingTimeInterval(121))
        json["rides"] = rows
        var invalid = WaitLearningHistory()
        XCTAssertTrue(invalid.record(try decode(), now: now))
        XCTAssertEqual(invalid.bins.count, 3)
        XCTAssertNil(invalid.liveCrowd(park: .magicKingdom, snapshot: try decode(), failed: false, now: now))
        XCTAssertNil(invalid.dailyCrowd(park: .magicKingdom, date: now, now: now))
    }

    func testWaitLearningRejectsConflictingDuplicateAndFutureSamples() throws {
        let now = start.addingTimeInterval(300)
        var ride = makeRide(status: .open)
        ride.waitHistory = [WaitHistorySample(observedAt: start, waitTime: 10), WaitHistorySample(observedAt: start, waitTime: 60),
            WaitHistorySample(observedAt: now.addingTimeInterval(1), waitTime: 0)]
        var observation = makeSnapshot(sourceOffset: 300, ride: ride)
        observation.parkHours = NativeWaitForecastTests().hours(open: "2026-04-04T13:00:00Z", close: "2026-04-05T01:00:00Z", at: now)
        var history = WaitLearningHistory()
        XCTAssertTrue(history.record(observation, now: now))
        XCTAssertEqual(history.bins.values.first?.mean, 35, "Only the valid current snapshot observation survives")
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(observation)) as? [String: Any])
        json["rides"] = try JSONSerialization.jsonObject(with: encoder.encode([ride, ride]))
        let duplicate = try PivotAPIClient.makeDecoder().decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        var empty = WaitLearningHistory()
        XCTAssertFalse(empty.record(duplicate, now: now))
        XCTAssertTrue(WaitLearningHistory.currentWaits(duplicate).isEmpty)
    }

    private func makeRide(
        id: Int = 126,
        name: String = "Space Mountain",
        land: String = "Tomorrowland",
        status: RideStatus,
        waitTime: Int? = 35,
        reopenPending: Bool = false,
        radarEligible: Bool = true,
        downSince: Date? = nil,
        elapsedDownMinutes: Int? = nil,
        minimumDownMinutes: Int? = nil,
        trend: [Int] = [30, 35, 40],
        statusAgreement: String? = nil,
        statusComparisonReason: String? = nil,
        scheduledReason: String? = nil,
        scheduledClosure: ScheduledClosure? = nil,
        operatingWindow: AttractionOperatingWindow? = nil,
        estimateKind: String = "OPERATIONAL",
        delayType: String? = nil,
        delayEvidence: DelayEvidence? = nil,
        weatherExposure: String = "INDOOR",
        forecastRevision: Int = 0,
        forecastRevisionReason: String = "INITIAL",
        location: AttractionLocation? = nil,
        themeParksWikiStatus: ThemeParksWikiRideStatus? = nil
    ) -> LiveRide {
        LiveRide(
            id: id,
            name: name,
            land: land,
            status: status,
            isOpen: status == .open,
            waitTime: status == .open ? waitTime : nil,
            lastUpdated: start,
            downSince: status == .down ? downSince : nil,
            elapsedDownMinutes: elapsedDownMinutes,
            minimumDownMinutes: minimumDownMinutes,
            estimate: status == .down
                ? makeEstimate(
                    phase: .upcoming,
                    estimateKind: estimateKind,
                    revision: forecastRevision,
                    revisionReason: forecastRevisionReason
                )
                : nil,
            estimateReason: nil,
            delayType: delayType ?? (status == .down ? "RIDE" : nil),
            delayEvidence: delayEvidence,
            weatherExposure: weatherExposure,
            radarEligible: radarEligible,
            radarCategory: "RIDE",
            reopenPending: reopenPending,
            trend: trend,
            location: location,
            themeParksWikiStatus: themeParksWikiStatus,
            waitTimeSource: status == .open ? "THEMEPARKS_WIKI" : nil,
            scheduledClosure: scheduledClosure,
            statusAgreement: statusAgreement,
            statusProvenance: nil,
            statusComparisonReason: statusComparisonReason,
            scheduledReason: scheduledReason,
            operatingWindow: operatingWindow
        )
    }

    private func makeThemeParksWikiSummary(
        available: Bool = true,
        cacheStale: Bool = false,
        fetchedAt: Date? = nil,
        hasFetchedAt: Bool = true,
        usedForWaitTimes: Bool = true
    ) -> ThemeParksWikiSummary {
        ThemeParksWikiSummary(
            available: available,
            cacheStale: cacheStale,
            fetchedAt: hasFetchedAt ? (fetchedAt ?? start) : nil,
            sourceUpdatedAt: start.addingTimeInterval(-3600),
            cacheAgeSeconds: 0,
            cacheHit: false,
            matchedRideCount: 1,
            unmatchedRides: [],
            showCount: nil,
            showsWithUpcomingTimes: nil,
            showSourceUpdatedAt: nil,
            warning: nil,
            role: "PRIMARY",
            statusSemantics: "Current provider status",
            usedForWaitTimes: usedForWaitTimes,
            usedForOperationalEligibility: true,
            usedForOperationalTraining: false,
            source: makeThemeParksWikiAttribution()
        )
    }

    private func makeThemeParksWikiAttribution() -> ThemeParksWikiAttribution {
        ThemeParksWikiAttribution(name: "ThemeParks.wiki", label: "ThemeParks.wiki", url: "https://www.themeparks.wiki/", termsUrl: "https://www.themeparks.wiki/", updateCadenceMinutes: 5)
    }

    private func makeParkHours(
        park: FloridaPark = .magicKingdom,
        date: String = "2026-09-30",
        fetchedAt: Date? = nil,
        stale: Bool = false
    ) -> ParkHoursSnapshot {
        ParkHoursSnapshot(
            parkId: park.rawValue,
            parkName: park.name,
            timezone: park.timeZoneIdentifier,
            date: date,
            fetchedAt: fetchedAt ?? start,
            sourceUpdatedAt: nil,
            cacheAgeSeconds: 0,
            cacheHit: true,
            stale: stale,
            warning: nil,
            regular: nil,
            earlyEntry: nil,
            source: makeThemeParksWikiAttribution()
        )
    }

    private func makeSnapshot(
        sourceOffset: TimeInterval,
        waitStatusSourceOffset: TimeInterval? = nil,
        feedHealthy: Bool = true,
        parkActive: Bool = true,
        themeParksWiki: ThemeParksWikiSummary? = nil,
        ride: LiveRide
    ) -> LiveParkSnapshot {
        let sourceDate = start.addingTimeInterval(sourceOffset)
        let waitStatusSourceDate = start.addingTimeInterval(waitStatusSourceOffset ?? sourceOffset)
        return LiveParkSnapshot(
            parkId: 6,
            park: ParkMetadata(
                name: "Magic Kingdom Park",
                destination: "Walt Disney World",
                operatorName: "Disney",
                country: "United States",
                timezone: "America/New_York"
            ),
            parkActive: parkActive,
            feedHealthy: feedHealthy,
            fetchedAt: sourceDate,
            sourceUpdatedAt: sourceDate,
            sourceUpdatedAtByProvider: ProviderSourceTimes(
                queueTimes: nil,
                themeParksWiki: waitStatusSourceDate
            ),
            cacheAgeSeconds: 0,
            rides: [ride],
            metrics: ParkMetrics(
                openCount: ride.status == .open ? 1 : 0,
                downCount: ride.status == .down ? 1 : 0,
                scheduledCount: ride.status == .scheduled ? 1 : 0,
                averageWait: ride.waitTime,
                reportingCount: 1
            ),
            source: SourceDetails(name: "ThemeParks.wiki", url: "https://www.themeparks.wiki/", updateCadenceMinutes: 5),
            themeParksWiki: themeParksWiki,
            weather: makeWeather(at: sourceDate)
        )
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

private final class AuditURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var response: ((URLRequest) throws -> Data)?
    nonisolated(unsafe) static var intercept: ((AuditURLProtocol) -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "audit.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    func finish(with data: Data) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func startLoading() {
        if let intercept = Self.intercept { intercept(self); return }
        do {
            guard let response = Self.response else { throw URLError(.badServerResponse) }
            let data = try response(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
