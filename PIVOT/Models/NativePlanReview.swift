import Foundation

/// The route the guest actually saw. Live observations can change its timing, never its order.
/// This is part of the park-day record, separate from the explicitly saved offline pack.
struct NativePlanSession: Codable, Equatable {
    let favorites: Set<Int>
    let route: NativeDayRoute
    var undoRoute: NativeDayRoute?

    var isValid: Bool {
        favorites.count <= 1000 && favorites.allSatisfy { $0 >= 0 } && route.isValid
            && (undoRoute?.isValid ?? true)
    }
}

enum NativePlanWait: Equatable {
    case posted(Int)
    case down
    case closed
    case unknown

    // Both interrupt the itinerary, but only a temporary outage is Down.
    var isInterrupted: Bool { self == .down || self == .closed }

    var label: String {
        switch self {
        case let .posted(minutes): "\(minutes) min posted wait"
        case .down: RideWaitPresentation.downTitle
        case .closed: "Closed"
        case .unknown: "No fresh wait"
        }
    }

    var minutes: Int? {
        if case let .posted(value) = self { return value }
        return nil
    }
}

/// Use the same per-attraction freshness rules as Waits. A healthy park does not
/// make a missing, contradictory, or stale ride observation a posted wait.
struct NativePlanFeed {
    let park: FloridaPark
    let now: Date
    let checkedAt: Date?
    let rides: [LiveRide]
    private let observations: [Int: NativePlanWait]
    var isLive: Bool { checkedAt != nil }

    init(park: FloridaPark, snapshot: LiveParkSnapshot?, sourceIsLive: Bool, now: Date) {
        self.park = park
        self.now = now
        guard sourceIsLive, let snapshot, snapshot.parkId == park.id, snapshot.parkActive,
              DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot, isLoading: false,
                                                refreshFailed: false, at: now).isLive else {
            checkedAt = nil
            rides = []
            observations = [:]
            return
        }
        checkedAt = min(snapshot.fetchedAt, snapshot.themeParksWiki?.fetchedAt ?? snapshot.fetchedAt)
        let rows = NativeRetiredAttractions.applying(to: snapshot).rides.filter { $0.id >= 0 && $0.radarEligible }
        let counts = Dictionary(grouping: rows, by: \.id)
        var states: [Int: NativePlanWait] = [:]
        var eligible: [LiveRide] = []
        for var ride in rows where counts[ride.id]?.count == 1 {
            let current = RideWaitPresentation.resolve(rideID: ride.id, parkID: park.id, snapshot: snapshot,
                                                       refreshFailed: false, at: now)
            let wait: NativePlanWait
            if current.isCurrent && !ride.isOpen && !ride.reopenPending
                && (ride.status == .down || ride.status == .scheduled) {
                wait = ride.status == .down ? .down : .closed
            } else if ride.status == .open, ride.isOpen, !ride.reopenPending,
                      let value = current.waitMinutes, (0...240).contains(value) {
                wait = .posted(value)
            } else {
                wait = .unknown
            }
            states[ride.id] = wait
            ride.waitTime = wait.minutes
            if ride.location == nil || NativeDayPlanning.validLocation(ride.location) { eligible.append(ride) }
        }
        rides = eligible
        observations = states
    }

    subscript(id: Int) -> NativePlanWait { observations[id] ?? .unknown }

    func build(favorites: Set<Int>, day: NativeDayState, start: Date, end: Date) -> NativeDayRoute? {
        guard isLive else { return nil }
        return NativeDayPlanning.build(rides: rides, favoriteIDs: favorites, day: day, park: park,
                                       startAt: start, endAt: end, now: now)
    }
}

struct NativePlanOption: Equatable {
    let id: Int
    let name: String
    let wait: NativePlanWait
    let walkMinutes: Int
    let transferMinutes: Int?
    let interveningRides: Int
    /// After all intervening rides, their walks, and the fixed stop's arrival buffer.
    /// A negative value is minutes late. Nil means that arrival cannot be verified.
    let margin: Int?
}

struct NativePlanChoice: Equatable {
    let position: Int
    let isMustDo: Bool
    let savedWait: Int
    let keep: NativePlanOption
    let fixed: NativeDayCommitment?
    let departure: Date
    let swap: NativePlanOption?
    let proposedRoute: NativeDayRoute?
    let reason: String?
    var fixedName: String { fixed?.title ?? "Departure" }
    var deadline: Date { fixed?.startAt ?? departure }

    /// Ignore sub-minute clock movement, but never commit a different ride, wait,
    /// walk, order, or commitment than the guest just compared.
    func stillMatches(_ other: Self) -> Bool {
        guard let swap, let next = other.swap, let proposedRoute, let updated = other.proposedRoute,
              abs(updated.generatedAt.timeIntervalSince(proposedRoute.generatedAt)) <= 60 else { return false }
        return position == other.position && isMustDo == other.isMustDo
            && keep.id == other.keep.id && keep.wait == other.keep.wait && keep.walkMinutes == other.keep.walkMinutes
            && swap.id == next.id && swap.wait == next.wait && swap.walkMinutes == next.walkMinutes
            && swap.transferMinutes == next.transferMinutes && fixed == other.fixed && departure == other.departure
            && proposedRoute.stops.map(\.id) == updated.stops.map(\.id)
            && proposedRoute.stops.map(\.expectedWaitMinutes) == updated.stops.map(\.expectedWaitMinutes)
            && proposedRoute.stops.map(\.walkMinutes) == updated.stops.map(\.walkMinutes)
            && proposedRoute.commitments.map(\.commitment) == updated.commitments.map(\.commitment)
    }
}

struct NativePlanReview {
    static let waitJumpMinutes = 15
    let liveRoute: NativeDayRoute?
    let issue: String?
    let choice: NativePlanChoice?

    /// Evaluate the saved sequence as-is, then try one pair of slots at a time.
    /// No invocation of the optimizer is allowed during a refresh or acceptance.
    static func evaluate(_ session: NativePlanSession, day: NativeDayState, feed: NativePlanFeed) -> Self {
        let route = session.route
        guard feed.now < (day.visitEnd ?? route.endAt) else {
            return Self(liveRoute: nil, issue: "Your visit has ended. Edit your departure to plan more rides.", choice: nil)
        }
        guard feed.isLive else {
            return Self(liveRoute: nil, issue: "No fresh wait. Your order stays the same until you choose a change.", choice: nil)
        }
        let planner = OrderedVisit(session: session, day: day, feed: feed)
        let disrupted = route.stops.first { stop in
            guard planner.remaining.contains(stop.id) else { return false }
            switch feed[stop.id] {
            case .down, .closed: return true
            case let .posted(wait): return wait >= stop.expectedWaitMinutes + waitJumpMinutes
            case .unknown: return false
            }
        }
        let keep = planner.project(planner.steps, comparing: disrupted?.id)
        guard let disrupted, let keepLeg = keep.option,
              let index = planner.steps.firstIndex(of: .ride(disrupted.id)) else {
            return Self(liveRoute: keep.route, issue: keep.issue, choice: nil)
        }
        let fixed = planner.steps[index...].compactMap(\.commitment).first
        let position = planner.steps[...index].filter { $0.commitment == nil }.count
        let isMustDo = planner.required.contains(disrupted.id)
        func result(_ proposal: Projection? = nil, reason: String? = nil) -> Self {
            let choice = NativePlanChoice(position: position, isMustDo: isMustDo,
                savedWait: disrupted.expectedWaitMinutes, keep: keepLeg,
                fixed: fixed, departure: planner.endAt, swap: proposal?.option,
                proposedRoute: proposal?.route, reason: reason)
            return Self(liveRoute: keep.route, issue: keep.issue, choice: choice)
        }
        if keepLeg.wait.isInterrupted && isMustDo {
            return result(reason: "\(disrupted.rideName) is a must-do. Its reopening time is unknown.")
        }
        let later = planner.otherRideIDs(after: index)
        guard !later.isEmpty else {
            return result(reason: "There are no other selected rides left to swap.")
        }
        if later.allSatisfy({ feed[$0].isInterrupted }) {
            return result(reason: "None of your other remaining rides are operating. Their reopening times are unknown.")
        }
        var best: Projection?
        var rejection: String?
        for id in later.sorted() {
            guard let candidate = planner.rides[id], feed[id].minutes != nil else { continue }
            var trial = planner.steps
            trial[index] = .ride(candidate.id)
            if let other = trial.lastIndex(of: .ride(candidate.id)), other != index {
                if keepLeg.wait.isInterrupted { trial.remove(at: other) }
                else { trial[other] = .ride(disrupted.id) }
            } else if isMustDo {
                rejection = rejection ?? "There’s no later slot for your must-do \(disrupted.rideName)."
                continue
            }
            let alternative = planner.project(trial, comparing: candidate.id)
            guard let leg = alternative.option, let wait = leg.wait.minutes else {
                rejection = rejection ?? alternative.issue
                continue
            }
            guard alternative.route != nil else {
                if rejection == nil, let issue = alternative.issue {
                    rejection = "\(leg.name) has a \(wait) min posted wait and a \(leg.walkMinutes) min walk. \(issue)"
                }
                continue
            }
            if let existing = best?.option {
                if day.preferShortWalks == true && existing.walkMinutes != leg.walkMinutes {
                    if existing.walkMinutes < leg.walkMinutes { continue }
                } else if (existing.wait.minutes ?? 0) + existing.walkMinutes <= wait + leg.walkMinutes {
                    continue
                }
            }
            best = alternative
        }
        if let best { return result(best) }
        return result(reason: rejection ?? "No other remaining ride has a fresh posted wait. Refresh the park to check again.")
    }
}

private enum VisitStep: Equatable {
    case ride(Int)
    case fixed(NativeDayCommitment)

    var commitment: NativeDayCommitment? {
        if case let .fixed(item) = self { return item }
        return nil
    }
}

private struct Projection {
    let route: NativeDayRoute?
    let option: NativePlanOption?
    let issue: String?
}

/// Replay precisely the chosen itinerary, including fixed stops in their original
/// slots. Nothing may move past lunch, a show or a return window to make it fit.
private struct OrderedVisit {
    let saved: NativeDayRoute
    let startAt: Date
    let endAt: Date
    let feed: NativePlanFeed
    let rides: [Int: LiveRide]
    let remaining: Set<Int>
    let required: Set<Int>
    let steps: [VisitStep]
    let origin: (location: AttractionLocation?, label: String)

    init(session: NativePlanSession, day: NativeDayState, feed: NativePlanFeed) {
        saved = session.route
        startAt = day.visitStart ?? session.route.startAt
        endAt = day.visitEnd ?? session.route.endAt
        self.feed = feed
        rides = Dictionary(uniqueKeysWithValues: feed.rides.map { ($0.id, $0) })
        let requested = Set(day.mustDoIDs ?? [])
        remaining = session.favorites.union(requested).filter { day.progress[$0] == nil }
        required = requested.filter { day.progress[$0] == nil }
        origin = NativeDayPlanning.origin(for: day, rides: feed.rides, park: feed.park)
        var items: [VisitStep] = []
        var commitments = day.commitments.filter { $0.endAt > feed.now }.sorted { $0.startAt < $1.startAt }[...]
        for stop in saved.stops where remaining.contains(stop.id) {
            while let item = commitments.first, item.endAt <= stop.arriveAt {
                items.append(.fixed(item))
                commitments.removeFirst()
            }
            items.append(.ride(stop.id))
        }
        steps = items + commitments.map(VisitStep.fixed)
    }

    func otherRideIDs(after index: Int) -> Set<Int> {
        var ids = remaining
        for case .ride(let id) in steps[...index] { ids.remove(id) }
        return ids
    }

    func project(_ sequence: [VisitStep], comparing target: Int?) -> Projection {
        let start = max(feed.now, startAt)
        var cursor = start
        var location = origin.location
        var stops: [NativeDayRouteStop] = []
        var fixed: [NativeCommitmentStop] = []
        var totalWalk = 0
        var distance = 0.0
        var comparedWalk: Int?
        var interveningRides = 0
        var transfer: Int?
        var margin: Int?

        func result(_ issue: String?, route: NativeDayRoute? = nil) -> Projection {
            var option: NativePlanOption?
            if let target, let walk = comparedWalk, let ride = rides[target] {
                option = NativePlanOption(id: target, name: ride.name, wait: feed[target],
                                          walkMinutes: walk, transferMinutes: transfer,
                                          interveningRides: interveningRides, margin: margin)
            }
            return Projection(route: route, option: option, issue: issue)
        }
        func recordMargin(until deadline: Date, walk: Int?) -> Int {
            let minutes = Int(floor(deadline.timeIntervalSince(cursor) / 60))
            if comparedWalk != nil, margin == nil {
                margin = minutes
                transfer = walk
            }
            return minutes
        }
        for step in sequence {
            switch step {
            case .ride(let id):
                guard let ride = rides[id] else {
                    let name = saved.stops.first { $0.id == id }?.rideName ?? "Ride #\(id)"
                    return result("No fresh wait for \(name). Refresh the park before changing this stop.")
                }
                let walk = DayPlanner.walkingLeg(from: location, to: ride.location)
                if target == id { comparedWalk = walk.minutes }
                else if comparedWalk != nil && margin == nil { interveningRides += 1 }
                guard let wait = feed[id].minutes else {
                    if feed[id].isInterrupted {
                        return result("\(ride.name) is \(feed[id].label.lowercased()). Its reopening time is unknown.")
                    }
                    return result("No fresh wait for \(ride.name). Refresh the park before changing this stop.")
                }
                let arrival = cursor.addingTimeInterval(Double(walk.minutes) * 60)
                let experience = arrival.addingTimeInterval(Double(wait) * 60)
                let duration = DayPlanner.experienceMinutes(for: ride.name)
                cursor = experience.addingTimeInterval(Double(duration) * 60)
                let stop = DayPlanStop(rideID: id, rideName: ride.name, land: ride.land, sequence: stops.count + 1,
                                       arriveAt: arrival, experienceAt: experience, completeAt: cursor,
                                       walkMinutes: walk.minutes, distanceMiles: walk.miles,
                                       expectedWaitMinutes: wait, experienceMinutes: duration)
                stops.append(NativeDayRouteStop(stop, sequence: stop.sequence))
                totalWalk += walk.minutes
                distance += walk.miles
                location = ride.location
            case .fixed(let item):
                guard item.startAt >= startAt, item.endAt <= endAt else {
                    return result("\(item.title) falls outside your visit window.")
                }
                guard item.startAt >= feed.now else {
                    return result("\(item.title) is in progress. Check the next ride after it ends.")
                }
                let walk = DayPlanner.walkingLeg(from: location, to: item.location)
                let leaveBy = item.startAt.addingTimeInterval(-Double(walk.minutes + item.bufferMinutes) * 60)
                let spare = recordMargin(until: leaveBy, walk: walk.minutes)
                guard spare >= 0 else {
                    let time = ParkTimeFormatter.time(item.startAt, timeZone: feed.park.timeZone)
                    let late = -spare - item.bufferMinutes
                    if late > 0 {
                        let buffer = item.bufferMinutes > 0 ? " That also loses the \(item.bufferMinutes) min arrival buffer." : ""
                        return result("After the \(walk.minutes) min walk to \(item.title), you’d arrive \(late) min after its \(time) start.\(buffer)")
                    }
                    return result("The \(walk.minutes) min walk to \(item.title) leaves you \(-spare) min short of its \(item.bufferMinutes) min arrival buffer.")
                }
                fixed.append(NativeCommitmentStop(commitment: item, leaveBy: leaveBy,
                    transferMinutes: walk.minutes, transferDistanceMiles: walk.miles, warnings: []))
                cursor = item.endAt
                totalWalk += walk.minutes
                distance += walk.miles
                location = item.location
            }
        }
        let spare = recordMargin(until: endAt, walk: nil)
        guard spare >= 0 else {
            let time = ParkTimeFormatter.time(endAt, timeZone: feed.park.timeZone)
            return result("You’d finish \(-spare) min after your \(time) departure.")
        }
        let scheduled = Set(stops.map(\.id))
        if let id = required.subtracting(scheduled).min() {
            let name = rides[id]?.name ?? "Ride #\(id)"
            return result("Your must-do \(name) isn’t scheduled. It needs a fresh wait and time before departure.")
        }
        let other = remaining.subtracting(scheduled)
        let missing = other.filter { rides[$0] == nil }
        let unavailable = other.subtracting(missing).filter { feed[$0].minutes == nil }
        let route = NativeDayRoute(generatedAt: feed.now, startAt: startAt, endAt: endAt,
            startLabel: origin.label, stops: stops, commitments: fixed,
            cutRideIDs: other.subtracting(unavailable).subtracting(missing).sorted(),
            unavailableRideIDs: unavailable.sorted(), missingRideIDs: missing.sorted(),
            remainingRideCount: remaining.count, availableMinutes: Int(endAt.timeIntervalSince(start) / 60),
            plannedMinutes: Int(ceil(cursor.timeIntervalSince(start) / 60)), walkMinutes: totalWalk, distanceMiles: distance)
        guard route.isValid else { return result("The remaining route cannot be verified.") }
        return result(nil, route: route)
    }
}
