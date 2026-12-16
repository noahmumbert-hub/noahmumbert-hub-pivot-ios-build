import Foundation

/// Bounded local learning from real observations. Polls in one quarter-hour have
/// one vote; each operating day has one vote in an hourly forecast.
struct WaitLearningBin: Codable, Equatable, Sendable {
    let parkID: Int
    let rideID: Int
    let day: String
    let weekday: Int
    let hour: Int
    var quarters: [Int: Double]
    var lastSeen: Date
    var mean: Double { quarters.values.reduce(0, +) / Double(max(1, quarters.count)) }
}

struct WaitForecastPoint: Identifiable, Equatable, Sendable {
    let start: Date
    let end: Date
    let minutes: Int
    let lower: Int
    let upper: Int
    let days: Int
    let sameWeekday: Bool
    let crowdAdjusted: Bool
    var latestObservationAt: Date? = nil
    var shared = false
    var correctionMinutes = 0
    var scoredDays = 0
    var id: Date { start }
}

/// Only the small, scored forecast and recent confirmations travel with a live
/// ride. Raw observations and training stay on the server. A malformed extension
/// must never prevent decoding the live wait or a reopening forecast.
struct SharedRideLearning: Codable, Sendable {
    struct Point: Codable, Sendable {
        let start, end, latestObservationAt: Date
        let minutes, lower, upper, days, correctionMinutes, scoredDays: Int
        let sameWeekday, crowdAdjusted: Bool
    }
    struct Forecast: Codable, Sendable {
        let generatedAt: Date
        let observedDays: Int
        let points: [Point]
    }
    struct Reopening: Codable, Sendable, Identifiable {
        let reopenedAt, confirmedAt: Date
        let kind: String
        var id: Date { reopenedAt }
    }
    struct ObservedLow: Codable, Sendable {
        let at: Date
        let minutes, samples: Int
    }
    let parkId, rideId: Int?
    let waitForecast: Forecast?
    let lastLow: ObservedLow?
    let reopeningCount: Int?
    let latestReopenings: [Reopening]?
    let recoveryProfile: RideRecoveryProfile?

    enum CodingKeys: String, CodingKey { case parkId, rideId, waitForecast, lastLow, reopeningCount, latestReopenings, recoveryProfile }
    init(from decoder: Decoder) throws {
        let fields = try? decoder.container(keyedBy: CodingKeys.self)
        parkId = try? fields?.decode(Int.self, forKey: .parkId)
        rideId = try? fields?.decode(Int.self, forKey: .rideId)
        waitForecast = try? fields?.decode(Forecast.self, forKey: .waitForecast)
        lastLow = try? fields?.decode(ObservedLow.self, forKey: .lastLow)
        reopeningCount = try? fields?.decode(Int.self, forKey: .reopeningCount)
        latestReopenings = try? fields?.decode([Reopening].self, forKey: .latestReopenings)
        recoveryProfile = try? fields?.decode(RideRecoveryProfile.self, forKey: .recoveryProfile)
    }

    func confirmed(park: Int?, ride: Int, at now: Date) -> [Reopening] {
        guard let park, parkId == park, rideId == ride, let list = latestReopenings,
              list.count <= 3, let count = reopeningCount, count >= list.count,
              Set(list.map(\.reopenedAt)).count == list.count else { return [] }
        return list.filter { $0.reopenedAt <= $0.confirmedAt && $0.confirmedAt <= now.addingTimeInterval(120) }
            .sorted { $0.reopenedAt > $1.reopenedAt }
    }

    /// Only quote a total when this ride's own dated confirmations support it.
    /// Older responses without this record must not become a count of zero.
    func confirmedCount(park: Int, ride: Int, at now: Date) -> Int? {
        guard parkId == park, rideId == ride, let count = reopeningCount, count >= 0,
              let list = latestReopenings, list.count == min(count, 3),
              confirmed(park: park, ride: ride, at: now).count == list.count,
              list.allSatisfy({ $0.confirmedAt <= now && $0.reopenedAt.timeIntervalSince1970 > 0 }) else { return nil }
        return count
    }

    func remaining(park: FloridaPark, ride: Int, period: ParkHoursPeriod?, at now: Date) -> [WaitForecastPoint] {
        guard parkId == park.id, rideId == ride, let forecast = waitForecast, let period,
              forecast.generatedAt <= now.addingTimeInterval(120),
              forecast.generatedAt >= period.openingTime.addingTimeInterval(-86_400),
              (0...56).contains(forecast.observedDays), forecast.points.count <= 25 else { return [] }
        var result: [WaitForecastPoint] = []
        var previousEnd = period.openingTime
        for p in forecast.points {
            guard p.start >= previousEnd, p.end <= period.closingTime, p.end > p.start,
                  p.end.timeIntervalSince(p.start) <= 3600, p.days >= 3, p.days <= forecast.observedDays,
                  p.latestObservationAt < period.openingTime, p.latestObservationAt <= forecast.generatedAt,
                  now.timeIntervalSince(p.latestObservationAt) <= 58 * 86_400,
                  p.lower >= 0, p.lower <= p.minutes, p.minutes <= p.upper, p.upper <= 1440,
                  (-10...10).contains(p.correctionMinutes), (0...56).contains(p.scoredDays),
                  p.correctionMinutes == 0 || p.scoredDays >= 3 else { return [] }
            previousEnd = p.end
            guard p.end > now else { continue }
            result.append(WaitForecastPoint(start: max(now, p.start), end: p.end, minutes: p.minutes,
                lower: p.lower, upper: p.upper, days: p.days, sameWeekday: p.sameWeekday,
                crowdAdjusted: p.crowdAdjusted, latestObservationAt: p.latestObservationAt, shared: true,
                correctionMinutes: p.correctionMinutes, scoredDays: p.scoredDays))
        }
        return result
    }
}

/// A lowest-wait window is supported only among hours with enough observed days.
/// It is never a prediction that a closed ride will reopen.
struct LowestWaitPrediction: Equatable {
    let window: WaitForecastPoint?
    let points: [WaitForecastPoint]
    let sourceCheckedAt: Date?
    let detail: String
    var supportedHours: Int { points.count }

    static func resolve(history: WaitLearningHistory, rideID: Int, park: FloridaPark,
                        hours: ParkHoursSnapshot?, snapshot: LiveParkSnapshot?, failed: Bool, now: Date) -> Self {
        let shared = snapshot?.rides.first(where: { $0.id == rideID })?.learning
        let period: ParkHoursPeriod?
        if hours == nil, shared != nil {
            period = WaitLearningHistory.sessionAcrossMidnight(snapshot, park: park, failed: failed, now: now)
        } else {
            period = WaitLearningHistory.interval(hours, park: park, now: now)
        }
        // Never add overlapping local samples to the collector's day counts.
        // Preserve the old calculation for snapshots from pre-upgrade servers.
        let points = shared.map { data -> [WaitForecastPoint] in
            guard snapshot?.parkId == park.id else { return [] }
            return data.remaining(park: park, ride: rideID, period: period, at: now)
        } ?? history.forecast(rideID: rideID, park: park, hours: hours, snapshot: snapshot, failed: failed, now: now)
        func unavailable(_ detail: String) -> Self {
            Self(window: nil, points: points, sourceCheckedAt: nil, detail: detail)
        }
        let current = RideWaitPresentation.resolve(rideID: rideID, parkID: park.id,
            snapshot: snapshot, refreshFailed: failed, at: now)
        guard current.isCurrent, let wait = current.waitMinutes, WaitLearningHistory.validWait(Double(wait)),
              let snapshot, WaitLearningHistory.fresh(snapshot.fetchedAt, now: now),
              snapshot.themeParksWiki?.fetchedAt.map({ WaitLearningHistory.fresh($0, now: now) }) != false,
              snapshot.rides.filter({ $0.id == rideID }).count == 1,
              let ride = snapshot.rides.first(where: { $0.id == rideID }), ride.isOpen,
              let version = ride.themeParksWikiStatus?.sourceUpdatedAt ?? ride.lastUpdated,
              version <= min(now, snapshot.fetchedAt).addingTimeInterval(120) else {
            return unavailable("A fresh posted wait for an operating ride is required. This does not predict reopening.")
        }
        guard period != nil else {
            return unavailable("Fresh operating hours are unavailable, or today’s session has ended.")
        }
        let best = points.min { a, b in a.minutes == b.minutes ? a.start < b.start : a.minutes < b.minutes }
        guard let best else {
            if let shared {
                guard shared.parkId == park.id, shared.rideId == rideID, let forecast = shared.waitForecast,
                      (0...56).contains(forecast.observedDays), forecast.points.isEmpty else {
                    return unavailable("No shared forecast is available for the remaining hours.")
                }
                let days = forecast.observedDays
                return unavailable("PIVOT recorded waits on \(days) prior \(days == 1 ? "day" : "days"). A remaining hour needs three days of readings. Collection continues while the app is closed.")
            }
            return unavailable("This device has too little history. Each hour needs readings from three previous days.")
        }
        return Self(window: best, points: points,
                    sourceCheckedAt: min(snapshot.fetchedAt, snapshot.themeParksWiki?.fetchedAt ?? snapshot.fetchedAt),
                    detail: "Preliminary · limited confidence · \(best.days) observed days (\(best.sameWeekday ? "same weekday" : "recent days")) · lowest among \(points.count) supported remaining \(points.count == 1 ? "hour" : "hours"). Unobserved hours are excluded.")
    }
}

struct ParkCrowdEstimate: Equatable, Sendable {
    let typicalWait: Int
    let rideCount: Int
    let hourCount: Int
    let days: Int
    let basis: String
    /// Queue-pressure index, not attendance or percent capacity.
    var score: Int { max(1, min(10, Int(ceil(Double(typicalWait) / 10)))) }
    var label: String {
        switch typicalWait {
        case ..<15: "Quiet"
        case 15..<30: "Moderate"
        case 30..<60: "Busy"
        default: "Very busy"
        }
    }
}

struct WaitLearningHistory: Codable, Equatable, Sendable {
    static let storageKey = "pivot.waitLearning.v1"
    static let retention: TimeInterval = 56 * 86_400
    static let maximumBins = 40_000
    var bins: [String: WaitLearningBin] = [:]
    var eligibleCounts: [String: Int] = [:]

    static func calendar(for park: FloridaPark) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = park.timeZone
        return calendar
    }

    static func dayKey(_ date: Date, park: FloridaPark) -> String {
        let parts = calendar(for: park).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func matchingDay(_ date: Date, from sourcePark: FloridaPark, to park: FloridaPark) -> Date {
        var parts = calendar(for: sourcePark).dateComponents([.year, .month, .day], from: date)
        parts.hour = 12
        return calendar(for: park).date(from: parts) ?? date
    }

    static func fresh(_ date: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(date)
        return age.isFinite && age >= -120 && age < 900
    }

    static func validWait(_ wait: Double) -> Bool { wait.isFinite && wait >= 0 && wait <= 1440 }

    static func usable(_ snapshot: LiveParkSnapshot?, park: FloridaPark, failed: Bool, now: Date) -> Bool {
        guard let snapshot, snapshot.parkId == park.rawValue, !failed,
              fresh(snapshot.fetchedAt, now: now),
              snapshot.themeParksWiki?.fetchedAt.map({ fresh($0, now: now) }) != false else { return false }
        return snapshot.parkActive && DashboardFeedHealth.presentation(parkSelected: true,
            snapshot: snapshot, isLoading: false, refreshFailed: failed, at: now).isLive
    }

    /// The date picker drops yesterday's calendar at midnight. A fresh live
    /// response from just before midnight can still contain an open session
    /// and an issued forecast. Bridge only until the next refresh or expiry.
    static func sessionAcrossMidnight(_ snapshot: LiveParkSnapshot?, park: FloridaPark,
                                      failed: Bool, now: Date) -> ParkHoursPeriod? {
        guard let snapshot, usable(snapshot, park: park, failed: failed, now: now),
              let saved = snapshot.parkHours, saved.timezone == park.timeZoneIdentifier,
              let session = saved.regular, session.type == "OPERATING",
              session.openingTime <= snapshot.fetchedAt, snapshot.fetchedAt <= now,
              saved.date == dayKey(session.openingTime, park: park),
              saved.date == dayKey(snapshot.fetchedAt, park: park),
              saved.date != dayKey(now, park: park), calendar(for: park).component(.hour, from: now) < 4,
              let verified = interval(saved, park: park, now: now),
              verified.openingTime == session.openingTime, verified.closingTime == session.closingTime else { return nil }
        return session
    }

    static func interval(_ hours: ParkHoursSnapshot?, park: FloridaPark, now: Date) -> ParkHoursPeriod? {
        guard let hours, hours.parkId == park.rawValue, !hours.stale,
              hours.fetchedAt.timeIntervalSince1970.isFinite,
              now.timeIntervalSince(hours.fetchedAt) >= -120, now.timeIntervalSince(hours.fetchedAt) < 36 * 3600,
              hours.sourceUpdatedAt.map({ $0.timeIntervalSince1970.isFinite && $0 <= now.addingTimeInterval(120) }) != false else { return nil }
        // The dated calendar advances at midnight. A published previous
        // session can still be operating, notably on New Year's Eve.
        let continuing = hours.continuingRegular.flatMap { session -> ParkHoursPeriod? in
            guard session.type == "OPERATING", session.openingTime <= now, session.closingTime > now,
                  calendar(for: park).component(.hour, from: now) < 4,
                  dayKey(session.openingTime, park: park) != dayKey(now, park: park) else { return nil }
            return session
        }
        guard let period = continuing ?? hours.regular,
              period.openingTime.timeIntervalSince1970.isFinite,
              period.closingTime.timeIntervalSince1970.isFinite,
              period.closingTime > period.openingTime,
              period.closingTime.timeIntervalSince(period.openingTime) <= 24 * 3600,
              period.closingTime > now else { return nil }
        return period
    }

    static func currentWaits(_ snapshot: LiveParkSnapshot, now: Date = Date()) -> [Int: Double] {
        var waits: [Int: Double] = [:]
        let duplicate = Set(Dictionary(grouping: snapshot.rides, by: \.id).filter { $0.value.count > 1 }.keys)
        for ride in snapshot.rides where ride.radarEligible {
            guard ride.status == .open, ride.isOpen, let wait = ride.waitTime,
                  validWait(Double(wait)), let version = ride.lastUpdated,
                  version.timeIntervalSince1970.isFinite,
                  version <= min(snapshot.fetchedAt, now).addingTimeInterval(120),
                  !duplicate.contains(ride.id) else { continue }
            waits[ride.id] = Double(wait)
        }
        for id in duplicate { waits.removeValue(forKey: id) }
        return waits
    }

    /// At least five rides and 35% of eligible rides must report. Closed and
    /// missing rides never contribute zero or imply that a park is quiet.
    static func hasCoverage(_ snapshot: LiveParkSnapshot, count: Int) -> Bool {
        let total = Set(snapshot.rides.filter(\.radarEligible).map(\.id)).count
        return count >= max(5, Int(ceil(Double(total) * 0.35)))
    }

    @discardableResult
    mutating func record(_ snapshot: LiveParkSnapshot, now: Date) -> Bool {
        guard let park = FloridaPark(rawValue: snapshot.parkId),
              Self.usable(snapshot, park: park, failed: false, now: now),
              let period = Self.interval(snapshot.parkHours, park: park, now: now),
              snapshot.fetchedAt >= period.openingTime, snapshot.fetchedAt < period.closingTime else { return false }
        let calendar = Self.calendar(for: park)
        let day = Self.dayKey(period.openingTime, park: park)
        let weekday = calendar.component(.weekday, from: period.openingTime)
        var changed = false
        func key(_ ride: Int, _ hour: Int) -> String { "\(park.rawValue):\(ride):\(day):\(hour)" }
        let current = Self.currentWaits(snapshot, now: now)
        let totalEligible = Set(snapshot.rides.filter(\.radarEligible).map(\.id)).count
        let duplicateIDs = Set(Dictionary(grouping: snapshot.rides, by: \.id).filter { $0.value.count > 1 }.keys)
        for ride in snapshot.rides where ride.radarEligible && !duplicateIDs.contains(ride.id) {
            var samples = ride.waitHistory ?? []
            if let wait = current[ride.id] { samples.append(WaitHistorySample(observedAt: snapshot.fetchedAt, waitTime: wait)) }
            // Conflicting observations at one timestamp are withheld completely.
            let grouped = Dictionary(grouping: samples, by: \.observedAt)
            for (time, values) in grouped.sorted(by: { $0.key < $1.key }) {
                guard time.timeIntervalSince1970.isFinite, time <= now,
                      time <= snapshot.fetchedAt, time >= period.openingTime,
                      time < period.closingTime, now.timeIntervalSince(time) < 6 * 3600,
                      let wait = values.first?.waitTime, Self.validWait(wait),
                      values.allSatisfy({ $0.waitTime == wait }) else { continue }
                let hour = calendar.component(.hour, from: time)
                let coverageKey = "\(park.rawValue):\(day):\(hour)"
                let coverage = max(eligibleCounts[coverageKey] ?? 0, totalEligible)
                if eligibleCounts[coverageKey] != coverage { eligibleCounts[coverageKey] = coverage; changed = true }
                let quarter = calendar.component(.minute, from: time) / 15
                let id = key(ride.id, hour)
                var bin = bins[id] ?? WaitLearningBin(parkID: park.rawValue, rideID: ride.id,
                    day: day, weekday: weekday, hour: hour, quarters: [:], lastSeen: time)
                guard bin.quarters[quarter] == nil else { continue }
                bin.quarters[quarter] = wait
                bin.lastSeen = max(bin.lastSeen, time)
                bins[id] = bin
                changed = true
            }
        }
        if changed { prune(now: now) }
        return changed
    }

    mutating func prune(now: Date) {
        bins = bins.filter { _, bin in
            FloridaPark(rawValue: bin.parkID) != nil && bin.rideID >= 0 && (0...23).contains(bin.hour)
            && (1...7).contains(bin.weekday) && bin.day.count == 10 && !bin.quarters.isEmpty
            && bin.quarters.count <= 4 && bin.quarters.allSatisfy { (0...3).contains($0.key) && Self.validWait($0.value) }
            && bin.lastSeen <= now && now.timeIntervalSince(bin.lastSeen) < Self.retention
        }
        let activeCoverage = Set(bins.values.map { "\($0.parkID):\($0.day):\($0.hour)" })
        eligibleCounts = eligibleCounts.filter { activeCoverage.contains($0.key) && $0.value > 0 }
        if bins.count > Self.maximumBins {
            bins = Dictionary(uniqueKeysWithValues: bins.sorted { $0.value.lastSeen > $1.value.lastSeen }.prefix(Self.maximumBins).map { ($0.key, $0.value) })
        }
    }

    static func load(from defaults: UserDefaults, now: Date = Date()) -> Self {
        guard let data = defaults.data(forKey: storageKey), data.count <= 16_000_000,
              var result = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        result.prune(now: now)
        return result
    }

    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }

    static func quantile(_ values: [Double], _ fraction: Double = 0.5) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let position = Double(sorted.count - 1) * fraction
        let lower = Int(floor(position)), upper = Int(ceil(position))
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }

    private func comparable(park: FloridaPark, rideID: Int, hour: Int, day: Date, now: Date) -> [WaitLearningBin] {
        let dayKey = Self.dayKey(day, park: park)
        let weekday = Self.calendar(for: park).component(.weekday, from: day)
        let prior = bins.values.filter { $0.parkID == park.rawValue && $0.rideID == rideID && $0.hour == hour
            && $0.day < dayKey && $0.lastSeen <= now && now.timeIntervalSince($0.lastSeen) < Self.retention }
        let same = prior.filter { $0.weekday == weekday }
        return Set(same.map(\.day)).count >= 3 ? same : prior
    }

    func liveCrowd(park: FloridaPark, snapshot: LiveParkSnapshot?, failed: Bool, now: Date) -> ParkCrowdEstimate? {
        guard Self.usable(snapshot, park: park, failed: failed, now: now), let snapshot else { return nil }
        let waits = Self.currentWaits(snapshot, now: now)
        guard Self.hasCoverage(snapshot, count: waits.count) else { return nil }
        return ParkCrowdEstimate(typicalWait: Int(Self.quantile(Array(waits.values)).rounded()),
            rideCount: waits.count, hourCount: 1, days: 1, basis: "Live · posted waits")
    }

    /// Daily estimates give rides and hours equal weight. A future day uses
    /// previous days only, preferring the same weekday when three are present.
    func dailyCrowd(park: FloridaPark, date: Date, now: Date) -> ParkCrowdEstimate? {
        let key = Self.dayKey(date, park: park)
        let records = bins.values.filter { $0.parkID == park.rawValue && $0.lastSeen <= now
            && now.timeIntervalSince($0.lastSeen) < Self.retention }
        let actual = records.filter { $0.day == key }
        func summary(_ dayBins: [WaitLearningBin], basis: String, days: Int) -> ParkCrowdEstimate? {
            let rides = Set(dayBins.map(\.rideID))
            guard rides.count >= 5 else { return nil }
            let hours = Dictionary(grouping: dayBins, by: \.hour).values.compactMap { rows -> Double? in
                let total = rows.map { eligibleCounts["\($0.parkID):\($0.day):\($0.hour)"] ?? 0 }.max() ?? 0
                guard total > 0, Set(rows.map(\.rideID)).count >= max(5, Int(ceil(Double(total) * 0.35))) else { return nil }
                return Self.quantile(rows.map(\.mean))
            }
            guard !hours.isEmpty else { return nil }
            return ParkCrowdEstimate(typicalWait: Int(Self.quantile(hours).rounded()), rideCount: rides.count,
                hourCount: hours.count, days: days, basis: basis)
        }
        if !actual.isEmpty { return summary(actual, basis: "Observed · sampled hours only", days: 1) }
        guard key > Self.dayKey(now, park: park) else { return nil }
        let prior = records.filter { $0.day < key }
        let weekday = Self.calendar(for: park).component(.weekday, from: date)
        let same = prior.filter { $0.weekday == weekday }
        let useSame = Set(same.map(\.day)).count >= 3
        let byDay = Dictionary(grouping: useSame ? same : prior, by: \.day)
        let days = byDay.values.compactMap { summary($0, basis: "", days: 1) }
        guard days.count >= 3 else { return nil }
        return ParkCrowdEstimate(typicalWait: Int(Self.quantile(days.map { Double($0.typicalWait) }).rounded()),
            rideCount: days.map(\.rideCount).min() ?? 0, hourCount: days.map(\.hourCount).min() ?? 0,
            days: days.count, basis: useSame ? "Estimate · same weekday · limited confidence" : "Estimate · recent days · limited confidence")
    }

    func forecast(rideID: Int, park: FloridaPark, hours: ParkHoursSnapshot?, snapshot: LiveParkSnapshot?, failed: Bool, now: Date) -> [WaitForecastPoint] {
        guard let period = Self.interval(hours, park: park, now: now) else { return [] }
        let calendar = Self.calendar(for: park)
        let day = period.openingTime
        let weekday = calendar.component(.weekday, from: day)
        let live = Self.usable(snapshot, park: park, failed: failed, now: now)
        var ratios: [Double] = []
        if live, let snapshot, Self.hasCoverage(snapshot, count: Self.currentWaits(snapshot, now: now).count) {
            let currentHour = calendar.component(.hour, from: now)
            for (id, wait) in Self.currentWaits(snapshot, now: now) {
                let history = comparable(park: park, rideID: id, hour: currentHour, day: day, now: now)
                guard Set(history.map(\.day)).count >= 3 else { continue }
                let normal = Self.quantile(history.map(\.mean))
                if normal >= 5 { ratios.append(wait / normal) }
            }
        }
        let adjusted = ratios.count >= 5
        let factor = adjusted ? max(0.5, min(2, Self.quantile(ratios))) : 1
        var start = max(period.openingTime, now)
        var points: [WaitForecastPoint] = []
        while start < period.closingTime, points.count < 25 {
            let hour = calendar.component(.hour, from: start)
            let next = calendar.dateInterval(of: .hour, for: start)?.end ?? start.addingTimeInterval(3600)
            let end = min(next, period.closingTime)
            let history = comparable(park: park, rideID: rideID, hour: hour, day: day, now: now)
            let count = Set(history.map(\.day)).count
            if count >= 3 {
                let values = history.map { min(1440, $0.mean * factor) }
                let median = Self.quantile(values)
                // Descriptive spread plus 5 minutes, not a calibrated probability interval.
                let low = max(0, Self.quantile(values, 0.2) - 5)
                let high = min(1440, Self.quantile(values, 0.8) + 5)
                points.append(WaitForecastPoint(start: start, end: end,
                    minutes: min(1440, Int((median / 5).rounded()) * 5),
                    lower: Int(floor(low / 5)) * 5, upper: Int(ceil(high / 5)) * 5,
                    days: count, sameWeekday: history.allSatisfy { $0.weekday == weekday }, crowdAdjusted: adjusted,
                    latestObservationAt: history.map(\.lastSeen).max()))
            }
            guard end > start else { break }
            start = end
        }
        return points
    }
}
