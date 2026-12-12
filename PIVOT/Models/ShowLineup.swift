import Foundation

/// Re-evaluate the full published schedule as the clock advances. The cached
/// nextShowAt can refer to a performance that has since started or ended.
struct ShowLineup {
    // A posted show schedule stays usable for 15 minutes after a successful
    // fetch. Ride telemetry has its own, shorter freshness limit.
    private static let maximumScheduleAge: TimeInterval = 15 * 60

    enum Period: String, CaseIterable {
        case now = "Now"
        case next = "Next"
        case later = "Later"
    }

    struct Listing: Identifiable {
        let show: LiveShow
        let active: LiveShowtime?
        let next: LiveShowtime?
        let remaining: [LiveShowtime]
        let earlier: [LiveShowtime]
        let period: Period?
        let countdownMinutes: Int?
        let verified: Bool
        let status: String?

        var id: String { show.id }

        var listedStart: Date? {
            guard let next else { return nil }
            // Verified operating windows and capacity labels include their
            // own clock. Keep unverified starts visible beside the warning.
            if verified && (next.isOperatingWindow || next.isAtCapacity) { return nil }
            return next.startTime
        }

        var countdown: String? {
            guard let minutes = countdownMinutes else { return nil }
            if minutes < 60 { return "in \(minutes) min" }
            let hours = minutes / 60
            let rest = minutes % 60
            return rest == 0 ? "in \(hours) hr" : "in \(hours) hr \(rest) min"
        }

        var spokenCountdown: String? {
            guard let minutes = countdownMinutes else { return nil }
            let hours = minutes / 60
            let rest = minutes % 60
            var parts: [String] = []
            if hours > 0 { parts.append("\(hours) \(hours == 1 ? "hour" : "hours")") }
            if rest > 0 { parts.append("\(rest) \(rest == 1 ? "minute" : "minutes")") }
            return "In " + parts.joined(separator: " and ")
        }

        func canPlan(_ slot: LiveShowtime) -> Bool {
            verified && slot.isPerformance && remaining.contains { $0.id == slot.id }
        }
    }

    let current: Bool
    let listings: [Listing]

    init(snapshot: LiveParkSnapshot, park: FloridaPark, refreshFailed: Bool, at now: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = park.timeZone
        let event = snapshot.halloweenHorrorNights.flatMap { $0.isActive(at: now) ? $0.night : nil }
        let expectedDay = event?.date ?? ParkHoursSnapshot.localDate(for: park, at: now)
        let confirmed = snapshot.parkId == park.id && !refreshFailed
            && Self.sourceIsCurrent(snapshot, day: expectedDay, now: now)
        current = confirmed
        guard snapshot.parkId == park.id else { listings = []; return }

        func belongsToSchedule(_ slot: LiveShowtime) -> Bool {
            guard slot.startTime.timeIntervalSince1970.isFinite else { return false }
            if let event {
                return slot.startTime >= event.openingTime && slot.startTime < event.closingTime
            }
            return calendar.isDate(slot.startTime, inSameDayAs: now)
        }

        listings = snapshot.showList.map { show in
            var times = Self.performances(for: show)
            // Some older snapshots only carry the next-time hint. It can be
            // listed for this park day, but cannot verify a start on its own.
            if times.isEmpty, let start = show.nextShowAt, start > now {
                let hint = LiveShowtime(type: show.nextShowType, startTime: start, endTime: show.nextShowEndAt)
                if belongsToSchedule(hint) { times = [hint] }
            }
            let status = show.status?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
            let cancelled = ["CANCELED", "CANCELLED"].contains(status)
            // Providers can report a venue as CLOSED between confirmed starts.
            // Unknown or disrupted statuses must not imply that a slot is definite.
            let scheduled = ["", "OPEN", "OPERATING", "CLOSED", "SCHEDULED", "CONFIRMED", "ENABLED"].contains(status)
            let verified = confirmed && scheduled && !show.showtimes.isEmpty && show.sourceUpdatedAt <= now
                && times.allSatisfy(belongsToSchedule)
            let active = verified ? times.first { slot in
                guard (slot.isPerformance || slot.isOperatingWindow), slot.startTime <= now else { return false }
                if let end = slot.publishedEnd { return end > now }
                // An omitted end or an end equal to the start establishes a
                // start minute only. Never reuse Plan's 30-minute allowance here.
                return slot.isPerformance && calendar.isDate(slot.startTime, equalTo: now, toGranularity: .minute)
            } : nil
            let remaining = times.filter { $0.startTime > now }
            let earlier = times.filter { $0.startTime <= now && $0.id != active?.id }
            let next = cancelled ? nil : (remaining.first(where: \.isPerformance) ?? remaining.first)
            let minutes: Int?
            if verified, let next, next.isPerformance {
                minutes = Int(ceil(next.startTime.timeIntervalSince(now) / 60))
            } else {
                minutes = nil
            }

            let period: Period?
            if active != nil { period = .now }
            else if let minutes { period = minutes <= 60 ? .next : .later }
            else { period = nil }

            let label: String?
            if cancelled { label = "Cancelled" }
            else if times.isEmpty { label = ShowScheduleRowFormatter.presentation(for: show, referenceDate: now).statusLabel }
            else if !verified { label = "Time unverified" }
            else if let active {
                if let end = active.publishedEnd {
                    let prefix = active.isOperatingWindow ? "Available until" : "In progress until"
                    label = "\(prefix) \(ParkTimeFormatter.time(end, timeZone: park.timeZone))"
                } else {
                    label = "Starting now"
                }
            } else if let next, !next.isPerformance {
                if next.isOperatingWindow || next.isAtCapacity {
                    label = ShowScheduleRowFormatter.pillLabel(for: next, timeZone: park.timeZone)
                } else { label = "Time unverified" }
            } else if next == nil { label = "Finished for today" }
            else { label = nil }
            return Listing(show: show, active: active, next: next, remaining: remaining, earlier: earlier,
                           period: period, countdownMinutes: minutes, verified: verified, status: label)
        }.sorted { lhs, rhs in
            let left = lhs.active?.endTime ?? lhs.active?.startTime ?? lhs.next?.startTime ?? .distantFuture
            let right = rhs.active?.endTime ?? rhs.active?.startTime ?? rhs.next?.startTime ?? .distantFuture
            if left != right { return left < right }
            let comparison = lhs.show.name.localizedStandardCompare(rhs.show.name)
            return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
        }
    }

    // Plan identifies a performance by show and start. Conflicting provider
    // entries for that start must never create two buttons or override a hold.
    private static func performances(for show: LiveShow) -> [LiveShowtime] {
        let groups = Dictionary(grouping: show.showtimes, by: \.startTime)
        return groups.values.compactMap { slots -> LiveShowtime? in
            guard let slot = slots.first else { return nil }
            if let restricted = slots.first(where: { !$0.isPerformance }) { return restricted }
            if slots.allSatisfy({ $0.publishedEnd == slot.publishedEnd }) { return slot }
            // The start agrees, but there is no reliable end to count as active.
            return LiveShowtime(type: slot.type, startTime: slot.startTime, endTime: nil)
        }.sorted { $0.startTime < $1.startTime }
    }

    // A schedule can be fetched successfully even when the ride feed fails.
    // Use its own observation, rather than the last edit to a show or a ride.
    private static func sourceIsCurrent(_ snapshot: LiveParkSnapshot, day: String, now: Date) -> Bool {
        let fetchedAt: Date?
        if let source = snapshot.showsSource {
            guard !source.stale, source.warning?.isEmpty != false,
                  source.scheduleDate == nil || source.scheduleDate == day,
                  source.sourceUpdatedAt.map({ $0 <= now }) ?? true else { return false }
            fetchedAt = source.fetchedAt
        } else if let source = snapshot.themeParksWiki {
            guard source.available, !source.cacheStale, source.warning?.isEmpty != false,
                  source.showSourceUpdatedAt.map({ $0 <= now }) ?? true else { return false }
            fetchedAt = source.fetchedAt
        } else {
            // Older snapshots have no separate fetch record for entertainment.
            return false
        }
        guard let fetchedAt else { return false }
        let age = now.timeIntervalSince(fetchedAt)
        return age.isFinite && age >= 0 && age < maximumScheduleAge
    }
}

extension LiveShowtime {
    private var normalizedType: String {
        type?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "_", with: " ") ?? ""
    }

    var isOperatingWindow: Bool { normalizedType == "operating" }
    var isAtCapacity: Bool { normalizedType == "at capacity" }
    var publishedEnd: Date? { endTime.flatMap { $0 > startTime ? $0 : nil } }

    var isPerformance: Bool {
        guard endTime.map({ $0 >= startTime }) ?? true else { return false }
        switch normalizedType {
        case "", "performance", "performance time", "show", "showtime", "show time",
             "character appearance", "meet and greet", "meet & greet":
            return true
        default:
            return false
        }
    }
}
