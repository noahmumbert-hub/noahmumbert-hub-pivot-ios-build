import Foundation

struct DashboardFeedHealth: Equatable, Sendable {
    let isLive: Bool
    let status: String
    let retainedGuidance: String?

    var badgeLabel: String {
        isLive ? "Live" : retainedGuidance != nil ? "Saved" : "Updating"
    }

    // A repeated status can be verified by a new provider poll. A local
    // redraw or failed refresh cannot restart the five-minute clock.
    static let maximumAge: TimeInterval = 300

    static func presentation(
        parkSelected: Bool,
        snapshot: LiveParkSnapshot?,
        isLoading: Bool,
        refreshFailed: Bool,
        at now: Date = Date()
    ) -> DashboardFeedHealth {
        guard parkSelected else {
            return Self(isLive: false, status: "Paused · choose a park", retainedGuidance: nil)
        }
        let retainedGuidance = snapshot == nil ? nil
            : "Saved wait times, ride status, and reopening guidance may have changed. Check current conditions before relying on them."
        // A previously healthy response cannot hide a later failed refresh.
        if refreshFailed {
            return Self(
                isLive: false,
                status: snapshot == nil ? "Refresh failed" : "Refresh failed · last update retained",
                retainedGuidance: retainedGuidance
            )
        }
        guard let snapshot else {
            return Self(isLive: false, status: isLoading ? "Refreshing" : "Waiting for live data", retainedGuidance: nil)
        }
        let fetchedAt = min(snapshot.fetchedAt, snapshot.themeParksWiki?.fetchedAt ?? snapshot.fetchedAt)
        let age = now.timeIntervalSince(fetchedAt)
        guard snapshot.feedHealthy, snapshot.themeParksWiki?.available != false,
              snapshot.themeParksWiki == nil || snapshot.themeParksWiki?.fetchedAt != nil,
              snapshot.cacheAgeSeconds < Int(maximumAge),
              (snapshot.themeParksWiki?.cacheAgeSeconds ?? 0) < Int(maximumAge),
              age.isFinite, age >= -120, age < maximumAge else {
            return Self(isLive: false, status: "Source too old to call live · last update retained", retainedGuidance: retainedGuidance)
        }
        let checked = ParkTimeFormatter.age(snapshot.fetchedAt, relativeTo: now)
        if snapshot.themeParksWiki?.cacheStale == true {
            return Self(isLive: false, status: "Saved snapshot · retrying · checked \(checked)", retainedGuidance: retainedGuidance)
        }
        return Self(isLive: true, status: "Live · auto 5s · checked \(checked)", retainedGuidance: nil)
    }
}

/// Search results always resolve the exact ride from the current park snapshot.
struct RideWaitPresentation: Equatable {
    static let downTitle = "Down"

    let title: String
    let waitMinutes: Int?
    let isCurrent: Bool

    // A missing or expired observation says nothing about whether a ride closed.
    func rowStatus(for status: RideStatus, parkActive: Bool) -> String? {
        guard waitMinutes == nil else { return nil }
        guard isCurrent else { return "Data unavailable" }
        if !parkActive { return "Closed" }
        switch status {
        case .down: return Self.downTitle
        case .scheduled, .parkInactive: return "Closed"
        case .open, .stale, .unknown: return "Data unavailable"
        }
    }

    static func resolve(rideID: Int, parkID: Int?, snapshot: LiveParkSnapshot?,
                        refreshFailed: Bool, at now: Date) -> Self {
        func unavailable() -> Self { Self(title: "Wait unavailable", waitMinutes: nil, isCurrent: false) }
        func stale() -> Self { Self(title: "Wait stale", waitMinutes: nil, isCurrent: false) }
        guard let parkID, let snapshot, snapshot.parkId == parkID, !refreshFailed,
              let ride = snapshot.rides.first(where: { $0.id == rideID && $0.radarEligible }) else {
            return unavailable()
        }
        let fetchedAt = min(snapshot.fetchedAt, snapshot.themeParksWiki?.fetchedAt ?? snapshot.fetchedAt)
        let snapshotAge = now.timeIntervalSince(fetchedAt)
        guard snapshotAge.isFinite, snapshotAge >= -120 else { return unavailable() }
        if snapshotAge >= DashboardFeedHealth.maximumAge || snapshot.themeParksWiki?.cacheStale == true ||
            (snapshot.themeParksWiki != nil && snapshot.themeParksWiki?.fetchedAt == nil) {
            return stale()
        }
        guard DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot,
            isLoading: false, refreshFailed: false, at: now).isLive else { return unavailable() }
        guard snapshot.parkActive else { return Self(title: "Park not active", waitMinutes: nil, isCurrent: true) }
        switch ride.status {
        case .open:
            guard !ride.reopenPending else { return Self(title: "Checking reopening", waitMinutes: nil, isCurrent: false) }
            if let provider = ride.themeParksWikiStatus, provider.status != "OPERATING" { return unavailable() }
            guard let observed = ride.themeParksWikiStatus?.sourceUpdatedAt ?? ride.lastUpdated else { return unavailable() }
            let age = now.timeIntervalSince(observed)
            guard age.isFinite, age >= -120 else { return unavailable() }
            // ThemeParks.wiki live responses contain current posted waits;
            // lastUpdated is the last value change, not a polling timestamp.
            // https://www.themeparks.wiki/api
            let confirmedByCurrentProvider: Bool
            if let provider = ride.themeParksWikiStatus,
               let summary = snapshot.themeParksWiki, let fetchedAt = summary.fetchedAt {
                let fetchAge = now.timeIntervalSince(fetchedAt)
                confirmedByCurrentProvider = provider.status == "OPERATING"
                    && summary.available && summary.usedForWaitTimes
                    && fetchAge.isFinite && fetchAge >= -120 && fetchAge < DashboardFeedHealth.maximumAge
            } else { confirmedByCurrentProvider = false }
            guard age < DashboardFeedHealth.maximumAge || confirmedByCurrentProvider else { return stale() }
            guard let wait = ride.waitTime else {
                return Self(title: "Open · wait not posted", waitMinutes: nil, isCurrent: true)
            }
            guard wait >= 0 else { return unavailable() }
            return Self(title: wait == 0 ? "0 min wait · walk-on" : "\(wait) min wait", waitMinutes: wait, isCurrent: true)
        case .down: return Self(title: downTitle, waitMinutes: nil, isCurrent: true)
        case .scheduled: return Self(title: "Not operating now", waitMinutes: nil, isCurrent: true)
        case .parkInactive: return Self(title: "Park not active", waitMinutes: nil, isCurrent: true)
        case .stale: return stale()
        case .unknown: return unavailable()
        }
    }
}

/// Source observations describe mapped activity, not the operator's reopening decision.
struct DashboardLightningHealth: Equatable, Sendable {
    let isCurrent: Bool
    let title: String
    static let maximumCheckAge: TimeInterval = 3 * 60
    static let maximumDensityAge: TimeInterval = 30 * 60

    static func presentation(lightning: LightningDetails, feedHealth: DashboardFeedHealth, at now: Date) -> Self {
        func fresh(_ date: Date?, maximumAge: TimeInterval) -> Bool {
            guard let date else { return false }
            let age = now.timeIntervalSince(date)
            return age.isFinite && age >= -120 && age < maximumAge
        }
        let glm = lightning.sourceKind == "GLM" ? lightning.glm : nil
        let observedAt = glm?.observedThrough ?? lightning.sourceUpdatedAt
        let hasCoverage = glm != nil
            ? glm?.status == "LIVE" && glm?.state != "UNKNOWN"
            : (lightning.completeFrames30Minutes ?? 0) > 0
        let current = feedHealth.isLive && lightning.status == "LIVE" && hasCoverage &&
            fresh(glm?.checkedAt ?? lightning.checkedAt, maximumAge: maximumCheckAge) &&
            fresh(observedAt, maximumAge: glm != nil ? 5 * 60 : maximumDensityAge)
        return Self(isCurrent: current, title: current ? "Mapped lightning observations"
            : observedAt == nil ? "Lightning observations unavailable" : "Saved lightning observations · current conditions unknown")
    }
}

struct DashboardClosureHealth {
    static func canAssertNoClosures(snapshot: LiveParkSnapshot?, feedHealth: DashboardFeedHealth) -> Bool {
        guard feedHealth.isLive, let snapshot, snapshot.parkActive else { return false }
        let rides = snapshot.rides.filter(\.radarEligible)
        return !rides.isEmpty && rides.allSatisfy {
            ($0.status == .open && !$0.reopenPending) || $0.status == .scheduled || $0.status == .parkInactive
        }
    }
}

extension ParkHoursSnapshot {
    func isCurrent(for park: FloridaPark, at now: Date = Date()) -> Bool {
        parkId == park.rawValue && date == Self.localDate(for: park, at: now)
    }

    static func localDate(for park: FloridaPark, at now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = park.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: now)
    }

    static func current(
        for park: FloridaPark,
        candidates: [ParkHoursSnapshot?],
        at now: Date = Date()
    ) -> ParkHoursSnapshot? {
        candidates.compactMap { $0 }
            .filter { $0.isCurrent(for: park, at: now) }
            .sorted {
                if $0.stale != $1.stale { return !$0.stale }
                return $0.fetchedAt > $1.fetchedAt
            }
            .first
    }
}

struct ForecastPresentation: Equatable, Sendable {
    let headline: String
    let range: String
    let bestGuess: String
    let detail: String
    let inline: String
}

/// The last value change and the last successful observation are different
/// clocks. A continued closure can be reconfirmed with an old value change.
enum RadarObservation {
    // Display only. A prior closure never enters today's down count or
    // the Live Activity selection while the row is missing.
    static func savedClosure(in snapshot: LiveParkSnapshot, pinned: Int?, at now: Date) -> LiveRide? {
        let rows = snapshot.rides.filter { ride in
            guard ride.status == .stale, ride.scheduledClosure == nil, ride.scheduledReason == nil,
                  let last = ride.lastVerifiedStatus, last.status == "CLOSED",
                  last.observedAt <= min(now, snapshot.fetchedAt) else { return false }
            return currentRide(ride, in: snapshot) != nil
        }
        return rows.first(where: { $0.id == pinned }) ?? rows.max {
            ($0.lastVerifiedStatus?.observedAt ?? .distantPast) < ($1.lastVerifiedStatus?.observedAt ?? .distantPast)
        }
    }

    static func currentRide(_ ride: LiveRide, in snapshot: LiveParkSnapshot) -> LiveRide? {
        let rows = snapshot.rides.filter { $0.id == ride.id }
        guard rows.count == 1, let row = rows.first, row.status == ride.status,
              row.radarEligible, row.providerEntityId == ride.providerEntityId else { return nil }
        return row
    }

    static func observedAt(_ ride: LiveRide, in snapshot: LiveParkSnapshot) -> Date? {
        guard !ride.reopenPending, ride.scheduledClosure == nil, ride.scheduledReason == nil,
              ride.statusObservedAt != nil || ride.lastVerifiedStatus == nil,
              ride.status == .down || ride.status == .open else { return nil }
        let fetched = min(snapshot.fetchedAt, snapshot.themeParksWiki?.fetchedAt ?? snapshot.fetchedAt)
        let observed = ride.statusObservedAt ?? fetched
        guard observed <= fetched else { return nil }
        if let provider = ride.themeParksWikiStatus {
            guard provider.sourceUpdatedAt <= observed,
                  ride.status == .down ? ["CLOSED", "DOWN"].contains(provider.status) : provider.status == "OPERATING" else { return nil }
            if let expected = ride.providerEntityId {
                guard !expected.isEmpty, provider.entityId == expected, provider.matchedBy == "ENTITY_ID" else { return nil }
            }
        } else if ride.providerEntityId != nil || snapshot.themeParksWiki != nil {
            return nil
        } else if ride.statusObservedAt == nil {
            // Legacy payload without an explicit provider observation.
            return ride.lastUpdated.flatMap { $0 <= fetched ? $0 : nil }
        }
        return observed
    }

    static func fresh(_ date: Date?, at now: Date) -> Bool {
        guard let date else { return false }
        let age = now.timeIntervalSince(date)
        return age >= 0 && age < DashboardFeedHealth.maximumAge
    }

    static func lastVerified(_ ride: LiveRide, in snapshot: LiveParkSnapshot,
                             at now: Date, timeZone: TimeZone) -> String {
        let status: String
        let at: Date
        if let observed = observedAt(ride, in: snapshot), observed <= now {
            status = ride.status == .open ? "Open" : RideWaitPresentation.downTitle
            at = observed
        } else if let saved = ride.lastVerifiedStatus, ["OPEN", "CLOSED"].contains(saved.status),
                  saved.observedAt <= now, saved.observedAt <= snapshot.fetchedAt {
            status = saved.status == "OPEN" ? "Open" : "Closed"
            at = saved.observedAt
        } else {
            return "No verified ride observation available."
        }
        return "Last verified · \(status) · \(ParkTimeFormatter.dateTime(at, timeZone: timeZone))"
    }
}

struct ClosedRideAdvice {
    let decision: String
    let alternative: String?
    var lastVerified: String? = nil

    static func presentation(ride: LiveRide, parkID: Int?, snapshot: LiveParkSnapshot?,
                             feedHealth: DashboardFeedHealth, refreshFailed: Bool,
                             at now: Date, timeZone: TimeZone) -> Self? {
        guard [.down, .scheduled, .stale].contains(ride.status) else { return nil }
        let unavailable = "Refresh before deciding. Current ride status is unavailable."
        guard let snapshot, snapshot.parkId == parkID,
              let observed = RadarObservation.currentRide(ride, in: snapshot) else {
            return Self(decision: unavailable, alternative: nil)
        }
        let last = observed.status == .scheduled ? nil
            : RadarObservation.lastVerified(observed, in: snapshot, at: now, timeZone: timeZone)
        guard feedHealth.isLive, !refreshFailed, snapshot.parkActive,
              DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot,
                isLoading: false, refreshFailed: refreshFailed, at: now).isLive else {
            return Self(decision: unavailable, alternative: nil, lastVerified: last)
        }

        let decision: String
        if observed.status == .scheduled {
            decision = "Check the operating schedule before returning."
        } else {
            let guidance = ReopeningGuidance.presentation(ride: observed, snapshot: snapshot,
                feedHealth: feedHealth, at: now, timeZone: timeZone)
            if guidance.range != nil, let estimate = observed.estimate {
                decision = now < estimate.windowStart
                    ? "Try another ride first and check again near the start of the estimated window. Reopening could be earlier or later."
                    : "If this is your priority, ask the entrance team before waiting nearby. The ride could stay down beyond the estimated window."
            } else {
                decision = "Check back for a verified open status before returning."
            }
        }

        return Self(decision: decision, alternative: nearby(ride: observed, snapshot: snapshot, now: now),
                    lastVerified: last)
    }

    // Never substitute a queue by name, use an unposted wait as zero, or
    // recommend a ride across the park just because its line is shorter.
    private static func nearby(ride: LiveRide, snapshot: LiveParkSnapshot, now: Date) -> String {
        let none = "No nearby ride has a verified live wait."
        guard let origin = ride.location, snapshot.themeParksWiki?.usedForWaitTimes == true else { return none }
        var best: (ride: LiveRide, miles: Double, wait: Int)?
        for option in snapshot.rides {
            guard option.id != ride.id, option.radarEligible, option.radarCategory == "RIDE",
                  option.isOpen, option.status == .open, !option.reopenPending,
                  option.weatherHoldActive != true, option.operatingWindow == nil,
                  !option.name.lowercased().replacingOccurrences(of: "-", with: " ").contains("single rider"),
                  let location = option.location, let id = option.providerEntityId, id != ride.providerEntityId,
                  snapshot.rides.filter({ $0.id == option.id || $0.providerEntityId == id }).count == 1,
                  option.waitTimeSource == "THEMEPARKS_WIKI", let wait = option.waitTime, wait >= 0,
                  let provider = option.themeParksWikiStatus, provider.waitTime == wait,
                  (provider.sourceAgeSeconds ?? 0) < Int(DashboardFeedHealth.maximumAge),
                  RadarObservation.fresh(provider.sourceUpdatedAt, at: now),
                  RadarObservation.fresh(option.lastUpdated, at: now),
                  RadarObservation.fresh(RadarObservation.observedAt(option, in: snapshot), at: now) else { continue }
            let miles = DayPlanner.distanceMiles(from: origin, to: location)
            guard miles <= 0.25 else { continue }
            if let best, (best.miles, best.wait, best.ride.id) <= (miles, wait, option.id) { continue }
            best = (option, miles, wait)
        }
        guard let best else { return none }
        return "Nearby · \(best.ride.name) is open · \(best.wait) min standby"
    }
}

struct ReopeningGuidance: Equatable, Sendable {
    let headline: String
    let range: String?
    let bestGuess: String?
    let detail: String
    // On-screen model estimate; bestGuess keeps the stricter ActivityKit contract.
    var estimatedBestPrediction: String? = nil
    var bestPredictionHasPassed = false
    var recordedHistory: String? = nil
    var isRoughEstimate = false

    var bestPredictionLabel: String {
        guard let prediction = estimatedBestPrediction ?? bestGuess else { return "Best prediction unavailable" }
        if isRoughEstimate {
            return (bestPredictionHasPassed ? "Earlier estimate · " : "Rough estimate · ") + prediction
        }
        let title = bestPredictionHasPassed ? "Earlier best prediction" : "Best prediction"
        return "\(title) · \(prediction) (estimate)"
    }

    private static func uncertain(_ detail: String, title: String = "Reopening time uncertain") -> Self {
        Self(headline: title, range: nil, bestGuess: nil, detail: detail)
    }

    static func presentation(ride: LiveRide, snapshot: LiveParkSnapshot?, feedHealth: DashboardFeedHealth,
                             at now: Date, timeZone: TimeZone) -> Self {
        guard feedHealth.isLive, let snapshot,
              DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot,
                isLoading: false, refreshFailed: false, at: now).isLive else {
            return uncertain("Live feed unavailable. Refresh before heading back.", title: "Current status unavailable")
        }
        guard snapshot.parkActive else {
            return uncertain("The park is inactive.", title: "Check park hours")
        }
        guard let ride = RadarObservation.currentRide(ride, in: snapshot),
              ride.status == .down, !ride.isOpen, ride.radarCategory == "RIDE",
              RadarObservation.fresh(RadarObservation.observedAt(ride, in: snapshot), at: now) else {
            return uncertain("Waiting for a fresh report for this ride.", title: "Current ride status unavailable")
        }
        let recorded = ride.learning?.confirmedCount(park: snapshot.parkId, ride: ride.id, at: now)
        var result = forecast(ride: ride, snapshot: snapshot, feedHealth: feedHealth,
                              recorded: recorded, at: now, timeZone: timeZone)
        if let count = recorded {
            result.recordedHistory = count == 0 ? "No confirmed reopenings recorded yet"
                : "\(count) confirmed \(count == 1 ? "reopening" : "reopenings") for this ride"
        }
        return result
    }

    private static func forecast(ride: LiveRide, snapshot: LiveParkSnapshot, feedHealth: DashboardFeedHealth,
                                 recorded: Int?, at now: Date, timeZone: TimeZone) -> Self {
        if ride.estimateUnavailableReason == "HISTORY_UNAVAILABLE" {
            return uncertain("The forecast history could not be loaded. PIVOT will check again.", title: "Forecast unavailable")
        }
        guard let estimate = ride.estimate else {
            return uncertain("No reliable reopening estimate for this closure.")
        }
        let dates = [estimate.issuedAt, estimate.windowStart, estimate.historicalMedianAt, estimate.windowEnd]
        guard dates.allSatisfy({ $0.timeIntervalSince1970.isFinite }),
              estimate.issuedAt <= now, estimate.issuedAt <= estimate.windowStart, estimate.windowStart <= estimate.historicalMedianAt,
              estimate.historicalMedianAt <= estimate.windowEnd else {
            return uncertain("The reopening estimate could not be verified.")
        }
        let times = ParkTimeFormatter.reopeningTimes(start: estimate.windowStart, best: estimate.historicalMedianAt,
            end: estimate.windowEnd, timeZone: timeZone, at: now)
        let range = times.range
        guard now < estimate.windowEnd else {
            if let observed = ride.statusObservedAt, observed > estimate.windowEnd, observed <= now,
               RadarObservation.fresh(observed, at: now), ride.statusEpisodeAnchorAt == estimate.episodeAnchorAt {
                return uncertain("Result pending. Delayed source updates may change the outcome.",
                                 title: "Still down on the latest source update")
            }
            return uncertain("The previous window ended. Waiting for a fresh ride update.",
                             title: "Window ended · waiting for a fresh ride update")
        }
        if let anchor = ride.statusEpisodeAnchorAt, anchor != estimate.episodeAnchorAt {
            return uncertain("Waiting for a forecast for this closure.")
        }
        if ride.hasWeatherHold {
            let lightning = snapshot.weather.lightning
            guard lightning.sourceKind != "GLM",
                  DashboardLightningHealth.presentation(lightning: lightning, feedHealth: feedHealth, at: now).isCurrent else {
                return uncertain("Current lightning observations are unavailable. Weather reopening timing is unknown.", title: "Weather timing unavailable")
            }
            guard lightning.clearanceState == "VERIFIED", let verified = lightning.clearanceVerifiedAt,
                  let clearance = lightning.clearanceAt, verified >= clearance, verified <= now,
                  let observed = lightning.sourceUpdatedAt, observed >= verified,
                  (lightning.completeFrames30Minutes ?? 0) >= 2 else {
                return uncertain("Lightning may continue. The clear clock does not predict when the park will reopen a ride.", title: "Weather timing uncertain")
            }
            guard estimate.estimateKind == "WEATHER", estimate.reliability?.showRange == true,
                  (estimate.weatherRestartLagSampleSize ?? 0) >= 5,
                  let estimateClearance = estimate.weatherClearanceAt,
                  abs(estimateClearance.timeIntervalSince(clearance)) < 60 else {
                return uncertain("Mapped lightning has cleared. Waiting for the park to confirm reopening; comparable restart history is limited.", title: "Waiting for ride confirmation")
            }
            let showPrediction = estimate.reliability?.showBestGuess == true
            return Self(headline: "Historical restart range", range: range, bestGuess: nil,
                        detail: "Based on observed restarts after mapped lightning clearance. The park decides when the ride reopens.",
                        estimatedBestPrediction: showPrediction ? times.best : nil,
                        bestPredictionHasPassed: showPrediction && now > estimate.historicalMedianAt)
        }
        if estimate.modelVersion == RideRecoveryProfile.model || estimate.recoveryProfile != nil {
            return profileGuidance(estimate, ride: ride, snapshot: snapshot, at: now, timeZone: timeZone)
        }
        guard estimate.startQuality == "observed", estimate.closureSignal == "confirmed" else {
            return uncertain("Waiting for the downtime start or a second report that the ride is down.")
        }
        func recent(_ timestamp: String?) -> Bool {
            guard let timestamp,
                  let data = try? JSONEncoder().encode(timestamp),
                  let date = try? PivotAPIClient.makeDecoder().decode(Date.self, from: data) else { return false }
            let age = estimate.issuedAt.timeIntervalSince(date)
            return age >= 0 && age <= 90 * 24 * 60 * 60
        }
        guard estimate.estimateKind == "OPERATIONAL" else {
            return uncertain("This forecast could not be verified.")
        }
        let history = estimate.sameRideHistory
        guard let count = estimate.sameRideSampleSize, count >= 0, let provenance = estimate.historyProvenance else {
            return uncertain("The ride history used for this estimate could not be verified.",
                             title: recorded == nil ? "Ride history unavailable" : "Reopening time uncertain")
        }
        // A later observation can outlast every comparison in a locked
        // forecast. Keep its original evidence separate from the latest check.
        if let recorded, recorded > 0, let decision = estimate.reliability,
           !decision.showRange, !decision.showBestGuess,
           !decision.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if count == 0, decision.status == "NO_COMPARABLES" {
                return uncertain(decision.reason)
            }
            if count > 0, decision.status == "OUTLASTED_HISTORY",
               let history, history.completed >= count, recorded >= history.completed {
                return uncertain(decision.reason)
            }
        }
        if history?.completed == 0 || (history == nil && estimate.sampleSize == 0) {
            if let recorded, recorded > 0 {
                return uncertain("No prior closures for this ride qualified for this estimate.")
            }
            return uncertain("No usable operational closure history for this estimate.",
                             title: recorded == nil ? "Ride history unavailable" : "Reopening time uncertain")
        }
        guard count >= 4 else {
            let reason = count == 0 ? "No comparable closures for this ride had lasted this long at forecast time."
                : "Only \(count) comparable \(count == 1 ? "closure" : "closures") had lasted this long at forecast time. At least four are needed."
            return uncertain(reason)
        }
        guard recent(provenance.trainedThrough), history.map({ recent($0.trainedThrough) }) != false else {
            return uncertain("Recent closure history for this forecast could not be verified.",
                             title: recorded == nil ? "Ride history unavailable" : "Reopening time uncertain")
        }
        guard estimate.effectiveSampleSize >= 4, estimate.distinctDayCount >= 3, estimate.recentSampleSize >= 4,
              history.map({ $0.completed >= count && $0.recent >= 4 && $0.distinctDays >= 3 && $0.effectiveSampleSize >= 4 }) != false else {
            return uncertain("Too few comparable closures across recent days for a reliable window.")
        }
        if let calibration = estimate.calibration, calibration.sampleSize >= 20,
           !(0.6...1).contains(calibration.historicalCoverage ?? -1) {
            return uncertain("Recent windows have missed too often for a reliable estimate.")
        }
        if let reliability = estimate.reliability, !reliability.showRange {
            return uncertain(reliability.reason)
        }
        let calibration = estimate.calibration
        let calibrated = ["PIVOT-ONLINE-CALIBRATION-v3", "PIVOT-ONLINE-CALIBRATION-v4"].contains(calibration?.version ?? "") &&
            calibration?.basis == "same-ride residuals" && (calibration?.sampleSize ?? 0) >= 20 &&
            (calibration?.effectiveSampleSize ?? 0) >= 12 && (calibration?.historicalCoverage ?? 0) >= 0.7 &&
            recent(calibration?.trainedThrough)
        // A v8 window at its width limit can hide a much wider spread.
        // Mirror the service gate when reading an older response.
        let maximumMinutes = estimate.evidenceStrength == "Moderate" ? 40 : estimate.evidenceStrength == "Limited" ? 50 : 60
        if estimate.modelVersion == "PIVOT Ride Recovery v8", !calibrated,
           estimate.windowEnd.timeIntervalSince(estimate.windowStart).rounded() >= Double(maximumMinutes * 60) {
            return uncertain("Similar closures vary too much for a reliable reopening window.")
        }
        let showPrediction = calibrated && estimate.evidenceStrength == "Moderate" && count >= 8 &&
            estimate.reliability?.showBestGuess != false
        let showBest = showPrediction && calibration?.version == "PIVOT-ONLINE-CALIBRATION-v4"
        return Self(headline: "Historical reopening range", range: range,
                    bestGuess: showBest ? times.best : nil,
                    detail: "Based on comparable observed closures. The park has not announced a reopening time.",
                    estimatedBestPrediction: showPrediction ? times.best : nil,
                    bestPredictionHasPassed: showPrediction && now > estimate.historicalMedianAt)
    }

    private static func profileGuidance(_ estimate: ReopeningEstimate, ride: LiveRide, snapshot: LiveParkSnapshot,
                                        at now: Date, timeZone: TimeZone) -> Self {
        let issue = estimate.issuedAt
        let anchor = estimate.episodeAnchorAt
        guard estimate.modelVersion == RideRecoveryProfile.model, estimate.estimateKind == "OPERATIONAL",
              let profile = estimate.recoveryProfile,
              profile.valid(park: snapshot.parkId, ride: ride.id, at: issue),
              estimate.lockedForOutage, let decision = estimate.reliability,
              ride.statusEpisodeAnchorAt == anchor, let observed = ride.statusObservedAt,
              observed == snapshot.fetchedAt, observed >= anchor, issue >= anchor,
              snapshot.themeParksWiki?.cacheStale == false,
              estimate.sameRideSampleSize == profile.comparable,
              estimate.sampleSize == profile.comparable + profile.peerCount,
              abs(estimate.windowStart.timeIntervalSince(issue) - Double(profile.lowerMinutes) * 60) < 0.01,
              abs(estimate.historicalMedianAt.timeIntervalSince(issue) - Double(profile.estimateMinutes) * 60) < 0.01,
              abs(estimate.windowEnd.timeIntervalSince(issue) - Double(profile.upperMinutes) * 60) < 0.01,
              floor((issue.timeIntervalSince(anchor) + 0.00001) / 60) == Double(profile.elapsedMinutes)
        else { return uncertain("Waiting for a verified profile for this closure.") }
        guard estimate.displayEnd > now, estimate.historicalMedianAt < estimate.displayEnd else {
            return uncertain("The estimate reaches closing time. Check the park’s next operating hours.",
                             title: "May stay down through closing")
        }
        guard decision.status == "PROFILE", decision.showRange else {
            return uncertain("Waiting for a fresh ride report.")
        }
        let times = ParkTimeFormatter.reopeningTimes(start: estimate.windowStart, best: estimate.historicalMedianAt,
                                                     end: estimate.displayEnd, timeZone: timeZone, at: now)
        let passed = estimate.historicalMedianAt <= now
        guard decision.showBestGuess || passed else { return uncertain("Waiting for an updated prediction.") }
        let first = estimate.closureSignal != "confirmed"
        let rough = first || estimate.startQuality != "observed" || profile.source != "RIDE"
        var detail = first ? "First report. " : estimate.startQuality == "unknown" ? "Exact start unconfirmed. " : ""
        detail += profile.basis
        if estimate.displayEnd < estimate.windowEnd { detail += " Range ends at closing." }
        if passed { detail += " Waiting for a new ride update." }
        return Self(headline: estimate.revisionReason == "STILL_DOWN" ? "Updated reopening range" : "Estimated reopening range",
                    range: times.range, bestGuess: passed ? nil : times.best, detail: detail,
                    estimatedBestPrediction: times.best, bestPredictionHasPassed: passed, isRoughEstimate: rough)
    }
}

struct DownTimePresentation: Equatable, Sendable {
    let text: String
    let accessibilityLabel: String

    static let unavailable = Self(text: "Down · duration unavailable",
                                  accessibilityLabel: "Ride down. Duration unavailable.")
}

enum ShowScheduleState: Equatable, Sendable {
    case upcoming
    case finishedForToday
    case noScheduledPerformances
    case providerUnavailable
}

struct ShowSchedulePresentation: Equatable, Sendable {
    let state: ShowScheduleState
    let headline: String
    let detail: String
    let nextShowName: String?
    let nextShowAt: Date?
    let upcomingShowCount: Int
}

struct ShowScheduleRowPresentation: Equatable, Sendable {
    let statusLabel: String
    let countLabel: String
}

enum ShowScheduleRowFormatter {
    static func presentation(
        for show: LiveShow,
        referenceDate: Date = Date()
    ) -> ShowScheduleRowPresentation {
        let statusLabel: String
        if let next = show.sortedShowtimes.first(where: { $0.startTime >= referenceDate }) {
            statusLabel = "Next \(ParkTimeFormatter.time(next.startTime))"
        } else if let active = show.sortedShowtimes.first(where: {
            $0.startTime <= referenceDate && ($0.endTime ?? $0.startTime) > referenceDate
        }) {
            statusLabel = "In progress until \(ParkTimeFormatter.time(active.endTime ?? referenceDate))"
        } else if !show.showtimes.isEmpty {
            statusLabel = "Finished for today"
        } else {
            let publishedStatus = show.status?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "_", with: " ")
            if let publishedStatus, !publishedStatus.isEmpty,
               !["OPERATING", "OPEN"].contains(publishedStatus.uppercased()) {
                statusLabel = publishedStatus.capitalized
            } else {
                statusLabel = "Time not posted today"
            }
        }

        let countLabel = show.showtimes.isEmpty
            ? "Schedule"
            : "\(show.showtimes.count) \(show.showtimes.count == 1 ? "time" : "times")"
        return ShowScheduleRowPresentation(statusLabel: statusLabel, countLabel: countLabel)
    }

    static func pillLabel(for showtime: LiveShowtime, timeZone: TimeZone? = nil) -> String {
        let start = ParkTimeFormatter.time(showtime.startTime, timeZone: timeZone)
        if showtime.isOperatingWindow, let endTime = showtime.endTime, endTime > showtime.startTime {
            return "Available \(start)–\(ParkTimeFormatter.time(endTime, timeZone: timeZone))"
        }
        if showtime.isAtCapacity {
            return "\(start) · At capacity"
        }
        return start
    }

    static func accessibilityLabel(for showtime: LiveShowtime, timeZone: TimeZone? = nil) -> String {
        let start = ParkTimeFormatter.time(showtime.startTime, timeZone: timeZone)
        if showtime.isOperatingWindow, let endTime = showtime.endTime, endTime > showtime.startTime {
            return "Available from \(start) to \(ParkTimeFormatter.time(endTime, timeZone: timeZone))"
        }
        if showtime.isAtCapacity {
            return "\(start), at capacity"
        }
        return start
    }

}

private enum ClosureDurationFormatter {
    static func duration(minutes: Int) -> String {
        let minutes = max(0, minutes)
        guard minutes >= 60 else { return "\(minutes) min" }

        let hours = minutes / 60
        let remainingMinutes = minutes % 60
        guard remainingMinutes > 0 else { return "\(hours) hr" }
        return "\(hours) hr \(remainingMinutes) min"
    }
}

// DateFormatter is thread-safe on supported iOS versions. Cached instances
// are configured once and never mutated after publication; keys include zone.
// https://developer.apple.com/documentation/foundation/dateformatter
private final class ParkDisplayFormatterCache: @unchecked Sendable {
    let values = NSCache<NSString, DateFormatter>()
    private var localeObserver: NSObjectProtocol?
    init() {
        values.countLimit = 128
        localeObserver = NotificationCenter.default.addObserver(
            forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.values.removeAllObjects() }
    }
    deinit { if let localeObserver { NotificationCenter.default.removeObserver(localeObserver) } }
}

enum ParkTimeFormatter {
    static let floridaTimeZone = TimeZone(identifier: "America/New_York")!
    private static let displayCache = ParkDisplayFormatterCache()

    private static func displayFormatter(_ template: String, timeZone: TimeZone?) -> DateFormatter {
        let zone = timeZone ?? selectedParkTimeZone
        let key = "\(zone.identifier)|\(template)" as NSString
        if let cached = displayCache.values.object(forKey: key) { return cached }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = zone
        if template == "shortTime" {
            formatter.dateStyle = .none; formatter.timeStyle = .short
        } else {
            formatter.setLocalizedDateFormatFromTemplate(template)
        }
        displayCache.values.setObject(formatter, forKey: key)
        return formatter
    }

    static var selectedParkTimeZone: TimeZone {
        guard let value = UserDefaults.standard.object(forKey: "pivot.selectedPark") as? NSNumber,
              let park = FloridaPark(rawValue: value.intValue) else {
            return floridaTimeZone
        }
        return park.timeZone
    }

    static func time(_ date: Date, timeZone: TimeZone? = nil) -> String {
        displayFormatter("shortTime", timeZone: timeZone).string(from: date)
    }

    static func reopeningTimes(start: Date, best: Date, end: Date, timeZone: TimeZone,
                               at referenceDate: Date) -> (range: String, best: String) {
        let referenceOffset = timeZone.secondsFromGMT(for: referenceDate)
        // The entire future window can fall in the repeated hour after a transition.
        let needsZone = [start, best, end].contains { timeZone.secondsFromGMT(for: $0) != referenceOffset }
        func label(_ date: Date) -> String {
            let clock = time(date, timeZone: timeZone)
            guard needsZone else { return clock }
            // A repeated clock hour needs the date's own native zone abbreviation.
            let abbreviation = displayFormatter("z", timeZone: timeZone).string(from: date)
            return "\(clock) \(abbreviation)"
        }
        return (range: "\(label(start))–\(label(end))", best: label(best))
    }

    static func dateTime(_ date: Date?, timeZone: TimeZone? = nil) -> String {
        guard let date else { return "Not available" }
        return displayFormatter("MMM d h:mm a z", timeZone: timeZone).string(from: date)
    }

    static func scheduledReopenLabel(_ closure: ScheduledClosure, timeZone: TimeZone) -> String {
        if let day = closure.expectedReopenLocalDate {
            // Parse and display a civil date in the same fixed zone. A park's
            // calendar day is independent of the viewer's zone or any timestamp.
            let utc = TimeZone(secondsFromGMT: 0)!
            let parser = DateFormatter()
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.calendar = Calendar(identifier: .gregorian)
            parser.timeZone = utc
            parser.dateFormat = "yyyy-MM-dd"
            guard let date = parser.date(from: day), parser.string(from: date) == day else {
                return "Expected reopen date not published"
            }
            return "Expected reopen \(displayFormatter("MMM d y", timeZone: utc).string(from: date))"
        }
        guard let instant = closure.expectedReopenAt else { return "Expected reopen date not published" }
        return "Expected reopen \(dateTime(instant, timeZone: timeZone))"
    }

    static func observationTime(_ date: Date?, timeZone: TimeZone? = nil) -> String {
        guard let date else { return "Not available" }
        return displayFormatter("h:mm:ss a z", timeZone: timeZone).string(from: date)
    }

    static func waitHistoryTimestamp(_ date: Date, timeZone: TimeZone) -> String {
        displayFormatter("MMM d h:mm:ss a z", timeZone: timeZone).string(from: date)
    }

    static func parkDate(_ date: Date = Date(), timeZone: TimeZone? = nil) -> String {
        displayFormatter("EEEE MMMM d", timeZone: timeZone).string(from: date).uppercased()
    }

    static func modelTimestamp(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "Not available" }

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return dateTime(date) }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let date = standard.date(from: value) { return dateTime(date) }

        let dateOnly = DateFormatter()
        dateOnly.locale = Locale(identifier: "en_US_POSIX")
        dateOnly.timeZone = selectedParkTimeZone
        dateOnly.dateFormat = "yyyy-MM-dd"
        guard let date = dateOnly.date(from: value) else { return value }

        dateOnly.locale = Locale(identifier: "en_US")
        dateOnly.setLocalizedDateFormatFromTemplate("MMM d y")
        return dateOnly.string(from: date)
    }

    static func age(_ date: Date?, relativeTo now: Date = Date()) -> String {
        guard let date else { return "unknown" }
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "just now" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m ago" }
        return "\(minutes / 60)h ago"
    }
}

extension LiveShowtime {
    var scheduleLabel: String {
        guard let endTime, endTime > startTime else {
            return ParkTimeFormatter.time(startTime)
        }
        return "\(ParkTimeFormatter.time(startTime))–\(ParkTimeFormatter.time(endTime))"
    }
}

extension LiveShow {
    var sortedShowtimes: [LiveShowtime] {
        showtimes.sorted { lhs, rhs in
            if lhs.startTime == rhs.startTime {
                return (lhs.endTime ?? lhs.startTime) < (rhs.endTime ?? rhs.startTime)
            }
            return lhs.startTime < rhs.startTime
        }
    }

    var dailyScheduleText: String {
        let labels = sortedShowtimes.map(\.scheduleLabel)
        return labels.isEmpty ? "No timed performances published" : labels.joined(separator: "  ·  ")
    }
}

extension LiveParkSnapshot {
    func showSchedulePresentation(referenceDate now: Date = Date()) -> ShowSchedulePresentation {
        let scheduledEntries = showList.flatMap { show in
            show.sortedShowtimes.map { showtime in
                (show: show, showtime: showtime)
            }
        }
        let futureEntries = scheduledEntries
            .filter { $0.showtime.startTime >= now }
            .sorted { $0.showtime.startTime < $1.showtime.startTime }
        let upcomingShowCount = Set(futureEntries.map { $0.show.id }).count

        if let next = futureEntries.first {
            return ShowSchedulePresentation(
                state: .upcoming,
                headline: next.show.name,
                detail: "Next at \(ParkTimeFormatter.time(next.showtime.startTime))",
                nextShowName: next.show.name,
                nextShowAt: next.showtime.startTime,
                upcomingShowCount: upcomingShowCount
            )
        }

        if let active = scheduledEntries
            .filter({ entry in
                entry.showtime.startTime <= now && (entry.showtime.endTime ?? entry.showtime.startTime) > now
            })
            .sorted(by: { ($0.showtime.endTime ?? $0.showtime.startTime) < ($1.showtime.endTime ?? $1.showtime.startTime) })
            .first {
            return ShowSchedulePresentation(
                state: .upcoming,
                headline: active.show.name,
                detail: "In progress until \(ParkTimeFormatter.time(active.showtime.endTime ?? now))",
                nextShowName: active.show.name,
                nextShowAt: active.showtime.startTime,
                upcomingShowCount: 0
            )
        }

        if !scheduledEntries.isEmpty {
            return ShowSchedulePresentation(
                state: .finishedForToday,
                headline: "Finished for today",
                detail: "All published performances have ended.",
                nextShowName: nil,
                nextShowAt: nil,
                upcomingShowCount: 0
            )
        }

        if showScheduleProviderUnavailable {
            let warning = showsSource?.warning ?? themeParksWiki?.warning
            let detail = warning.flatMap { $0.isEmpty ? nil : $0 }
                ?? "PIVOT could not load today’s provider schedule."
            return ShowSchedulePresentation(
                state: .providerUnavailable,
                headline: "Entertainment schedule unavailable",
                detail: detail,
                nextShowName: nil,
                nextShowAt: nil,
                upcomingShowCount: 0
            )
        }

        return ShowSchedulePresentation(
            state: .noScheduledPerformances,
            headline: "No scheduled performances today",
            detail: showList.isEmpty
                ? "The published daily schedule contains no performances for this park."
                : "Entertainment is listed, but no timed performances are published.",
            nextShowName: nil,
            nextShowAt: nil,
            upcomingShowCount: 0
        )
    }

    var showScheduleSourceLabel: String {
        showsSource?.label ?? themeParksWiki?.source.label ?? "Entertainment schedule"
    }

    var showScheduleSourceUpdatedAt: Date? {
        showsSource?.sourceUpdatedAt
            ?? showsSource?.fetchedAt
            ?? showsSourceUpdatedAt
            ?? themeParksWiki?.showSourceUpdatedAt
            ?? themeParksWiki?.sourceUpdatedAt
    }

    var showScheduleIsStale: Bool {
        showsSource?.stale ?? themeParksWiki?.cacheStale ?? false
    }

    private var showScheduleProviderUnavailable: Bool {
        if let showsSource {
            return showList.isEmpty && showsSource.warning?.isEmpty == false
        }
        if let themeParksWiki {
            return !themeParksWiki.available || (showList.isEmpty && themeParksWiki.warning?.isEmpty == false)
        }
        return true
    }
}

extension ReopeningEstimate {
    var isMissedWindowRevision: Bool {
        revision > 0 && revisionReason == "WINDOW_MISSED"
    }

    var isModelUpdateRevision: Bool {
        revision > 0 && revisionReason == "MODEL_UPDATE"
    }

    var radarFallbackRejectedRevisionDescription: String? {
        guard revisionReason == "RADAR_FALLBACK_REJECTED" else { return nil }
        return "Revision \(revision) issued \(ParkTimeFormatter.dateTime(issuedAt)). NOAA covering evidence rejected provisional park-weather classification, so a new operational estimate replaced it."
    }

    var issuanceDescription: String {
        let time = ParkTimeFormatter.dateTime(issuedAt)
        guard revision > 0 else { return "Initial forecast issued \(time)." }
        if revisionReason == "CLOSURE_CONFIRMED" {
            return "Revision \(revision) issued \(time) after a second live observation confirmed the ride was still down."
        }
        return "Revision \(revision) issued \(time)."
    }

    var presentation: ForecastPresentation {
        presentation(timeZone: ParkTimeFormatter.selectedParkTimeZone)
    }

    func presentation(timeZone: TimeZone) -> ForecastPresentation {
        let times = ParkTimeFormatter.reopeningTimes(start: windowStart, best: historicalMedianAt,
            end: windowEnd, timeZone: timeZone, at: issuedAt)
        let range = times.range
        let best = times.best

        switch forecastPhase {
        case .upcoming:
            if isModelUpdateRevision {
                return ForecastPresentation(
                    headline: "Updated reopening window",
                    range: range,
                    bestGuess: best,
                    detail: "Newly calibrated model · \(range) · best guess \(best)",
                    inline: "Updated window · \(range) · best guess \(best)"
                )
            }
            if isMissedWindowRevision {
                return ForecastPresentation(
                    headline: "Revised reopening window",
                    range: range,
                    bestGuess: best,
                    detail: "Ride still down at last check · \(range) · best guess \(best)",
                    inline: "Revised window · \(range) · best guess \(best)"
                )
            }
            return ForecastPresentation(
                headline: "Upcoming reopening window",
                range: range,
                bestGuess: best,
                detail: "Expected \(range) · best guess \(best)",
                inline: "Upcoming window · \(range) · best guess \(best)"
            )
        case .inWindow:
            if isModelUpdateRevision {
                return ForecastPresentation(
                    headline: "Inside updated window",
                    range: range,
                    bestGuess: best,
                    detail: "Updated reopening window now · \(range) · best guess \(best)",
                    inline: "Inside updated window · \(range) · best guess \(best)"
                )
            }
            if isMissedWindowRevision {
                return ForecastPresentation(
                    headline: "Inside revised window",
                    range: range,
                    bestGuess: best,
                    detail: "Revised reopening window now · \(range) · best guess \(best)",
                    inline: "Inside revised window · \(range) · best guess \(best)"
                )
            }
            return ForecastPresentation(
                headline: "Inside predicted window",
                range: range,
                bestGuess: best,
                detail: "Reopening window now · \(range) · best guess \(best)",
                inline: "Inside predicted window · \(range) · best guess \(best)"
            )
        case .pastWindow:
            return ForecastPresentation(
                headline: "Window ended · waiting for a fresh ride update",
                range: range,
                bestGuess: best,
                detail: "Issued window \(range). An elapsed window alone does not confirm a miss.",
                inline: "Window ended · \(range) · waiting for a fresh ride update"
            )
        case .unknown:
            if isMissedWindowRevision {
                return ForecastPresentation(
                    headline: "Revised reopening forecast",
                    range: range,
                    bestGuess: best,
                    detail: "Revised window \(range) · best guess \(best)",
                    inline: "Revised forecast window \(range) · best guess \(best)"
                )
            }
            return ForecastPresentation(
                headline: "Reopening forecast",
                range: range,
                bestGuess: best,
                detail: "Window \(range) · best guess \(best)",
                inline: "Forecast window \(range) · best guess \(best)"
            )
        }
    }
}

struct DayPlanStop: Identifiable, Equatable, Sendable {
    let rideID: Int
    let rideName: String
    let land: String
    let sequence: Int
    let arriveAt: Date
    let experienceAt: Date
    let completeAt: Date
    let walkMinutes: Int
    let distanceMiles: Double
    let expectedWaitMinutes: Int
    let experienceMinutes: Int

    var id: Int { rideID }
}

struct DayPlan: Equatable, Sendable {
    let startAt: Date
    let endAt: Date
    let effectiveStartAt: Date
    let generatedAt: Date
    let availableMinutes: Int
    let plannedMinutes: Int
    let remainingMinutes: Int
    let totalWalkMinutes: Int
    let totalDistanceMiles: Double
    let requestedRideCount: Int
    let selectionRequired: Bool
    let startsFromNow: Bool
    let fitsAllRequested: Bool
    let minimumMinutesForAll: Int?
    let extraMinutesNeeded: Int
    let cutRides: [DayPlanRideDecision]
    let unavailableRides: [DayPlanRideDecision]
    let stops: [DayPlanStop]
    let locatedRideCount: Int
    let eligibleRideCount: Int
}

struct DayPlanRideDecision: Identifiable, Equatable, Sendable {
    enum Reason: Equatable, Sendable {
        case time
        case unavailable
    }

    let rideID: Int
    let rideName: String
    let status: RideStatus
    let reason: Reason

    var id: Int { rideID }
}

enum DayPlanner {
    private static let walkingSpeedMPH = 3.0
    private static let parkPathFactor = 1.35

    static func distanceMiles(from first: AttractionLocation, to second: AttractionLocation) -> Double {
        let earthRadiusMiles = 3_958.8
        let firstLatitude = first.latitude * .pi / 180
        let secondLatitude = second.latitude * .pi / 180
        let latitudeDelta = (second.latitude - first.latitude) * .pi / 180
        let longitudeDelta = (second.longitude - first.longitude) * .pi / 180
        let a = pow(sin(latitudeDelta / 2), 2)
            + cos(firstLatitude) * cos(secondLatitude) * pow(sin(longitudeDelta / 2), 2)
        return earthRadiusMiles * 2 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }

    static func build(
        rides: [LiveRide],
        requestedRideIDs: Set<Int>,
        startAt: Date,
        endAt: Date,
        now: Date = Date(),
        startLocation: AttractionLocation?,
        mustDoIDs: Set<Int> = [],
        preferShortWalks: Bool = false
    ) -> DayPlan {
        let effectiveStart = max(startAt, min(now, endAt))
        let availableMinutes = max(0, min(14 * 60, Int(endAt.timeIntervalSince(effectiveStart) / 60)))
        let requested = rides.filter { requestedRideIDs.contains($0.id) && $0.radarEligible }
        let eligible = requested.filter {
            $0.radarEligible
                && $0.status == .open
                && $0.waitTime.map { (0...240).contains($0) } == true
        }
        let eligibleIDs = Set(eligible.map(\.id))
        let unavailable = requested.filter { !eligibleIDs.contains($0.id) }
        let fullRoute = orderedRoute(rides: eligible, startLocation: startLocation, preferShortWalks: preferShortWalks)
        let fitted = routeThatFits(rides: eligible, availableMinutes: availableMinutes, startLocation: startLocation, mustDoIDs: mustDoIDs, preferShortWalks: preferShortWalks)
        var stops: [DayPlanStop] = []
        var cursor = effectiveStart
        var totalWalkMinutes = 0
        var totalDistanceMiles = 0.0

        for leg in fitted.route.legs {
            let wait = leg.ride.waitTime ?? 0
            let arriveAt = cursor.addingTimeInterval(TimeInterval(leg.walkMinutes * 60))
            let experienceAt = arriveAt.addingTimeInterval(TimeInterval(wait * 60))
            cursor = experienceAt.addingTimeInterval(TimeInterval(leg.experienceMinutes * 60))
            totalWalkMinutes += leg.walkMinutes
            totalDistanceMiles += leg.distanceMiles
            stops.append(DayPlanStop(
                rideID: leg.ride.id,
                rideName: leg.ride.name,
                land: leg.ride.land,
                sequence: stops.count + 1,
                arriveAt: arriveAt,
                experienceAt: experienceAt,
                completeAt: cursor,
                walkMinutes: leg.walkMinutes,
                distanceMiles: leg.distanceMiles,
                expectedWaitMinutes: wait,
                experienceMinutes: leg.experienceMinutes
            ))
        }

        let plannedMinutes = max(0, Int(cursor.timeIntervalSince(effectiveStart) / 60))
        let cutRides = fitted.removed.map {
            DayPlanRideDecision(rideID: $0.id, rideName: $0.name, status: $0.status, reason: .time)
        }.sorted { $0.rideName.localizedStandardCompare($1.rideName) == .orderedAscending }
        let unavailableRides = unavailable.map {
            DayPlanRideDecision(rideID: $0.id, rideName: $0.name, status: $0.status, reason: .unavailable)
        }.sorted { $0.rideName.localizedStandardCompare($1.rideName) == .orderedAscending }
        let selectionRequired = requestedRideIDs.isEmpty
        return DayPlan(
            startAt: startAt,
            endAt: endAt,
            effectiveStartAt: effectiveStart,
            generatedAt: now,
            availableMinutes: availableMinutes,
            plannedMinutes: plannedMinutes,
            remainingMinutes: max(0, availableMinutes - plannedMinutes),
            totalWalkMinutes: totalWalkMinutes,
            totalDistanceMiles: totalDistanceMiles,
            requestedRideCount: requestedRideIDs.count,
            selectionRequired: selectionRequired,
            startsFromNow: now > startAt && now < endAt,
            fitsAllRequested: !selectionRequired && cutRides.isEmpty && unavailableRides.isEmpty,
            minimumMinutesForAll: selectionRequired ? nil : fullRoute.durationMinutes,
            extraMinutesNeeded: selectionRequired ? 0 : max(0, fullRoute.durationMinutes - availableMinutes),
            cutRides: cutRides,
            unavailableRides: unavailableRides,
            stops: stops,
            locatedRideCount: eligible.filter { $0.location != nil }.count,
            eligibleRideCount: eligible.count
        )
    }

    private struct OrderedLeg {
        let ride: LiveRide
        let walkMinutes: Int
        let distanceMiles: Double
        let experienceMinutes: Int
    }

    private struct OrderedRoute {
        let legs: [OrderedLeg]
        let durationMinutes: Int
        let demandScore: Int
    }

    private struct RemovalEstimate {
        let removedRide: LiveRide
        let minutesSaved: Int
    }

    private static func orderedRoute(rides: [LiveRide], startLocation: AttractionLocation?, preferShortWalks: Bool) -> OrderedRoute {
        var remaining = Dictionary(uniqueKeysWithValues: rides.map { ($0.id, $0) })
        var legs: [OrderedLeg] = []
        var currentLocation = startLocation
        var currentLand: String?
        var durationMinutes = 0
        var demandScore = 0

        while !remaining.isEmpty {
            let candidates = remaining.values.map { ride -> (ride: LiveRide, walking: (miles: Double, minutes: Int), experience: Int, score: Double) in
                let sameLand = currentLand != nil && currentLand == ride.land
                let walking = walkingLeg(from: currentLocation, to: ride.location)
                let experience = experienceMinutes(for: ride.name)
                return (
                    ride,
                    walking,
                    experience,
                    score(for: ride, walkMinutes: walking.minutes, experienceMinutes: experience, sameLand: sameLand)
                )
            }.sorted {
                if preferShortWalks, $0.walking.minutes != $1.walking.minutes { return $0.walking.minutes < $1.walking.minutes }
                if legs.isEmpty {
                    let firstIsLocated = $0.ride.location != nil
                    let secondIsLocated = $1.ride.location != nil
                    if firstIsLocated != secondIsLocated { return firstIsLocated }
                    if currentLocation != nil, firstIsLocated, secondIsLocated,
                       $0.walking.miles != $1.walking.miles {
                        return $0.walking.miles < $1.walking.miles
                    }
                }
                if $0.score != $1.score { return $0.score > $1.score }
                if $0.walking.minutes != $1.walking.minutes { return $0.walking.minutes < $1.walking.minutes }
                let order = $0.ride.name.localizedStandardCompare($1.ride.name)
                return order == .orderedSame ? $0.ride.id < $1.ride.id : order == .orderedAscending
            }
            guard let selected = candidates.first else { break }
            legs.append(OrderedLeg(
                ride: selected.ride,
                walkMinutes: selected.walking.minutes,
                distanceMiles: selected.walking.miles,
                experienceMinutes: selected.experience
            ))
            durationMinutes += selected.walking.minutes + (selected.ride.waitTime ?? 0) + selected.experience
            demandScore += recentDemandMinutes(for: selected.ride)
            remaining.removeValue(forKey: selected.ride.id)
            currentLocation = selected.ride.location
            currentLand = selected.ride.land
        }

        return OrderedRoute(legs: legs, durationMinutes: durationMinutes, demandScore: demandScore)
    }

    private static func routeThatFits(
        rides: [LiveRide],
        availableMinutes: Int,
        startLocation: AttractionLocation?,
        mustDoIDs: Set<Int>,
        preferShortWalks: Bool
    ) -> (route: OrderedRoute, removed: [LiveRide]) {
        var kept = rides
        var removed: [LiveRide] = []
        var route = orderedRoute(rides: kept, startLocation: startLocation, preferShortWalks: preferShortWalks)

        while !kept.isEmpty, route.durationMinutes > availableMinutes {
            let estimates = route.legs.enumerated().map { index, leg -> RemovalEstimate in
                var minutesSaved = leg.walkMinutes
                    + (leg.ride.waitTime ?? 0)
                    + leg.experienceMinutes

                if route.legs.indices.contains(index + 1) {
                    let nextLeg = route.legs[index + 1]
                    let previousRide = index > 0 ? route.legs[index - 1].ride : nil
                    let replacementOrigin = previousRide == nil ? startLocation : previousRide?.location
                    let replacementWalk = walkingLeg(from: replacementOrigin, to: nextLeg.ride.location)
                    minutesSaved += nextLeg.walkMinutes - replacementWalk.minutes
                }

                return RemovalEstimate(
                    removedRide: leg.ride,
                    minutesSaved: max(1, minutesSaved)
                )
            }

            let minutesNeeded = route.durationMinutes - availableMinutes
            let optional = estimates.filter { !mustDoIDs.contains($0.removedRide.id) }
            let removable = optional.isEmpty ? estimates : optional
            let fitting = removable.filter { $0.minutesSaved >= minutesNeeded }
            let selected = (fitting.isEmpty ? removable : fitting).sorted { first, second in
                if !fitting.isEmpty {
                    let firstDemand = recentDemandMinutes(for: first.removedRide)
                    let secondDemand = recentDemandMinutes(for: second.removedRide)
                    if firstDemand != secondDemand { return firstDemand < secondDemand }
                    if first.minutesSaved != second.minutesSaved { return first.minutesSaved > second.minutesSaved }
                    return first.removedRide.name.localizedStandardCompare(second.removedRide.name) == .orderedAscending
                }
                let firstEfficiency = Double(first.minutesSaved) / Double(max(15, recentDemandMinutes(for: first.removedRide)))
                let secondEfficiency = Double(second.minutesSaved) / Double(max(15, recentDemandMinutes(for: second.removedRide)))
                if firstEfficiency != secondEfficiency { return firstEfficiency > secondEfficiency }
                let firstDemand = recentDemandMinutes(for: first.removedRide)
                let secondDemand = recentDemandMinutes(for: second.removedRide)
                if firstDemand != secondDemand { return firstDemand < secondDemand }
                return first.removedRide.name.localizedStandardCompare(second.removedRide.name) == .orderedAscending
            }.first
            guard let selected else { break }
            removed.append(selected.removedRide)
            kept.removeAll { $0.id == selected.removedRide.id }
            route = orderedRoute(rides: kept, startLocation: startLocation, preferShortWalks: preferShortWalks)
        }

        // If a must-do itself could not fit, the cuts made to protect it may
        // have displaced shorter visits. Restore feasible rides in a stable order.
        if removed.contains(where: { mustDoIDs.contains($0.id) }) {
            let candidates = removed.sorted { first, second in
                let firstRequired = mustDoIDs.contains(first.id)
                let secondRequired = mustDoIDs.contains(second.id)
                return firstRequired == secondRequired ? first.id < second.id : firstRequired
            }
            for ride in candidates {
                let attempt = orderedRoute(rides: kept + [ride], startLocation: startLocation, preferShortWalks: preferShortWalks)
                if attempt.durationMinutes <= availableMinutes {
                    kept.append(ride)
                    route = attempt
                    removed.removeAll { $0.id == ride.id }
                }
            }
        }
        return (route, removed)
    }

    /// Apply one transfer policy to the original route, fixed stops and swaps.
    /// A long leg must not be shortened to make it appear to fit before a show.
    static func walkingLeg(from: AttractionLocation?, to: AttractionLocation?) -> (miles: Double, minutes: Int) {
        guard let from, let to, NativeDayPlanning.validLocation(from), NativeDayPlanning.validLocation(to) else {
            return (0.75, 15)
        }
        let miles = distanceMiles(from: from, to: to) * parkPathFactor
        return (miles, max(1, Int(ceil(miles / walkingSpeedMPH * 60))))
    }

    private static func recentDemandMinutes(for ride: LiveRide) -> Int {
        let values = ride.trend.filter { $0 >= 0 }.suffix(12).sorted()
        guard !values.isEmpty else { return max(15, ride.waitTime ?? 15) }
        let middle = values.count / 2
        return values.count.isMultiple(of: 2)
            ? Int((Double(values[middle - 1] + values[middle]) / 2).rounded())
            : values[middle]
    }

    static func experienceMinutes(for name: String) -> Int {
        let normalized = name.lowercased()
        if ["railroad", "railway", "train", "monorail", "ferry", "transport", "express"].contains(where: normalized.contains) {
            return 18
        }
        if ["river", "rapids", "cruise", "safari", "tour"].contains(where: normalized.contains) {
            return 12
        }
        return 8
    }

    private static func score(
        for ride: LiveRide,
        walkMinutes: Int,
        experienceMinutes: Int,
        sameLand: Bool
    ) -> Double {
        let demand = min(120, recentDemandMinutes(for: ride))
        let attractionValue = 38 + Double(demand) * 0.9
        let timeCost = max(1, (ride.waitTime ?? 0) + experienceMinutes + walkMinutes)
        return attractionValue / Double(timeCost) + (sameLand ? 0.12 : 0)
    }
}

extension DelayEvidence {
    var closureWaveOpenNonVetoDescription: String? {
        guard weatherOriginSignal == "RADAR_CLOSURE_WAVE",
              (closureWaveIgnoredOpenOutliers ?? 0) > 0 else {
            return nil
        }
        return "One contradictory OPEN row did not veto the park signal; its raw provider status was not overridden."
    }

    var rideWeatherClearanceDescription: String {
        if weatherOriginSignal == "RADAR_CLOSURE_WAVE" {
            return "Provisional radar/NWS weather range · no verified strike"
        }
        switch clearanceState {
        case "ACTIVE":
            return "Lightning clear clock reset"
        case "COUNTDOWN":
            return "Lightning clear \(clearMinutes ?? 0) of \(requiredClearMinutes ?? 30) min"
        case "VERIFIED":
            return "30 min lightning clear · restart pending"
        default:
            return "Lightning clearance updating"
        }
    }
}

extension LiveRide {
    var hasWeatherHold: Bool {
        status == .down && (weatherHoldActive == true || delayType == "WEATHER" || estimate?.estimateKind == "WEATHER")
    }

    var downStatusLabel: String {
        guard status == .down else { return "" }
        if weatherHoldActive == true { return "Weather delay · lightning hold" }
        return hasWeatherHold ? "Weather delay likely" : "Temporarily down"
    }

    var retainedOperationalWeatherNote: String? {
        hasWeatherHold && estimate?.estimateKind == "OPERATIONAL"
            ? "Original ride estimate retained; active weather may delay reopening."
            : nil
    }

    var isPostOperationalWeatherConstraint: Bool {
        status == .down &&
            estimate?.estimateKind == "WEATHER" &&
            delayEvidence?.closureTimingMatched == false
    }

    func downTimePresentation(referenceDate: Date) -> DownTimePresentation? {
        guard status == .down else { return nil }
        if let downSince, downSince <= referenceDate {
            let elapsed = max(0, Int(referenceDate.timeIntervalSince(downSince) / 60))
            let text = "Down for \(ClosureDurationFormatter.duration(minutes: elapsed))"
            return DownTimePresentation(
                text: text,
                accessibilityLabel: text
            )
        }
        if let elapsedDownMinutes, elapsedDownMinutes >= 0 {
            let text = "Down for \(ClosureDurationFormatter.duration(minutes: elapsedDownMinutes))"
            return DownTimePresentation(
                text: text,
                accessibilityLabel: text
            )
        }
        if let minimumDownMinutes, minimumDownMinutes >= 0 {
            let text = "Down for at least \(ClosureDurationFormatter.duration(minutes: minimumDownMinutes))"
            return DownTimePresentation(
                text: text,
                accessibilityLabel: "\(text). The exact downtime start is unavailable."
            )
        }
        return .unavailable
    }

    var downTimePresentation: DownTimePresentation? {
        downTimePresentation(referenceDate: Date())
    }

    var statusDescription: String {
        switch status {
        case .open:
            if waitTime == nil {
                return "ThemeParks.wiki reports open · wait not recently posted"
            }
            return waitTime == 0
                ? "Walk-on reported · ThemeParks.wiki"
                : "ThemeParks.wiki reports open"
        case .down where isPostOperationalWeatherConstraint:
            return "Ride delay · reopening now limited by lightning"
        case .down where retainedOperationalWeatherNote != nil:
            return "Ride delay · lightning nearby"
        case .down where hasWeatherHold:
            return "Weather delay likely · waiting for ride confirmation"
        case .down where delayEvidence?.label == "Weather possible; awaiting nearby lightning confirmation":
            return "Weather check pending · awaiting the newest NOAA lightning frame"
        case .down:
            return "Down · cause not published"
        case .scheduled:
            if let operatingWindow {
                return operatingWindow.label
            }
            if let scheduledClosure {
                return "\(scheduledClosure.source.name) lists refurbishment"
            }
            return scheduledReason == "REFURBISHMENT"
                ? "ThemeParks.wiki reports refurbishment"
                : "ThemeParks.wiki reports closed"
        case .parkInactive:
            return "Park not active"
        case .stale:
            if statusComparisonReason == "REFURBISHMENT_RETURN_UNCONFIRMED" {
                return "Scheduled refurbishment period ended · awaiting an operating report"
            }
            return statusAgreement == "CONFLICT"
                ? "Status update pending · checking the newest source"
                : "Source updated \(ParkTimeFormatter.age(lastUpdated))"
        case .unknown(let value):
            return value.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
