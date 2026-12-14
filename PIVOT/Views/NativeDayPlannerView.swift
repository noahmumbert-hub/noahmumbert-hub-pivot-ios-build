import SwiftUI

struct NativeDayPlannerView: View {
    @Environment(\.pivotAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.pivotScreenIsActive) private var isActive
    @EnvironmentObject private var dashboard: DashboardStore
    private var park: FloridaPark? { dashboard.selectedPark }
    @ObservedObject var experience: NativeDayExperienceStore
    let onChoosePark: () -> Void

    @State private var constraintText = ""
    @State private var constraintPreview: NativePlanConstraints?
    @State private var previewBase: NativeDayState?
    @State private var previewedOrder: NativeDayRoute?
    @State private var constraintFeedback: String?
    @State private var showFavorites = false
    @State private var showCommitment = false
    @State private var showWindow = false
    @State private var showPack = false
    @State private var removePack = false
    @State private var message: String?

    private var actionLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            VStack(alignment: .leading, spacing: PivotLayout.sectionSpacing) {
                if let park {
                    content(park: park, now: context.date)
                } else {
                    Button(action: onChoosePark) {
                        VStack(alignment: .leading, spacing: 8) {
                            PivotSectionTitle("Your day")
                            Label("Choose a park to build your day", systemImage: "map")
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).pivotCard()
                    }.buttonStyle(.plain)
                }
            }
        }
        .onChange(of: park?.id) { _, _ in
            constraintText = ""; constraintPreview = nil; constraintFeedback = nil
            message = nil; showFavorites = false; showCommitment = false; showWindow = false; showPack = false
        }
    }

    @ViewBuilder
    private func content(park: FloridaPark, now: Date) -> some View {
        let current = dashboard.snapshot.flatMap { $0.parkId == park.id ? $0 : nil }
        let day = experience.state(for: park, at: now)
        let favorites = experience.favorites(for: park)
        let session = experience.plan(for: park, at: now)
        let window = visitWindow(park: park, snapshot: current, day: day, now: now)
        let feed = currentFeed(park, at: now)
        let draft = session == nil && isActive && !showFavorites
            ? feed.build(favorites: favorites, day: day, start: window.start, end: window.end) : nil
        let review = session.map { NativePlanReview.evaluate($0, day: day, feed: feed) }
        let route = review?.liveRoute ?? draft
        let displayed = route ?? session?.route
        let pack = experience.pack(for: park)

        VStack(alignment: .leading, spacing: PivotLayout.sectionSpacing) {
            if let session, let review {
                changes(session, review: review, day: day, park: park, feed: feed)
            }
            if let message, message != experience.storageMessage {
                Text(message).font(.callout).foregroundStyle(accent).accessibilityAddTraits(.updatesFrequently)
            }
            if let warning = experience.storageMessage {
                Label(warning, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Color.pivotWarning)
            }
            VStack(alignment: .leading, spacing: 4) {
                PivotSectionTitle("Your day")
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Label(favorites.count == 1 ? "1 favorite ride" : "\(favorites.count) favorite rides", systemImage: "star")
                        .font(.subheadline.bold())
                    if !typeSize.isAccessibilitySize { Spacer() }
                    Button { showFavorites = true } label: {
                        Text(favorites.isEmpty ? "Choose" : "Edit").pivotTouchTarget()
                    }
                    .disabled(current == nil && pack == nil && favorites.isEmpty)
                    .accessibilityIdentifier("native-day-favorites")
                }.frame(minHeight: 44)
                Divider()
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 12) {
                        Button("Edit visit times") { showWindow = true }.buttonStyle(PivotTextButtonStyle())
                        startPicker(park: park, rides: current?.rides ?? [], day: day, now: now)
                        Text("Times use \(park.timeZone.identifier). Choose a starting point manually. Land centers and walking times are approximate.")
                            .font(.caption).foregroundStyle(Color.pivotMuted)
                    }.padding(.top, 8)
                } label: {
                    layout {
                        Text("Visit & starting point")
                        if !typeSize.isAccessibilitySize { Spacer() }
                        Text("\(time(window.start, park))–\(time(window.end, park))")
                            .font(.caption).foregroundStyle(Color.pivotMuted)
                    }.font(.subheadline).fixedSize(horizontal: false, vertical: true).frame(minHeight: 44)
                }
                Divider()
                constraintEditor(park: park, rides: feed.isLive ? feed.rides : current?.rides ?? [], day: day, window: window,
                                 favorites: favorites, now: now, route: feed.isLive ? displayed : nil)
            }.tint(accent).pivotCard(padding: PivotLayout.gutter)

            if let displayed {
                routeCard(displayed, park: park, day: day, feed: feed, favorites: favorites, timed: route != nil)
            } else {
                Label(dashboard.isRefreshing ? "Checking current conditions…" : "Current route unavailable", systemImage: "wifi.exclamationmark")
                    .font(.headline)
                Text("Live planning resumes after a fresh park update. Your day progress and fixed stops remain editable. Open a saved day pack below for its saved route and reference details.")
                    .font(.subheadline).foregroundStyle(Color.pivotMuted)
            }
            if let route {
                ForEach(route.commitments) { stop in
                    ForEach(stop.warnings, id: \.self) { warning in
                        Label("\(stop.commitment.title): \(warning)", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(Color.pivotWarning)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                DisclosureGroup("Fixed stops · \(day.commitments.count)") {
                    commitments(park: park, day: day, route: route, window: window, now: now).padding(.top, 8)
                }
                Divider()
                DisclosureGroup((day.mustDoIDs ?? []).isEmpty ? "All favorites & progress" : "Favorites, must-dos & progress") {
                    progress(park: park, rides: current?.rides ?? [], savedRides: pack?.rides ?? [], favorites: favorites.union(day.mustDoIDs ?? []), day: day, now: now).padding(.top, 8)
                }
                Divider()
                DisclosureGroup("Crowds & predicted waits") {
                    VStack(spacing: 8) {
                        NativeParkCrowdOverview()
                        Divider()
                        NativePlanWaitForecasts()
                    }.padding(.vertical, 8)
                }
                Divider()
                DisclosureGroup("Offline day pack") {
                    offlineCard(park: park, snapshot: current, route: route, pack: pack, sourceIsLive: feed.isLive, now: now).padding(.top, 8)
                }
            }
            .padding(.horizontal, PivotLayout.gutter)
            .padding(.vertical, 6)
            .pivotCard(padding: 0)
        }
        .disclosureGroupStyle(PivotDisclosureStyle())
        .onChange(of: session) { _, _ in constraintPreview = nil }
        .onChange(of: favorites) { _, _ in constraintPreview = nil }
        .onChange(of: draft, initial: true) { _, first in
            guard let first else { return }
            do { try experience.remember(first, day: day, favorites: favorites, park: park, now: now) }
            catch { message = "This order is only held in memory. It may be lost when you close the app." }
        }
        .sheet(isPresented: $showFavorites) {
            NativeFavoriteSelectionView(park: park, savedRides: pack?.rides ?? [], experience: experience)
        }
        .sheet(isPresented: $showCommitment) {
            NativeCommitmentEditor(park: park, rides: current?.rides ?? [], now: now, experience: experience)
        }
        .sheet(isPresented: $showWindow) {
            NativeVisitWindowEditor(park: park, start: window.start, end: window.end, experience: experience)
        }
        .sheet(isPresented: $showPack) {
            if let saved = experience.pack(for: park) { NativeOfflineDayPackView(pack: saved) }
        }
        .confirmationDialog("Remove this park’s saved offline pack?", isPresented: $removePack, titleVisibility: .visible) {
            Button("Remove saved pack", role: .destructive) {
                perform { try experience.removePack(for: park); message = "Saved pack removed." }
            }
            Button("Cancel", role: .cancel) { }
        }
    }

    private func currentFeed(_ park: FloridaPark, at now: Date) -> NativePlanFeed {
        NativePlanFeed(park: park, snapshot: dashboard.snapshot,
                       sourceIsLive: dashboard.selectedPark == park && dashboard.feedHealth(at: now).isLive, now: now)
    }

    @ViewBuilder
    private func changes(_ session: NativePlanSession, review: NativePlanReview, day: NativeDayState,
                         park: FloridaPark, feed: NativePlanFeed) -> some View {
        if session.undoRoute != nil {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Stop swapped", systemImage: "checkmark.circle.fill")
                        .font(.headline).accessibilityIdentifier("plan-swapped")
                    if let next = session.route.stops.first(where: { day.progress[$0.id] == nil }) {
                        Text("Next ride · \(next.rideName)").font(.subheadline)
                            .accessibilityIdentifier("plan-after-swap")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Undo") {
                    guard dashboard.selectedPark == park else { return }
                    perform { try experience.undoSwap(in: session, park: park, now: Date()) }
                }
                .buttonStyle(.bordered).controlSize(.large).fixedSize()
                .accessibilityIdentifier("plan-undo")
            }.tint(accent).pivotCard(padding: 12)
        }
        if let choice = review.choice, let checked = feed.checkedAt {
            NativePlanChoiceCard(choice: choice, park: park, checkedAt: checked) {
                perform { try experience.accept(choice, in: session, feed: currentFeed(park, at: Date())) }
            }
            .id(choice.keep.id)
        } else if let issue = review.issue {
            VStack(alignment: .leading, spacing: 6) {
                Label(feed.isLive ? "Order unchanged" : "Saved plan", systemImage: feed.isLive ? "clock" : "wifi.slash")
                    .font(.headline)
                Text(issue).font(.subheadline).accessibilityIdentifier("plan-unavailable")
                if !feed.isLive {
                    Text("Saved \(time(session.route.generatedAt, park)) · Timing unverified")
                        .font(.caption).foregroundStyle(.secondary)
                    if feed.now < (day.visitEnd ?? session.route.endAt) {
                        Button {
                            Task { await dashboard.refreshNow() }
                        } label: {
                            Label("Refresh waits", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered).controlSize(.large).tint(accent)
                        .disabled(dashboard.isRefreshing)
                        .accessibilityIdentifier("plan-refresh")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pivotCard()
        }
    }

    @ViewBuilder
    private func constraintEditor(park: FloridaPark, rides: [LiveRide], day: NativeDayState,
                                  window: (start: Date, end: Date), favorites: Set<Int>, now: Date,
                                  route: NativeDayRoute?) -> some View {
        DisclosureGroup("Plan with constraints") {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Must do [ride], lunch at 1, avoid backtracking, leave by 5", text: $constraintText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Day constraints")
                    .onChange(of: constraintText) { _, _ in constraintPreview = nil; constraintFeedback = nil }
                Button(constraintText.isEmpty ? "Preview updated order" : "Preview changes") {
                    do {
                        let request = constraintText.isEmpty
                            ? NativePlanConstraints(day: day, reasons: ["Recalculate the remaining route with current waits."])
                            : try NativePlanConstraints.parse(constraintText, day: day, rides: rides, park: park,
                                                              start: window.start, end: window.end, now: now)
                        let feed = currentFeed(park, at: Date())
                        let draft = feed.build(favorites: favorites, day: request.day,
                            start: request.day.visitStart ?? window.start, end: request.day.visitEnd ?? window.end)
                        let review = draft.map {
                            NativePlanReview.evaluate(NativePlanSession(favorites: favorites, route: $0),
                                                      day: request.day, feed: feed)
                        }
                        previewedOrder = review?.liveRoute
                        constraintFeedback = review?.issue
                        constraintPreview = request
                        previewBase = day
                    } catch {
                        constraintPreview = nil
                        constraintFeedback = error.localizedDescription
                    }
                }.disabled(constraintText.isEmpty && route == nil)
                if let preview = constraintPreview, day == previewBase {
                    ForEach(Array(preview.reasons.enumerated()), id: \.offset) { entry in
                        Text(entry.element).font(.subheadline)
                    }
                    if let next = previewedOrder, let route {
                        let previous = route.stops.filter { day.progress[$0.id] == nil }.map(\.id)
                        Text(previous == next.stops.map(\.id) ? "Ride order stays the same." :
                                "Updated order: " + (next.stops.isEmpty ? "No rides fit." : next.stops.map(\.rideName).joined(separator: " → ")))
                            .font(.subheadline)
                        ForEach(next.cutRideIDs + next.unavailableRideIDs + next.missingRideIDs, id: \.self) { id in
                            let name = rides.first { $0.id == id }?.name ?? "Ride #\(id)"
                            Text(next.cutRideIDs.contains(id) ? "\(name) does not fit before a fixed stop or departure." :
                                    "\(name) has no eligible live wait for this route.").font(.caption)
                        }
                        Button("Apply to this visit") {
                            perform {
                                let feed = currentFeed(park, at: Date())
                                guard experience.state(for: park, at: feed.now) == day,
                                      experience.favorites(for: park) == favorites else {
                                    throw NativeDayExperienceError.outdatedPlan
                                }
                                let plan = NativePlanSession(favorites: favorites, route: next)
                                let current = NativePlanReview.evaluate(plan, day: preview.day, feed: feed)
                                guard let checked = current.liveRoute, current.choice == nil else {
                                    constraintPreview = nil
                                    throw NativeDayExperienceError.outdatedPlan
                                }
                                try experience.applyConstraints(preview, park: park, now: feed.now, previewedRoute: checked)
                                constraintText = ""; constraintPreview = nil; message = "Visit updated."
                            }
                        }
                    } else {
                        if route == nil { Text("Route feasibility needs a fresh park update.").font(.caption) }
                        if !constraintText.isEmpty {
                            Button("Save constraints without reordering") {
                                perform {
                                    try experience.applyConstraints(preview, park: park, now: now)
                                    constraintText = ""; constraintPreview = nil; message = "Visit updated."
                                }
                            }
                        }
                    }
                }
                if let constraintFeedback { Text(constraintFeedback).font(.callout).accessibilityAddTraits(.updatesFrequently) }
                if !(day.mustDoIDs ?? []).isEmpty || day.preferShortWalks == true {
                    let names = (day.mustDoIDs ?? []).map { id in rides.first { $0.id == id }?.name ?? "Ride #\(id)" }
                    if !names.isEmpty { Text("Must do: " + names.joined(separator: ", ")).font(.caption) }
                    if day.preferShortWalks == true { Text("Shorter walking legs preferred").font(.caption) }
                    Button("Clear ride priorities and walking preference") {
                        perform { try experience.clearRoutePreferences(park: park, now: now) }
                    }
                }
            }.buttonStyle(PivotTextButtonStyle()).padding(.top, 8)
        }
    }

    private func visitWindow(park: FloridaPark, snapshot: LiveParkSnapshot?, day: NativeDayState, now: Date) -> (start: Date, end: Date) {
        if let start = day.visitStart, let end = day.visitEnd { return (start, end) }
        if let route = experience.plan(for: park, at: now)?.route { return (route.startAt, route.endAt) }
        return NativeDayPlanning.defaultWindow(park: park, hours: snapshot?.parkHours, at: now)
    }

    private func startPicker(park: FloridaPark, rides: [LiveRide], day: NativeDayState, now: Date) -> some View {
        let located = uniqueRides(rides).filter { $0.radarEligible && NativeDayPlanning.validLocation($0.location) }
            .sorted { $0.name < $1.name }
        let lands = Set(located.map(\.land)).sorted()
        let choices = Set(["entrance"] + located.map { "ride:\($0.id)" } + lands.map { "land:\($0)" })
        let selected = day.lastCompletedID.map { "ride:\($0)" } ?? day.start
        return Picker("Start from", selection: Binding(get: { selected }, set: { value in
            perform { try experience.setStart(value, park: park, now: now) }
        })) {
            Text("Park entrance").tag("entrance")
            if !choices.contains(selected) {
                Text(day.lastCompletedID == nil ? "Saved start unavailable · entrance fallback"
                     : "Last completed ride · location unknown").tag(selected)
            }
            Section("Reviewed ride location") {
                ForEach(located) { ride in Text(ride.name).tag("ride:\(ride.id)") }
            }
            Section("Approximate land center") {
                ForEach(lands, id: \.self) { land in Text(land).tag("land:\(land)") }
            }
        }.tint(accent).accessibilityIdentifier("native-day-start")
    }

    private func commitments(park: FloridaPark, day: NativeDayState, route: NativeDayRoute?,
                             window: (start: Date, end: Date), now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            actionLayout {
                Text("Keep time for").font(.headline)
                if !typeSize.isAccessibilitySize { Spacer() }
                Button { showCommitment = true } label: {
                    Text("Add stop").pivotTouchTarget()
                }.accessibilityIdentifier("native-day-add-stop")
            }
            Text("Add shows from Shows, or reserve lunch and manual return windows. Nothing is booked.")
                .font(.caption).foregroundStyle(Color.pivotMuted)
            if day.commitments.isEmpty { Text("No fixed stops yet").font(.subheadline).foregroundStyle(Color.pivotMuted) }
            ForEach(day.commitments.sorted { $0.startAt < $1.startAt }) { item in
                VStack(alignment: .leading, spacing: 6) {
                    actionLayout {
                        Text(item.title).font(.subheadline.bold())
                        if !typeSize.isAccessibilitySize { Spacer() }
                        Button("Remove", role: .destructive) {
                            perform { try experience.removeCommitment(id: item.id, park: park, now: now) }
                        }.font(.caption).buttonStyle(PivotTextButtonStyle()).accessibilityLabel("Remove \(item.title)")
                    }
                    Text("\(time(item.startAt, park))–\(time(item.endAt, park)) · \(item.bufferMinutes) min early")
                        .font(.caption).foregroundStyle(Color.pivotMuted)
                    if let scheduled = route?.commitments.first(where: { $0.id == item.id }) {
                        Text("Leave by \(time(scheduled.leaveBy, park)) · reserve \(scheduled.transferMinutes) min walking")
                            .font(.caption)
                        ForEach(scheduled.warnings, id: \.self) { Text($0).font(.caption).foregroundStyle(Color.pivotWarning) }
                    } else if item.endAt <= now {
                        Text("This stop has ended").font(.caption).foregroundStyle(Color.pivotMuted)
                    } else if item.startAt >= window.end || item.endAt <= window.start {
                        Text("Outside your visit window").font(.caption).foregroundStyle(Color.pivotWarning)
                    } else {
                        Text("Walking and timing check needs a fresh park update").font(.caption).foregroundStyle(Color.pivotMuted)
                    }
                    if item.location == nil { Text("Location unspecified; route reserves a conservative transfer").font(.caption).foregroundStyle(Color.pivotMuted) }
                    if let note = item.note { Text(note).font(.caption).foregroundStyle(Color.pivotMuted) }
                }
                if item.id != day.commitments.sorted(by: { $0.startAt < $1.startAt }).last?.id { Divider() }
            }
        }.padding(.bottom, 8)
    }

    private func progress(park: FloridaPark, rides: [LiveRide], savedRides: [NativeOfflineRide], favorites: Set<Int>,
                          day: NativeDayState, now: Date) -> some View {
        let names = nameLookup(rides: rides, saved: savedRides)
        let ids = favorites.sorted { (names[$0] ?? "\($0)") < (names[$1] ?? "\($1)") }
        let done = ids.filter { day.progress[$0] == .done }.count
        let skipped = ids.filter { day.progress[$0] == .skip }.count
        return VStack(alignment: .leading, spacing: 12) {
            Text("Today’s progress").font(.headline).accessibilityIdentifier("native-day-progress")
            Text("\(done) done · \(skipped) skipped · \(ids.count - done - skipped) remaining")
                .font(.subheadline).foregroundStyle(accent)
            Text("Done and Skip apply to this park day only. Undo makes a ride eligible again. Preview an updated order to add it to the route.")
                .font(.caption).foregroundStyle(Color.pivotMuted)
            if ids.isEmpty { Text("Choose favorite rides to begin").font(.subheadline) }
            ForEach(ids, id: \.self) { id in
                VStack(alignment: .leading, spacing: 8) {
                    Text(names[id] ?? "Saved favorite #\(id)").font(.subheadline.bold())
                    if day.mustDoIDs?.contains(id) == true { mustDoLabel }
                    actionLayout {
                        if let state = day.progress[id] {
                            Label(state == .done ? "Done" : "Skipped", systemImage: state == .done ? "checkmark.circle.fill" : "forward.end")
                                .font(.caption).foregroundStyle(accent)
                            if !typeSize.isAccessibilitySize { Spacer() }
                            Button("Undo") { perform { try experience.setProgress(nil, rideID: id, park: park, now: now) } }
                                .accessibilityLabel("Undo \(names[id] ?? "favorite")")
                                .accessibilityIdentifier("progress-undo-\(id)")
                        } else {
                            Button("Done") { perform { try experience.setProgress(.done, rideID: id, park: park, now: now) } }
                                .accessibilityLabel("Mark \(names[id] ?? "favorite") done")
                                .accessibilityIdentifier("progress-done-\(id)")
                            if !typeSize.isAccessibilitySize { Spacer() }
                            Button("Skip today") { perform { try experience.setProgress(.skip, rideID: id, park: park, now: now) } }
                                .accessibilityLabel("Skip \(names[id] ?? "favorite") today")
                                .accessibilityIdentifier("progress-skip-\(id)")
                        }
                    }.buttonStyle(.bordered).controlSize(.large)
                }.padding(.vertical, 4)
                if id != ids.last { Divider() }
            }
        }.padding(.bottom, 8)
    }

    private var mustDoLabel: some View {
        Label("Must-do", systemImage: "star.fill").font(.caption.bold()).foregroundStyle(accent)
    }

    private func routeCard(_ route: NativeDayRoute, park: FloridaPark, day: NativeDayState,
                           feed: NativePlanFeed, favorites: Set<Int>, timed: Bool) -> some View {
        let names = nameLookup(rides: feed.rides, saved: experience.pack(for: park)?.rides ?? [])
        let now = feed.now
        let selected = favorites.union(day.mustDoIDs ?? [])
        let remaining = route.stops.filter { selected.contains($0.id) && day.progress[$0.id] == nil }
        return VStack(alignment: .leading, spacing: 14) {
            PivotSectionTitle("Remaining route")
            if timed {
                if !remaining.isEmpty {
                    let count = remaining.count == 1 ? "1 ride" : "\(remaining.count) rides"
                    Text("\(count) · about \(route.plannedMinutes) min · \(route.walkMinutes) min walking")
                        .font(.subheadline).foregroundStyle(accent)
                    Text("Starts from \(route.startLabel)").font(.caption).foregroundStyle(Color.pivotMuted)
                }
                if let next = route.commitments.first {
                    Text("\(next.commitment.title) at \(time(next.commitment.startAt, park)) · leave by \(time(next.leaveBy, park))")
                        .font(.subheadline.weight(.medium)).accessibilityIdentifier("plan-next-fixed")
                }
            } else {
                Text("Saved order · \(time(route.generatedAt, park)) · Timing unverified")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if now >= (day.visitEnd ?? route.endAt) { Text("Your visit window has ended. Edit it to plan more rides.").font(.callout).foregroundStyle(Color.pivotWarning) }
            else if route.remainingRideCount == 0 {
                Text(selected.isEmpty
                     ? "Star a ride in Waits or choose favorites above to build your route."
                     : "All your rides are done or skipped. Add a favorite or undo a choice in Today’s progress.")
                    .font(.subheadline).foregroundStyle(Color.pivotMuted)
            }
            if timed && !route.cutRideIDs.isEmpty {
                Text("Off this route: \(route.cutRideIDs.map { names[$0] ?? "#\($0)" }.joined(separator: ", "))")
                    .font(.callout).foregroundStyle(Color.pivotWarning)
                Text("Open Plan with constraints to preview a new order.").font(.footnote).foregroundStyle(.secondary)
            }
            if timed && !route.unavailableRideIDs.isEmpty {
                Text("Currently unavailable or missing a posted wait: \(route.unavailableRideIDs.map { names[$0] ?? "#\($0)" }.joined(separator: ", "))")
                    .font(.callout).foregroundStyle(Color.pivotWarning)
            }
            if timed && !route.missingRideIDs.isEmpty {
                Text(route.missingRideIDs.count == 1
                     ? "One favorite is missing from this feed. It stays saved and unfinished."
                     : "\(route.missingRideIDs.count) favorites are missing from this feed. They stay saved and unfinished.")
                    .font(.caption).foregroundStyle(Color.pivotWarning)
            }
            ForEach(Array(remaining.enumerated()), id: \.element.id) { index, stop in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(index + 1). \(stop.rideName)").font(.headline)
                        .accessibilityIdentifier("plan-ride-\(stop.id)")
                    if day.mustDoIDs?.contains(stop.id) == true {
                        mustDoLabel.accessibilityIdentifier("plan-must-do-\(stop.id)")
                    }
                    if timed {
                        Text("Live · \(stop.expectedWaitMinutes) min posted wait · \(stop.walkMinutes) min walk")
                            .font(.subheadline).accessibilityIdentifier("plan-live-\(stop.id)")
                        Text("Ride about \(time(stop.experienceAt, park)) · done about \(time(stop.completeAt, park))")
                            .font(.caption).foregroundStyle(Color.pivotMuted)
                    } else {
                        switch feed[stop.id] {
                        case .down, .closed: Text("Live · \(feed[stop.id].label)").font(.subheadline.bold())
                        case .posted: Text("Live · \(feed[stop.id].label)").font(.subheadline)
                        case .unknown: Text("No fresh wait").font(.subheadline)
                        }
                        Text("Saved wait \(stop.expectedWaitMinutes) min · \(stop.walkMinutes) min walk")
                            .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("plan-saved-\(stop.id)")
                    }
                    actionLayout {
                        Button("Done") { perform { try experience.setProgress(.done, rideID: stop.rideID, park: park, now: now) } }
                            .accessibilityLabel("Mark \(stop.rideName) done")
                        if !typeSize.isAccessibilitySize { Spacer() }
                        Button("Skip today") { perform { try experience.setProgress(.skip, rideID: stop.rideID, park: park, now: now) } }
                            .accessibilityLabel("Skip \(stop.rideName) today")
                    }.buttonStyle(.bordered).controlSize(.large).padding(.top, 6)
                }
                if stop.id != remaining.last?.id { Divider() }
            }
            DisclosureGroup("How this route works") {
                Text("Walks and ride durations are estimates. Unknown stop locations reserve 15 minutes. A closure or a wait increase of 15 minutes prompts a comparison. Only a tap changes your order.")
                    .font(.caption).foregroundStyle(Color.pivotMuted).padding(.top, 6)
            }.font(.caption)
        }.pivotCard().accessibilityElement(children: .contain).accessibilityIdentifier("native-day-route")
    }

    private func offlineCard(park: FloridaPark, snapshot: LiveParkSnapshot?, route: NativeDayRoute?,
                             pack: NativeOfflineDayPack?, sourceIsLive: Bool, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Offline day pack").font(.headline)
            Text("Save a copy of the route, fixed stops, progress, showtimes, ride reference details, and posted waits. Changes enter this pack only when you save again.")
                .font(.caption).foregroundStyle(Color.pivotMuted)
            Button(pack == nil ? "Save day pack" : "Update saved pack") {
                guard let snapshot else { return }
                perform {
                    try experience.savePack(snapshot: snapshot, park: park, route: route, sourceIsLive: sourceIsLive, now: now)
                    message = "Day pack saved on this device. It opens without a connection."
                }
            }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!sourceIsLive || snapshot == nil)
                .accessibilityIdentifier("native-day-save-pack")
            if let pack {
                Text("Saved \(ParkTimeFormatter.dateTime(pack.savedAt, timeZone: park.timeZone)) · visit \(pack.localDay)")
                    .font(.caption).foregroundStyle(Color.pivotMuted)
                Text("Saved waits are never live. Schedules and operating conditions may change. No offline reopening forecasts.")
                    .font(.caption).foregroundStyle(Color.pivotWarning)
                Button("Open saved day pack") { showPack = true }.buttonStyle(.bordered).controlSize(.large)
                    .accessibilityIdentifier("native-day-open-pack")
                Button("Remove saved pack", role: .destructive) { removePack = true }.font(.caption).buttonStyle(PivotTextButtonStyle())
            } else {
                Text("Save while connected before your visit. Up to 2 MB per park, 24 MB total; saved packs are not automatically replaced.")
                    .font(.caption).foregroundStyle(Color.pivotMuted)
                if experience.hasPackFile(for: park) {
                    Button("Remove unreadable saved pack", role: .destructive) { removePack = true }
                        .font(.caption).buttonStyle(PivotTextButtonStyle())
                }
            }
        }.padding(.bottom, 8)
    }

    private func time(_ value: Date, _ park: FloridaPark) -> String { ParkTimeFormatter.time(value, timeZone: park.timeZone) }
    private func perform(_ action: () throws -> Void) { do { message = nil; try action() } catch { message = error.localizedDescription } }
    private func uniqueRides(_ rides: [LiveRide]) -> [LiveRide] {
        var seen: Set<Int> = []; return rides.filter { seen.insert($0.id).inserted }
    }
    private func nameLookup(rides: [LiveRide], saved: [NativeOfflineRide]) -> [Int: String] {
        var names: [Int: String] = [:]
        for ride in saved { names[ride.id] = ride.name }
        for ride in rides { names[ride.id] = ride.name }
        return names
    }
}

private struct NativeFavoriteSelectionView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: DashboardStore
    let park: FloridaPark
    let savedRides: [NativeOfflineRide]
    @ObservedObject var experience: NativeDayExperienceStore
    @State private var query = ""

    private var options: [(id: Int, name: String, land: String)] {
        var rides: [Int: (id: Int, name: String, land: String)] = [:]
        let favorites = experience.favorites(for: park)
        for ride in savedRides {
            guard favorites.contains(ride.id) || !NativeRetiredAttractions.excludes(
                parkID: park.id, rideID: ride.id, name: ride.name) else { continue }
            rides[ride.id] = (ride.id, ride.name, ride.land)
        }
        if store.snapshot?.parkId == park.id {
            for ride in store.reviewedRides { rides[ride.id] = (ride.id, ride.name, ride.land) }
        }
        for id in favorites where rides[id] == nil {
            rides[id] = (id, "Saved favorite #\(id) · not in current feed", "")
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return rides.values.filter { trimmed.isEmpty || "\($0.name) \($0.land)".localizedCaseInsensitiveContains(trimmed) }
            .sorted { $0.name < $1.name }
    }

    var body: some View {
        NavigationStack {
            ActiveScreenTimeline(every: 15) { date in
                List {
                    Section {
                        Text("Favorites stay saved until you deselect them. Missing feed entries are kept. Mark rides Done or Skip on the Plan tab for today only.")
                            .font(.caption).foregroundStyle(Color.pivotMuted)
                    }
                    ForEach(options, id: \.id) { ride in
                        let current = RideWaitPresentation.resolve(rideID: ride.id, parkID: park.id,
                            snapshot: store.snapshot, refreshFailed: store.errorMessage != nil, at: date)
                        let status = NativeRetiredAttractions.excludes(parkID: park.id, rideID: ride.id, name: ride.name)
                            ? "Retired · saved favorite" : current.title
                        Toggle(isOn: Binding(get: { experience.favorites(for: park).contains(ride.id) }, set: {
                            experience.setFavorite($0, rideID: ride.id, park: park)
                        })) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(ride.name).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                                Text([ride.land, status].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(Color.pivotMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("favorite-ride-\(ride.id)")
                        .accessibilityLabel([ride.name, ride.land, status].filter { !$0.isEmpty }.joined(separator: ". "))
                    }
                }
                .pivotFormStyle()
            }
            .searchable(text: $query, prompt: "Find a ride")
            .navigationTitle("Favorite rides")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
#if DEBUG
        .modifier(PivotUITestTypeSize(probeIdentifier: "Favorite search body size"))
#endif
    }
}

private struct NativeVisitWindowEditor: View {
    @Environment(\.dismiss) private var dismiss
    let park: FloridaPark
    @ObservedObject var experience: NativeDayExperienceStore
    @State private var start: Date
    @State private var end: Date
    @State private var error: String?

    init(park: FloridaPark, start: Date, end: Date, experience: NativeDayExperienceStore) {
        self.park = park; self.experience = experience
        _start = State(initialValue: start); _end = State(initialValue: end)
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Arrival", selection: $start)
                DatePicker("Departure", selection: $end)
                Text("Times are in \(park.timeZone.identifier). Choose the following date explicitly for an overnight visit. Planning uses at most 14 hours per segment.")
                    .font(.caption)
                if let error { Text(error).foregroundStyle(Color.pivotWarning) }
            }.environment(\.timeZone, park.timeZone)
                .pivotFormStyle()
                .navigationTitle("Visit window")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            do { try experience.setVisitWindow(start: start, end: end, park: park); dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                }
        }
    }
}

private struct NativeCommitmentEditor: View {
    @Environment(\.dismiss) private var dismiss
    let park: FloridaPark
    let rides: [LiveRide]
    @ObservedObject var experience: NativeDayExperienceStore
    @State private var kind = NativeCommitmentKind.lunch
    @State private var title = "Lunch"
    @State private var start: Date
    @State private var end: Date
    @State private var buffer = 10
    @State private var place = -1
    @State private var error: String?

    init(park: FloridaPark, rides: [LiveRide], now: Date, experience: NativeDayExperienceStore) {
        self.park = park; self.rides = rides; self.experience = experience
        let rounded = Date(timeIntervalSince1970: ceil(now.timeIntervalSince1970 / 900) * 900)
        _start = State(initialValue: rounded); _end = State(initialValue: rounded.addingTimeInterval(45 * 60))
    }

    private var located: [LiveRide] {
        var ids: Set<Int> = []
        return rides.filter { $0.radarEligible && NativeDayPlanning.validLocation($0.location) && ids.insert($0.id).inserted }
            .sorted { $0.name < $1.name }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $kind) {
                        Text("Lunch / break").tag(NativeCommitmentKind.lunch)
                        Text("Manual return window").tag(NativeCommitmentKind.manualReturn)
                    }
                    TextField("Name", text: $title)
                    DatePicker("Start", selection: $start)
                    DatePicker("End", selection: $end)
                    Stepper("Arrive \(buffer) min early", value: $buffer, in: 0...60, step: 5)
                    Picker("Near a ride", selection: $place) {
                        Text("Not specified").tag(-1)
                        ForEach(located) { Text($0.name).tag($0.id) }
                    }
                } footer: {
                    Text("A return window reserves the entire interval. Shorten it to the time you intend to use. Times use \(park.timeZone.identifier); select the next date for an overnight stop. Nothing is booked.")
                }
                if let error { Text(error).foregroundStyle(Color.pivotWarning) }
            }.environment(\.timeZone, park.timeZone)
                .pivotFormStyle()
                .navigationTitle("Keep time for")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save stop") { save() } }
                }
        }
    }

    private func save() {
        let commitment = NativeDayCommitment(id: UUID().uuidString, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                            kind: kind, startAt: start, endAt: end, bufferMinutes: buffer,
                                            location: located.first { $0.id == place }?.location)
        do { try experience.addCommitment(commitment, park: park); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}

/// A fully local reader. It never reconstructs LiveParkSnapshot or fetches remote images.
struct NativeOfflineDayPackView: View {
    @Environment(\.dismiss) private var dismiss
    let pack: NativeOfflineDayPack
    private var zone: TimeZone { TimeZone(identifier: pack.timezone) ?? .gmt }
    private func time(_ date: Date) -> String { ParkTimeFormatter.time(date, timeZone: zone) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(pack.parkName).font(.title.bold())
                        Text("Saved day pack · visit \(pack.localDay)").font(.headline)
                        if let park = FloridaPark(rawValue: pack.parkID), NativeDayPlanning.localDay(park: park, at: Date()) != pack.localDay {
                            Text("This pack is from a different park day. Check its dates before using the saved route or showtimes.").foregroundStyle(Color.pivotWarning)
                        }
                        Text("Saved \(ParkTimeFormatter.dateTime(pack.savedAt, timeZone: zone))")
                        Text("Park data fetched \(ParkTimeFormatter.dateTime(pack.fetchedAt, timeZone: zone))")
                        Text("Wait source updated \(ParkTimeFormatter.dateTime(pack.sourceUpdatedAt, timeZone: zone))")
                        Text("Show source updated \(ParkTimeFormatter.dateTime(pack.showSourceUpdatedAt, timeZone: zone))")
                        Text("Saved waits are never live. This snapshot does not update automatically and contains no reopening forecasts. Verify schedules and operating conditions in the park.")
                            .foregroundStyle(Color.pivotWarning)
                    }.font(.caption).pivotCard()
                    if let hours = pack.hours, let regular = hours.regular {
                        Text("Saved park hours · \(hours.date): \(time(regular.openingTime))–\(time(regular.closingTime))")
                            .font(.subheadline).pivotCard()
                    }
                    savedRoute
                    savedCommitments
                    savedRides
                    savedShows
                }.padding(20)
            }.background(Color.pivotBackground)
                .navigationTitle("Offline pack")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private var savedRoute: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Saved route").font(.headline)
            if let route = pack.route {
                Text("From \(route.startLabel) · generated \(ParkTimeFormatter.dateTime(route.generatedAt, timeZone: zone))")
                    .font(.caption).foregroundStyle(Color.pivotMuted)
                ForEach(route.stops) { stop in
                    Text("\(stop.sequence). \(stop.rideName) · \(time(stop.experienceAt)) · saved wait \(stop.expectedWaitMinutes) min · \(stop.walkMinutes) min walk")
                        .font(.subheadline)
                }
                if route.stops.isEmpty { Text("No ride route was saved").font(.subheadline) }
            } else { Text("No route in this pack").font(.subheadline) }
        }.pivotCard()
    }

    private var savedCommitments: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Saved fixed stops").font(.headline)
            if pack.day.commitments.isEmpty { Text("No fixed stops saved").font(.subheadline) }
            ForEach(pack.day.commitments.sorted { $0.startAt < $1.startAt }) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.subheadline.bold())
                    Text("\(time(item.startAt))–\(time(item.endAt)) · \(item.bufferMinutes) min early").font(.caption)
                    if let stop = pack.route?.commitments.first(where: { $0.id == item.id }) {
                        Text("Saved leave-by \(time(stop.leaveBy)) · \(stop.transferMinutes) min walk").font(.caption)
                        ForEach(stop.warnings, id: \.self) { Text($0).font(.caption).foregroundStyle(Color.pivotWarning) }
                    }
                    if let note = item.note { Text(note).font(.caption).foregroundStyle(Color.pivotMuted) }
                }
            }
            Text("A saved plan is not a reservation or return entitlement").font(.caption).foregroundStyle(Color.pivotMuted)
        }.pivotCard()
    }

    private var savedRides: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ride reference & saved progress").font(.headline)
            ForEach(pack.favorites.filter { id in !pack.rides.contains { $0.id == id } }, id: \.self) { id in
                Text("Saved favorite #\(id) · \(savedProgress(id)) · reference data was unavailable when saved")
                    .font(.caption).foregroundStyle(Color.pivotMuted)
            }
            ForEach(pack.rides) { ride in
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Saved status: \(ride.savedStatus) · saved wait: \(ride.savedWaitMinutes.map { "\($0) min" } ?? "not available")")
                            .font(.caption).foregroundStyle(Color.pivotWarning)
                        Text("Source observation: \(ParkTimeFormatter.dateTime(ride.sourceUpdatedAt, timeZone: zone))").font(.caption)
                        if let details = ride.details {
                            Text("Reference reviewed \(details.reviewedAt)").font(.caption).foregroundStyle(Color.pivotMuted)
                            ForEach(details.facts) { fact in
                                Text("\(fact.label): \(fact.value)").font(.subheadline)
                            }
                            if !details.riderNote.isEmpty { Text(details.riderNote).font(.caption) }
                            ForEach(details.unverified, id: \.self) { Text("Not verified: \($0)").font(.caption).foregroundStyle(Color.pivotMuted) }
                            ForEach(details.sources) { source in
                                Text("\(source.label): \(source.url.absoluteString)").font(.caption).textSelection(.enabled)
                            }
                            Text("Photos and source websites need a connection").font(.caption).foregroundStyle(Color.pivotMuted)
                        } else { Text("No reviewed ride details in this pack").font(.caption) }
                    }.padding(.top, 8)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ride.name).font(.subheadline.bold())
                        Text(savedProgress(ride.id)).font(.caption).foregroundStyle(Color.pivotMuted)
                    }
                }
            }
        }.pivotCard()
    }

    private func savedProgress(_ id: Int) -> String {
        let favorite = pack.favorites.contains(id) ? "Favorite · " : ""
        switch pack.day.progress[id] {
        case .done: return favorite + "Done when saved"
        case .skip: return favorite + "Skipped when saved"
        case nil: return favorite + "Not completed when saved"
        }
    }

    private var savedShows: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Saved showtimes").font(.headline)
            if pack.shows.isEmpty { Text("No showtimes in this pack").font(.subheadline) }
            ForEach(pack.shows) { show in
                VStack(alignment: .leading, spacing: 4) {
                    Text(show.name).font(.subheadline.bold())
                    Text(show.showtimes.isEmpty ? "No timed performances saved" : show.sortedShowtimes.map {
                        if let end = $0.endTime { return "\(time($0.startTime))–\(time(end))" }
                        return time($0.startTime)
                    }.joined(separator: " · ")).font(.caption).foregroundStyle(Color.pivotMuted)
                }
            }
        }.pivotCard()
    }
}
