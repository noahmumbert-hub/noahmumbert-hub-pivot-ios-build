import SwiftUI
import Combine

struct FloridaRideDirectoryView: View {
    private struct Selection: Identifiable {
        let park: FloridaPark
        let ride: FloridaRideDirectory.Ride
        var id: String { "\(park.id)-\(ride.id)" }
    }
    let preferred: FloridaPark?
    @Environment(\.scenePhase) private var scenePhase
    @State private var directory: FloridaRideDirectory?
    @State private var snapshots = [Int: LiveParkSnapshot]()
    @State private var now = Date()
    @State private var search = ""
    @State private var selected: Selection?
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        List {
            Section {
                Text("Live estimates use Eastern time. Tap a ride to see its closure log and typical downtime.")
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                if let log = URL(string: "https://pivot-reopen-radar.akpotato.chatgpt.site/reopenings/log") {
                    Link("Daily Florida closure log", destination: log)
                }
            } footer: {
                if let directory {
                    Text("Records checked \(ParkTimeFormatter.time(directory.checkedAt, timeZone: FloridaPark.epcot.timeZone)) ET")
                }
            }
            if failed {
                Section {
                    Text("Couldn’t refresh the ride profiles.")
                    Button("Try again") { Task { await load() } }.disabled(loading)
                }
            }
            if let directory {
                let groups = directory.matching(search, preferred: preferred)
                let current = failed ? [] : FloridaRideDirectory.interruptions(in: groups, snapshots: snapshots, at: now)
                if !current.isEmpty {
                    Section("Current interruptions · \(current.count)") {
                        ForEach(current) { item in
                            Button {
                                selected = Selection(park: item.park, ride: item.ride)
                            } label: {
                                interruptionRow(item)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(item.spokenLabel)
                            .accessibilityIdentifier("current-interruption-\(item.id)")
                        }
                    }
                }
                if groups.isEmpty {
                    Text("No matching Florida rides. Try a different ride or park name.")
                }
                ForEach(groups) { group in
                    Section(group.park.name) {
                        ForEach(group.rides) { ride in
                            Button {
                                selected = Selection(park: group.park, ride: ride)
                            } label: {
                                row(ride, park: group.park, checkedAt: directory.checkedAt)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("ride-profile-\(group.id)-\(ride.id)")
                        }
                    }
                }
                Section {
                    if let live = URL(string: "https://pivot-reopen-radar.akpotato.chatgpt.site/reopenings") {
                        Link("Florida profiles and prediction accuracy", destination: live)
                    }
                    if let timer = URL(string: "https://pivot-reopen-radar.akpotato.chatgpt.site/reopenings/timer") {
                        Link("Time a delay in your browser", destination: timer)
                    }
                } footer: {
                    Text("Powered by ThemeParks.wiki. A ride without a recent report may be missing from current interruptions.")
                }
            } else if loading {
                ProgressView("Loading ride profiles…")
            }
        }
        .navigationTitle("Florida ride profiles").navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background(Color.pivotBackground)
        .searchable(text: $search, prompt: "Ride or park")
        .task(id: scenePhase == .active && selected == nil) {
            guard scenePhase == .active, selected == nil else { return }
            now = Date()
            while !Task.isCancelled {
                await load()
                let refresh = Date().addingTimeInterval(60)
                var retried = Set<Int>()
                while !Task.isCancelled && Date() < refresh {
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    guard !loading, !failed, let directory else { continue }
                    let parks = directory.expiredParks(in: snapshots, excluding: retried, at: Date())
                    guard !parks.isEmpty else { continue }
                    retried.formUnion(parks.map(\.id))
                    await refreshExpired(parks)
                }
            }
        }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { tick in
            if scenePhase == .active && selected == nil { now = tick }
        }
        .refreshable { await load() }
        .sheet(item: $selected) { item in
            RideRecordsView(park: item.park, rideID: item.ride.id, name: item.ride.name, showingReturns: true)
        }
    }

    private func interruptionRow(_ item: FloridaRideDirectory.Current) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(item.park.name).font(.caption).foregroundStyle(.secondary)
                Text(item.ride.name).font(.headline)
                Text(item.headline).font(.subheadline.weight(.semibold))
                if let range = item.range {
                    Text("\(range) ET").font(.subheadline)
                }
                Text(item.detail).font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .frame(minHeight: 44).contentShape(Rectangle())
    }

    private func row(_ ride: FloridaRideDirectory.Ride, park: FloridaPark, checkedAt: Date) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(ride.name).font(.headline)
                if let profile = ride.profile, profile.elapsedMinutes == 0,
                   profile.valid(park: park.id, ride: ride.id, at: checkedAt) {
                    Text("Typical downtime · about \(profile.estimateMinutes) min").font(.subheadline)
                    Text(profile.basis).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Typical downtime unavailable").font(.subheadline)
                }
                let count = ride.confirmedReopenings
                Text("\(count) confirmed \(count == 1 ? "return" : "returns")").font(.caption)
                if ride.reported == false, ride.status != "BOUNDARY" {
                    Text("No current reading").font(.caption).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .frame(minHeight: 44).contentShape(Rectangle())
    }

    @MainActor private func refreshExpired(_ parks: [FloridaPark]) async {
        loading = true
        defer { loading = false }
        let results = await PivotAPIClient.shared.interruptionSnapshots(for: parks)
        guard !Task.isCancelled else { return }
        now = Date()
        for park in parks { snapshots[park.id] = results[park.id] }
    }

    @MainActor private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let updated = try await PivotAPIClient.shared.floridaRideDirectory()
            try Task.checkCancellation()
            now = Date()
            directory = updated
            failed = false
            let results = await PivotAPIClient.shared.interruptionSnapshots(for: updated.parksToCheck(at: now))
            try Task.checkCancellation()
            now = Date()
            snapshots = results
        } catch {
            if !Task.isCancelled {
                snapshots = [:]
                failed = true
            }
        }
    }
}

struct RideRecoverySummary: View {
    let profile: RideRecoveryProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Typical downtime · about \(profile.estimateMinutes) min").font(.subheadline.weight(.semibold))
            Text("\(profile.group) · \(profile.lowerMinutes)–\(profile.upperMinutes) min at the start of a delay.")
            Text(profile.basis)
            Text("For unscheduled ride delays only. Weather and maintenance follow separate timelines.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .font(.subheadline).fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ride-recovery-profile")
    }
}

/// Only the requested ride is read. Additional history is loaded one page
/// at a time, and a day's individual readings only when the user opens it.
struct RideRecordsView: View {
    let park: FloridaPark
    let rideID: Int
    let name: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var showingReturns: Bool
    @State private var current: RideRecordPage.Day?
    @State private var checkedAt: Date?
    @State private var days: [RideRecordPage.Day] = []
    @State private var reopenings: [RideRecordPage.Opening] = []
    @State private var interruptions: [RideRecordPage.Interruption] = []
    @State private var profile: RideRecoveryProfile?
    @State private var earlierInterruptions: String?
    @State private var maintenance: [RideRecordPage.Maintenance] = []
    @State private var earlierMaintenance: String?
    @State private var other: [RideRecordPage.Opening] = []
    @State private var planned: [RideRecordPage.PlannedReturn] = []
    @State private var earlierDays: String?
    @State private var earlierOpenings: String?
    @State private var loading: RideRecordRequest? = .recent
    @State private var failed: RideRecordRequest?

    init(park: FloridaPark, rideID: Int, name: String, showingReturns: Bool = false) {
        self.park = park
        self.rideID = rideID
        self.name = name
        _showingReturns = State(initialValue: showingReturns)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(name).font(.headline)
                        Text("\(park.name) · Park time").font(.subheadline).foregroundStyle(.secondary)
                        if let checkedAt {
                            Text("Records checked \(stamp(checkedAt))").font(.caption).foregroundStyle(.secondary)
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                    if textSize.isAccessibilitySize {
                        selection.pickerStyle(.menu)
                    } else {
                        selection.pickerStyle(.segmented)
                    }
                }
                if checkedAt != nil {
                    if showingReturns { openingList } else { dailyList }
                }
                if loading != nil {
                    ProgressView("Loading records…")
                } else if let failed {
                    Section {
                        Text("Couldn’t load those records. Check your connection and try again.")
                        Button("Try again") { loading = failed }
                    }
                }
                Section {
                    if let url = URL(string: "https://pivot-reopen-radar.akpotato.chatgpt.site/learning?park=\(park.id)") {
                        Link("Check background collection", destination: url)
                    }
                    if let url = URL(string: "https://www.themeparks.wiki/") {
                        Link("Powered by ThemeParks.wiki", destination: url)
                    }
                } footer: {
                    Text("PIVOT keeps collecting when the app is closed. Short interruptions between checks can go unseen.")
                }
            }
            .scrollContentBackground(.hidden).background(Color.pivotBackground)
            .navigationTitle("Ride records").navigationBarTitleDisplayMode(.inline)
            .refreshable {
                guard loading == nil else { return }
                await load(.recent)
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: loading) {
                if let loading { await load(loading) }
            }
        }
    }

    private var selection: some View {
        Picker("Records", selection: $showingReturns) {
            Text("Waits").tag(false)
            Text("Reopenings").tag(true)
        }
    }

    private func stamp(_ value: Date) -> String {
        var format = Date.FormatStyle.dateTime.year().month().day().hour().minute().timeZone()
        format.timeZone = park.timeZone
        return value.formatted(format)
    }

    private func hour(_ value: Int) -> String {
        "\(value % 12 == 0 ? 12 : value % 12) \(value < 12 ? "AM" : "PM")"
    }

    @ViewBuilder
    private var dailyList: some View {
        if let current {
            Section("Today so far") { dayRow(current) }
        }
        Section {
            if days.isEmpty {
                Text("No completed days with posted waits on this page.").foregroundStyle(.secondary)
            }
            ForEach(days) { day in dayRow(day) }
            if let earlierDays {
                Button("Earlier days") { loading = .olderDays(earlierDays) }.disabled(loading != nil)
            }
        } header: {
            Text("Lowest posted waits")
        } footer: {
            Text("Tap a day for individual readings. Forecast checks compare hourly averages after the prediction was issued. A single posted low can be shorter.")
        }
    }

    private func dayRow(_ record: RideRecordPage.Day) -> some View {
        NavigationLink {
            RideReadingsView(park: park, rideID: rideID, day: record.day)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                if let low = record.lowestPostedWait {
                    Text("\(low.minutes) min · \(stamp(low.observedAt))").font(.headline)
                    Text("\(record.samples) \(record.samples == 1 ? "reading" : "readings") during regular hours")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(record.day).font(.headline)
                    Text("No verified wait during regular hours.").font(.subheadline).foregroundStyle(.secondary)
                }
                if let check = record.lowestHourComparison {
                    Text("Predicted \(hour(check.predictedHour)) · Lowest average \(hour(check.observedHour))")
                        .font(.subheadline.weight(.medium))
                    Text("Across \(check.comparedHours) hours, the predicted hour averaged \(check.extraMinutes, format: .number.precision(.fractionLength(0...2))) min above the lowest average.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
        .accessibilityIdentifier("recorded-waits-\(record.day)")
    }

    private var maintenanceList: some View {
        Section {
            ForEach(maintenance) { item in
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title).font(.headline)
                    Text("\(item.source) · \(item.reports) \(item.reports == 1 ? "check" : "checks")")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("First seen \(stamp(item.firstSeenAt))")
                    Text("Last listed \(stamp(item.lastNoticeAt))")
                    if let date = item.expectedDate {
                        Text("Published return date \(date)")
                    }
                    if let first = item.firstOpenObservedAt {
                        Text("First open report \(stamp(first))")
                    }
                    if let confirmed = item.confirmedAt {
                        Text("Return confirmed \(stamp(confirmed))")
                    } else {
                        Text("No confirmed return yet").foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            if let earlierMaintenance {
                Button("Earlier notices") { loading = .olderMaintenance(earlierMaintenance) }
                    .disabled(loading != nil)
            }
        } header: {
            Text("Scheduled and extended closures")
        } footer: {
            Text("These notices stay separate from estimates for unexpected delays.")
        }
    }

    private func originalEstimate(_ saved: RideRecordPage.SavedEstimate) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("First estimate · \(ParkTimeFormatter.time(saved.estimatedAt, timeZone: park.timeZone))")
                .font(.subheadline)
            Text("Saved \(stamp(saved.issuedAt)) · Unscored").font(.caption).foregroundStyle(.secondary)
        }.accessibilityIdentifier("original-unscored-estimate")
    }

    @ViewBuilder
    private var openingList: some View {
        if let profile {
            Section("Reopening profile") { RideRecoverySummary(profile: profile) }
        }
        if !interruptions.isEmpty {
            Section {
                ForEach(interruptions) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title).font(.headline)
                        Text("First reported \(stamp(item.firstDownAt))")
                        Text("Last down \(stamp(item.lastDownAt)) · \(item.downReports) \(item.downReports == 1 ? "report" : "reports")")
                            .font(.caption).foregroundStyle(.secondary)
                        if let open = item.firstOpenObservedAt {
                            Text("First open report \(stamp(open))").font(.caption)
                        }
                        if let checkedAt, let saved = item.firstEstimate(checkedAt: checkedAt) {
                            originalEstimate(saved)
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                }
                if let earlierInterruptions {
                    Button("Earlier interruptions") { loading = .olderInterruptions(earlierInterruptions) }
                        .disabled(loading != nil)
                }
            } header: {
                Text("No confirmed return")
            } footer: {
                Text("PIVOT keeps these interruptions in the log. They do not count as reopenings.")
            }
        }
        if !maintenance.isEmpty { maintenanceList }
        Section {
            if reopenings.isEmpty {
                Text("No confirmed reopenings on this page.").foregroundStyle(.secondary)
            }
            ForEach(reopenings) { event in
                VStack(alignment: .leading, spacing: 6) {
                    Text(stamp(event.reopenedAt)).font(.headline)
                    if let start = event.startedAt ?? event.firstDownAt, start < event.reopenedAt {
                        let minutes = Int((event.reopenedAt.timeIntervalSince(start) / 60).rounded())
                        let duration = minutes == 0 ? "under 1 min" : "\(minutes) min"
                        Text("Down \(stamp(start)) · \(event.startedAt == nil ? "at least " : "")\(duration)")
                            .font(.subheadline)
                    }
                    if let reports = event.downReports {
                        Text("\(reports) down \(reports == 1 ? "report" : "reports")").font(.caption)
                    }
                    Text(event.source == "STATUS_HISTORY" ? "Verified from earlier status changes" :
                            event.source == "PROVIDER" ? "Provider time" :
                            event.source == "OBSERVATION" ? "First observed open" : "Recorded return")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("Confirmed \(stamp(event.confirmedAt))").font(.caption).foregroundStyle(.secondary)
                    if let checkedAt, let saved = event.firstEstimate(checkedAt: checkedAt),
                       saved.issuedAt != event.earliestScoredForecast?.issuedAt {
                        originalEstimate(saved)
                    }
                    if let estimate = event.earliestScoredForecast {
                        let start = ParkTimeFormatter.time(estimate.windowStart, timeZone: park.timeZone)
                        let end = ParkTimeFormatter.time(estimate.windowEnd, timeZone: park.timeZone)
                        Text("First checked prediction · \(start)–\(end)").font(.subheadline)
                        if let predicted = estimate.estimatedAt, let error = estimate.signedErrorMinutes {
                            let time = ParkTimeFormatter.time(predicted, timeZone: park.timeZone)
                            let result = error == 0 ? "on time" : "\(error.magnitude) min \(error > 0 ? "later" : "earlier")"
                            Text("Estimated \(time) · reopened \(result)").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(estimate.outcome == "IN_WINDOW" ? "Reopened within the window" :
                                estimate.outcome == "EARLY" ? "Reopened earlier" : "Reopened later")
                            .font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("recorded-reopening-outcome")
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
            if let earlierOpenings {
                Button("Earlier openings") { loading = .olderOpenings(earlierOpenings) }.disabled(loading != nil)
            }
        } header: {
            Text("Confirmed reopenings")
        } footer: {
            Text("A second open check confirms the return. PIVOT checks the earliest eligible forecast once for each reopening.")
        }
        if !planned.isEmpty {
            Section("Returns from refurbishment") {
                ForEach(planned) { event in Text(stamp(event.providerOperatingAt)) }
            }
        }
        if !other.isEmpty {
            Section {
                DisclosureGroup("Other opening records (\(other.count))") {
                    Text("These may include routine first openings. PIVOT keeps them out of reopening predictions.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ForEach(other) { event in Text(stamp(event.reopenedAt)) }
                }
            }
        }
    }

    @MainActor
    private func load(_ query: RideRecordRequest) async {
        do {
            let page = try await PivotAPIClient.shared.rideRecords(park: park, ride: rideID, query: query)
            try Task.checkCancellation()
            if case .recent = query {
                current = page.currentDay
                planned = page.refurbishmentReturns
                days = []
                reopenings = []
                other = []
                interruptions = []
                maintenance = []
                profile = page.recoveryProfile.flatMap {
                    $0.elapsedMinutes == 0 && $0.valid(park: park.id, ride: rideID, at: page.checkedAt) ? $0 : nil
                }
            }
            // Each record type has its own pagination cursor.
            switch query {
            case .recent, .olderMaintenance:
                let known = Set(maintenance.map(\.id))
                maintenance.append(contentsOf: (page.maintenance ?? []).filter { !known.contains($0.id) })
                earlierMaintenance = page.nextMaintenanceBefore
            default: break
            }
            switch query {
            case .recent, .olderInterruptions:
                let known = Set(interruptions.map(\.id))
                interruptions.append(contentsOf: (page.interruptions ?? []).filter { !known.contains($0.id) })
                earlierInterruptions = page.nextInterruptionBefore
            default: break
            }
            switch query {
            case .recent, .olderDays:
                let known = Set(days.map(\.day))
                days.append(contentsOf: page.days.filter { !known.contains($0.day) })
                earlierDays = page.nextDayBefore
            default: break
            }
            switch query {
            case .recent, .olderOpenings:
                let known = Set((reopenings + other).map(\.id))
                reopenings.append(contentsOf: page.reopenings.filter { !known.contains($0.id) })
                other.append(contentsOf: page.otherOpenings.filter { !known.contains($0.id) })
                earlierOpenings = page.nextBefore
            default: break
            }
            checkedAt = page.checkedAt
            failed = nil
        } catch {
            if Task.isCancelled { return }
            failed = query
        }
        loading = nil
    }
}

private struct RideReadingsView: View {
    let park: FloridaPark
    let rideID: Int
    let day: String
    @State private var data: RideRecordLog?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        List {
            if let data {
                let eligible = data.readings.filter { !data.excluded($0) }
                let excluded = (data.readings.filter(data.excluded) + data.otherReadings).sorted { $0.observedAt < $1.observedAt }
                if data.matchesCompletedDay == false { Text("Some original readings are unavailable.") }
                Section("Regular hours · \(eligible.count)") {
                    ForEach(eligible) { reading in row(reading) }
                }
                if !excluded.isEmpty {
                    Section {
                        ForEach(excluded) { reading in row(reading) }
                    } header: {
                        Text("Excluded from predictions · \(excluded.count)")
                    } footer: {
                        Text("These readings also stay out of the daily low.")
                    }
                }
                if let url = URL(string: "https://www.themeparks.wiki/") {
                    Link("Powered by ThemeParks.wiki", destination: url)
                }
            } else if failed {
                Text("Couldn’t load these readings.")
                Button("Try again") { failed = false; attempt += 1 }
            } else {
                ProgressView("Loading observations…")
            }
        }
        .scrollContentBackground(.hidden).background(Color.pivotBackground)
        .navigationTitle(day).navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            guard data == nil else { return }
            do {
                let log = try await PivotAPIClient.shared.rideReadings(park: park, ride: rideID, day: day)
                try Task.checkCancellation()
                data = log
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private func row(_ reading: RideRecordLog.Reading) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(reading.minutes) min · \(ParkTimeFormatter.waitHistoryTimestamp(reading.observedAt, timeZone: park.timeZone))")
                .monospacedDigit()
            if reading.pendingReopening == true {
                Text("Reopening pending").font(.caption).foregroundStyle(.secondary)
            } else if data?.excluded(reading) == true {
                Text("Outside verified regular hours").font(.caption).foregroundStyle(.secondary)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
}
