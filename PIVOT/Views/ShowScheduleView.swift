import Accessibility
import SwiftUI

struct ShowScheduleView<Header: View>: View {
    @EnvironmentObject private var store: DashboardStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.pivotScreenIsActive) private var isActive
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded: Set<String> = []
    @State private var clock = Date()
    let header: Header
    @ObservedObject var dayExperience: NativeDayExperienceStore
    let onChoosePark: () -> Void

    private func scheduleTime(_ date: Date) -> Date {
#if DEBUG
        if let time = ReferenceParkUITestFixture.reviewTime { return time }
#endif
        return date
    }

    var body: some View {
        let now = scheduleTime(max(clock, Date()))
        List {
            Section { header.parkDashboardHeaderRow() }
            if store.feedHealth().retainedGuidance != nil {
                Section { RetainedSnapshotNotice().listRowInsets(EdgeInsets()) }
            }
            if let park = store.selectedPark {
                if let snapshot = store.snapshot, snapshot.parkId == park.id {
                    let lineup = ShowLineup(snapshot: snapshot, park: park, refreshFailed: store.errorMessage != nil, at: now)
                    if lineup.listings.isEmpty {
                        let presentation = snapshot.showSchedulePresentation(referenceDate: now)
                        Section {
                            PivotSectionTitle("Today’s shows")
                            VStack(alignment: .leading, spacing: 6) {
                                Text(presentation.headline).font(.headline)
                                Text(presentation.detail).font(.subheadline).foregroundStyle(Color.pivotMuted)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .listRowBackground(Color.pivotSurface)
                    } else {
                        scheduleSections(lineup, park: park, now: now)
                    }
                    Section {
                        source(snapshot, park: park, current: lineup.current)
                    }
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        Text(store.errorMessage == nil ? "Updating today’s schedule" : "Schedule unavailable")
                            .font(.headline)
                        if let error = store.errorMessage { Text(error).foregroundStyle(Color.pivotMuted) }
                    }
                }
            } else {
                Section("Today’s shows") { Button("Choose a park for showtimes", action: onChoosePark) }
            }
        }
        .parkDashboardListStyle()
        .refreshable { await store.refreshNow() }
        .onChange(of: store.selectedPark?.id) { _, _ in expanded.removeAll() }
        .onChange(of: store.snapshot?.showList.map(\.id)) { _, ids in expanded.formIntersection(ids ?? []) }
        .task(id: isActive && scenePhase == .active) {
            guard isActive, scenePhase == .active else { return }
            while !Task.isCancelled {
                clock = Date()
                // Wake at minute boundaries even if the feed stops changing.
                let remaining = 60 - clock.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                do { try await Task.sleep(for: .seconds(min(remaining, 15))) } catch { return }
            }
        }
    }

    @ViewBuilder
    private func scheduleSections(_ lineup: ShowLineup, park: FloridaPark, now: Date) -> some View {
        let stops = dayExperience.state(for: park, at: now).commitments
        ForEach(ShowLineup.Period.allCases, id: \.self) { period in
            let rows = lineup.listings.filter { $0.period == period }
            if !rows.isEmpty {
                Section {
                    let heading = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                    heading {
                        PivotSectionTitle(LocalizedStringKey(period.rawValue))
                            .accessibilityIdentifier("show-period-\(period.rawValue)")
                        if period == .next {
                            if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
                            Text("Within an hour").font(.caption).foregroundStyle(Color.pivotMuted)
                        }
                    }
                    // Keep the heading's own accessibility frame, even in
                    // a List row with just one short title such as "Later".
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .contain)
                    .listRowSeparator(.hidden)
                    entries(rows, park: park, stops: stops)
                }
                .listRowBackground(Color.pivotSurface)
            }
        }
        // Never imply a finished, untimed or saved listing is happening later.
        let other = lineup.listings.filter { $0.period == nil }
        if !other.isEmpty {
            Section {
                if !lineup.current {
                    Label("Schedule unverified", systemImage: "clock.badge.exclamationmark")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                }
                entries(other, park: park, stops: stops)
            }
            .listRowBackground(Color.pivotSurface)
        }
    }

    private func entries(_ rows: [ShowLineup.Listing], park: FloridaPark, stops: [NativeDayCommitment]) -> some View {
        ForEach(rows) { row in
            ShowScheduleRow(row: row, timeZone: park.timeZone, expanded: expanded.contains(row.id),
                            stops: stops, toggle: {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    if !expanded.insert(row.id).inserted { expanded.remove(row.id) }
                }
            }, add: { slot in addToPlan(slot, showID: row.id, park: park) })
            .listRowInsets(EdgeInsets())
            .listRowSeparatorTint(Color.pivotBorder)
        }
    }

    private func addToPlan(_ slot: LiveShowtime, showID: String, park: FloridaPark) {
        let now = scheduleTime(Date())
        // Recheck on tap, including a refresh or start-time boundary since rendering.
        guard store.selectedPark == park, let snapshot = store.snapshot,
              let row = ShowLineup(snapshot: snapshot, park: park, refreshFailed: store.errorMessage != nil, at: now)
                .listings.first(where: { $0.id == showID }), row.canPlan(slot) else {
            notify("This performance is no longer available. Check the schedule again.")
            return
        }
        do {
            try dayExperience.addShow(row.show, showtime: slot, park: park, now: now)
            notify("\(row.show.name) added to Plan. No reservation made.")
        } catch { notify(error.localizedDescription) }
    }

    private func notify(_ message: String) {
        store.toastMessage = message
        AccessibilityNotification.Announcement(message).post()
    }

    private func source(_ snapshot: LiveParkSnapshot, park: FloridaPark, current: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(snapshot.showScheduleSourceLabel)
            if let updated = snapshot.showScheduleSourceUpdatedAt {
                Text("Updated \(ParkTimeFormatter.dateTime(updated, timeZone: park.timeZone))")
            }
            if !current, !snapshot.showList.isEmpty {
                Text(snapshot.showsSource?.warning ?? "Check the published schedule before making plans.")
            }
        }
        .font(.caption)
        .foregroundStyle(Color.pivotMuted)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ShowScheduleRow: View {
    @Environment(\.pivotAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize
    let row: ShowLineup.Listing
    let timeZone: TimeZone
    let expanded: Bool
    let stops: [NativeDayCommitment]
    let toggle: () -> Void
    let add: (LiveShowtime) -> Void

    private var layout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(spacing: PivotLayout.rowSpacing))
    }

    private var nextClock: String? {
        row.listedStart.map { ParkTimeFormatter.time($0, timeZone: timeZone) }
    }

    private var summary: String {
        var parts = [row.show.name]
        if let status = row.status { parts.append(status) }
        if let nextClock { parts.append(row.countdownMinutes != nil ? "Next at \(nextClock)" : "Listed at \(nextClock)") }
        if let countdown = row.spokenCountdown { parts.append(countdown) }
        if row.remaining.count > 1 { parts.append("\(row.remaining.count) times remaining") }
        return parts.joined(separator: ". ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    layout {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.show.name).font(.body.weight(.semibold))
                            if let status = row.status {
                                Text(status).font(.caption).foregroundStyle(Color.pivotMuted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if let nextClock {
                            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                                Text(nextClock).font(.headline.monospacedDigit())
                                if let countdown = row.countdown {
                                    Text(countdown).font(.subheadline.weight(.medium)).foregroundStyle(accent)
                                }
                            }
                            .layoutPriority(1)
                        }
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.pivotMuted)
                        .accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, minHeight: PivotLayout.target, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("show-disclosure-\(row.id)")
            .accessibilityLabel(summary)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint(expanded ? "Hides schedule details" :
                row.remaining.contains(where: row.canPlan) ? "Shows times and planning options" : "Shows schedule details")

            if expanded {
                expandedTimes.padding(.bottom, 10)
            }
        }
        .padding(.horizontal, PivotLayout.gutter)
        .accessibilityElement(children: .contain)
    }

    private var expandedTimes: some View {
        VStack(alignment: .leading, spacing: 6) {
            if row.remaining.isEmpty && row.earlier.isEmpty && row.active == nil {
                Text("No timed performances published.").foregroundStyle(Color.pivotMuted)
            }
            if let active = row.active {
                Text("Started \(ParkTimeFormatter.time(active.startTime, timeZone: timeZone))")
                    .foregroundStyle(Color.pivotMuted)
            }
            ForEach(row.remaining) { slot in
                Divider()
                performance(slot)
            }
            if !row.earlier.isEmpty {
                let clocks = row.earlier.map { ShowScheduleRowFormatter.pillLabel(for: $0, timeZone: timeZone) }
                Text("Earlier · \(clocks.joined(separator: ", "))").foregroundStyle(Color.pivotMuted)
            }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func performance(_ slot: LiveShowtime) -> some View {
        let saved = stops.contains { $0.id == row.show.commitmentID(for: slot) }
        let canAdd = row.canPlan(slot) && !saved
        let assumedDuration = slot.publishedEnd == nil
        let clock = ShowScheduleRowFormatter.pillLabel(for: slot, timeZone: timeZone)
        let spokenClock = ShowScheduleRowFormatter.accessibilityLabel(for: slot, timeZone: timeZone)
        let action = saved ? "In Plan" : canAdd ? "Add to Plan" : ""
        let identifier = "showtime-\(row.id)-\(slot.id)"
        let title = [action, row.show.name, spokenClock].filter { !$0.isEmpty }.joined(separator: ". ")
        let content = layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(clock).font(.subheadline.weight(.semibold).monospacedDigit())
                if canAdd && assumedDuration {
                    Text("Reserves 30 min").font(.caption).foregroundStyle(Color.pivotMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !action.isEmpty {
                Label(action, systemImage: saved ? "checkmark" : "plus.circle")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(accent)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: PivotLayout.target, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)

        if canAdd {
            Button { add(slot) } label: { content.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityIdentifier(identifier)
                .accessibilityLabel(title)
                .accessibilityHint(assumedDuration ? "Reserves 30 minutes because the end time is not posted" : "")
        } else {
            // Keep the time readable without offering VoiceOver an unavailable action.
            content
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier(identifier)
                .accessibilityLabel(row.verified ? title : "\(title). \(row.status ?? "Time unverified")")
        }
    }
}
