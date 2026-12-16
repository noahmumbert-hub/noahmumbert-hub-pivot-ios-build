import SwiftUI
import Charts

struct ParkCrowdCard: View {
    let estimate: ParkCrowdEstimate?
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("Crowd meter", systemImage: "person.3.fill").font(.headline)
                Spacer()
                Text(estimate.map { "\($0.score)/10" } ?? "—").font(.title2.weight(.bold)).foregroundStyle(Color.pivotMint)
            }
            if let estimate {
                HStack(spacing: 4) {
                    ForEach(1...10, id: \.self) { level in
                        Capsule().fill(level <= estimate.score ? meterColor : Color.pivotMuted.opacity(0.2)).frame(height: 7)
                    }
                }.accessibilityHidden(true)
                Text("\(estimate.label) · typical posted wait \(estimate.typicalWait) min").font(.subheadline.weight(.semibold))
                Text("\(estimate.basis) · \(estimate.rideCount) rides").font(.caption).foregroundStyle(Color.pivotMuted)
            } else {
                Text(subtitle).font(.subheadline).foregroundStyle(Color.pivotMuted)
            }
            Text("Wait-based crowd estimate · not attendance or park capacity").font(.caption2).foregroundStyle(Color.pivotMuted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("park-crowd-meter")
    }
    private var meterColor: Color { (estimate?.score ?? 0) >= 6 ? .orange : .pivotMint }
}

struct NativeParkCrowdOverview: View {
    @EnvironmentObject private var store: DashboardStore
    @State private var browsing = false
    var body: some View {
        if let park = store.selectedPark {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                VStack(alignment: .leading, spacing: 12) {
                    ParkCrowdCard(estimate: store.waitLearning.liveCrowd(park: park,
                        snapshot: store.snapshot, failed: store.errorMessage != nil, now: context.date),
                        subtitle: store.snapshot?.parkActive == false ? "Outside monitored operating hours · no live crowd rating" : "Not enough fresh reporting rides yet")
                    Button { browsing = true } label: {
                        Label("Compare parks & days", systemImage: "calendar").font(.subheadline.weight(.medium))
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("browse-park-crowds")
                }
            }
            .sheet(isPresented: $browsing) { NativeParkCrowdBrowser(initialPark: park).environmentObject(store) }
        }
    }
}

struct NativeParkCrowdBrowser: View {
    @EnvironmentObject private var store: DashboardStore
    @Environment(\.dismiss) private var dismiss
    @State private var park: FloridaPark
    @State private var date = Date()
    @State private var search = ""
    init(initialPark: FloridaPark) { _park = State(initialValue: initialPark) }
    private var calendar: Calendar { WaitLearningHistory.calendar(for: park) }
    private var dateRange: ClosedRange<Date> { Date().addingTimeInterval(-55 * 86_400)...Date().addingTimeInterval(14 * 86_400) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Park", selection: $park) {
                        ForEach(FloridaPark.allCases.sorted { $0.name < $1.name }) { Text($0.name).tag($0) }
                    }.tint(Color.pivotMint)
                    DatePicker("Visit day", selection: $date, in: dateRange, displayedComponents: .date)
                        .environment(\.timeZone, park.timeZone).environment(\.calendar, calendar)
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        let daily = store.waitLearning.dailyCrowd(park: park, date: date, now: context.date)
                        VStack(alignment: .leading, spacing: 14) {
                            Text(park.name).font(.title3.weight(.semibold))
                            ParkCrowdCard(estimate: daily, subtitle: "Learning · need at least three observed days for a future crowd estimate")
                            if let daily {
                                Text("\(daily.hourCount) sampled hours per day · \(daily.days) observed day\(daily.days == 1 ? "" : "s"). Unobserved hours are excluded.")
                                    .font(.caption).foregroundStyle(Color.pivotMuted)
                            }
                            if calendar.isDate(date, inSameDayAs: context.date) {
                                Divider()
                                Text("Right now").font(.subheadline.weight(.semibold))
                                ParkCrowdCard(estimate: store.waitLearning.liveCrowd(park: park,
                                    snapshot: store.crowdSnapshot(for: park), failed: store.crowdRefreshFailed(for: park), now: context.date),
                                    subtitle: store.crowdSnapshot(for: park)?.parkActive == false ? "Outside monitored operating hours" : "Current crowd unavailable · refresh or check coverage")
                            }
                        }.pivotCard()
                    }
                    Button {
                        Task { await store.refreshCrowd(for: park) }
                    } label: {
                        Label(store.isCrowdLoading(for: park) ? "Checking park…" : "Refresh this park", systemImage: "arrow.clockwise")
                    }.disabled(store.isCrowdLoading(for: park)).tint(Color.pivotMint)
                    Text("Crowd comparisons use the parks and days saved on this device. Ride forecasts use shared park history collected even when the app is closed. Events, weather and ride capacity can change waits.")
                        .font(.caption).foregroundStyle(Color.pivotMuted)
                    Text("All parks").font(.title3.weight(.semibold))
                    TextField("Search parks", text: $search).textFieldStyle(.roundedBorder)
                    ForEach(FloridaPark.allCases.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }.sorted { $0.name < $1.name }) { item in
                        Button { park = item } label: {
                            HStack {
                                Text(item.name).font(.subheadline).foregroundStyle(.primary)
                                Spacer()
                                let estimate = store.waitLearning.dailyCrowd(park: item, date: WaitLearningHistory.matchingDay(date, from: park, to: item), now: Date())
                                Text(estimate.map { "\($0.label) · \($0.score)/10" } ?? "Learning")
                                    .font(.caption).foregroundStyle(Color.pivotMuted)
                            }.frame(minHeight: 44)
                        }.buttonStyle(.plain)
                    }
                }.padding(20)
            }
            .background(Color.pivotBackground)
            .navigationTitle("Park crowds")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .onChange(of: park) { oldPark, newPark in
                date = WaitLearningHistory.matchingDay(date, from: oldPark, to: newPark)
            }
            .task(id: park) { await store.refreshCrowd(for: park) }
        }
    }
}

/// Plan collects forecast navigation; ride history also offers its own summary.
struct NativePlanWaitForecasts: View {
    @EnvironmentObject private var store: DashboardStore
    @State private var presenting = false
    private var rides: [LiveRide] {
        store.reviewedRides.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    var body: some View {
        Button { presenting = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "chart.xyaxis.line").foregroundStyle(Color.pivotMint)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Predicted waits").font(.headline).foregroundStyle(.primary)
                    Text(rides.isEmpty ? "Rides appear after a park update" : "Hourly estimates & lowest-wait times")
                        .font(.caption).foregroundStyle(Color.pivotMuted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.pivotMuted)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(rides.isEmpty)
        .accessibilityIdentifier("plan-predicted-waits")
        .sheet(isPresented: $presenting) {
            NativePlanRideForecastBrowser(rides: rides).environmentObject(store)
        }
        .onChange(of: store.selectedPark) { _, _ in presenting = false }
    }
}

private struct NativePlanRideForecastBrowser: View {
    @EnvironmentObject private var store: DashboardStore
    @Environment(\.dismiss) private var dismiss
    let rides: [LiveRide]
    @State private var rideID: Int
    init(rides: [LiveRide]) {
        self.rides = rides
        _rideID = State(initialValue: rides.first?.id ?? -1)
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(store.selectedPark?.name ?? "Ride forecasts").font(.subheadline).foregroundStyle(Color.pivotMuted)
                    Picker("Ride", selection: $rideID) {
                        ForEach(rides) { Text($0.name).tag($0.id) }
                    }.tint(Color.pivotMint).accessibilityIdentifier("plan-forecast-ride-picker")
                    if let original = rides.first(where: { $0.id == rideID }) {
                        let ride = store.snapshot?.rides.first(where: { $0.id == rideID }) ?? original
                        Text(ride.name).font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                        NativeRideWaitForecast(ride: ride, timeZone: store.selectedPark?.timeZone ?? .current)
                    }
                }.padding(20)
            }
            .background(Color.pivotBackground)
            .navigationTitle("Predicted waits")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .modifier(PivotUITestTypeSize(probeIdentifier: "Hourly forecast body size"))
    }
}

struct NativeRideWaitForecast: View {
    @EnvironmentObject private var store: DashboardStore
    let ride: LiveRide
    let timeZone: TimeZone
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let evaluationDate = store.waitForecastEvaluationDate(at: context.date)
            if let park = store.selectedPark {
                let prediction = LowestWaitPrediction.resolve(history: store.waitLearning, rideID: ride.id, park: park,
                    hours: store.parkHours(for: park, at: evaluationDate), snapshot: store.snapshot,
                    failed: store.errorMessage != nil, now: evaluationDate)
                WaitForecastTimeline(points: prediction.points, timeZone: timeZone,
                    canRecommend: prediction.window != nil, learningText: prediction.detail,
                    sourceCheckedAt: prediction.sourceCheckedAt, now: evaluationDate)
            }
        }.pivotCard()
    }
}

struct NativeRideLowWaitSummary: View {
    @EnvironmentObject private var store: DashboardStore
    let ride: LiveRide
    let timeZone: TimeZone
    @State private var showForecast = false
    @State private var showRecords = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let evaluationDate = store.waitForecastEvaluationDate(at: context.date)
            VStack(alignment: .leading, spacing: 6) {
                Label("Lowest-wait prediction", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                if let park = store.selectedPark {
                    let prediction = LowestWaitPrediction.resolve(history: store.waitLearning, rideID: ride.id, park: park,
                        hours: store.parkHours(for: park, at: evaluationDate), snapshot: store.snapshot,
                        failed: store.errorMessage != nil, now: evaluationDate)
                    if let best = prediction.window {
                        Text("\(ParkTimeFormatter.time(best.start, timeZone: timeZone))–\(ParkTimeFormatter.time(best.end, timeZone: timeZone)) · about \(best.minutes) min")
                            .font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ride-lowest-wait-window")
                        if let current = store.snapshot?.rides.first(where: { $0.id == ride.id }),
                           let posted = current.waitTime, best.start > evaluationDate {
                            let when = ParkTimeFormatter.time(best.start, timeZone: timeZone)
                            Text(posted > best.upper
                                 ? "Should I wait? The posted wait is \(posted) min. If you already plan to return around \(when), past waits were \(best.lower)–\(best.upper) min."
                                 : "Should I wait? The posted wait is \(posted) min. The observed \(best.lower)–\(best.upper) min range around \(when) gives no clear reason to return later.")
                                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                        Text("Park time · \(ParkTimeFormatter.dateTime(best.start, timeZone: timeZone))")
                            .font(.caption).foregroundStyle(Color.pivotMuted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("lowest-wait-park-time")
                        Text("Observed variation \(best.lower)–\(best.upper) min; not a guaranteed interval.")
                            .font(.caption).foregroundStyle(Color.pivotMuted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("lowest-wait-variation")
                        Text(prediction.detail).font(.caption).foregroundStyle(Color.pivotMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        WaitPredictionEvidence(point: best, sourceCheckedAt: prediction.sourceCheckedAt,
                            timeZone: timeZone, now: evaluationDate)
                    } else {
                        Text("Prediction unavailable").font(.subheadline.weight(.medium))
                            .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                        Text(prediction.detail).font(.caption).foregroundStyle(Color.pivotMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("See hourly estimates") { showForecast = true }
                        .font(.caption).buttonStyle(PivotTextButtonStyle())
                        .accessibilityIdentifier("ride-history-hourly-estimates")
                    // History is available independently of the live wait feed.
                    if (ride.learning?.parkId == park.id && ride.learning?.rideId == ride.id) ||
                        (park.region == "FL" && store.snapshot?.parkId == park.id && ride.radarEligible) {
                        Button("Saved waits and reopenings") { showRecords = true }
                            .font(.caption).buttonStyle(PivotTextButtonStyle())
                            .accessibilityIdentifier("ride-saved-records")
                    }
                } else {
                    Text("Prediction unavailable · choose a park").font(.caption)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ride-lowest-wait-summary")
        .onChange(of: store.selectedPark) { _, _ in showForecast = false; showRecords = false }
        .sheet(isPresented: $showRecords) {
            if let park = store.selectedPark {
                RideRecordsView(park: park, rideID: ride.id, name: ride.name)
                    .modifier(PivotUITestTypeSize(probeIdentifier: "Recorded waits body size"))
            }
        }
        .sheet(isPresented: $showForecast) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(ride.name).font(.title2.weight(.semibold))
                        NativeRideWaitForecast(ride: ride, timeZone: timeZone)
                    }.padding(20)
                }
                .background(Color.pivotBackground)
                .navigationTitle("Predicted waits").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showForecast = false } } }
            }
            .modifier(PivotUITestTypeSize(probeIdentifier: "Hourly forecast body size"))
        }
    }
}

struct WaitForecastTimeline: View {
    @ScaledMetric(relativeTo: .caption2) private var columnWidth: CGFloat = 94
    @ScaledMetric(relativeTo: .caption2) private var axisAllowance: CGFloat = 60
    @ScaledMetric(relativeTo: .caption2) private var timeLabelHeight: CGFloat = 24
    @ScaledMetric(relativeTo: .caption2) private var chartHeight: CGFloat = 170
    @ScaledMetric(relativeTo: .caption2) private var annotationAllowance: CGFloat = 24
    let points: [WaitForecastPoint]
    let timeZone: TimeZone
    let canRecommend: Bool
    let learningText: String
    var sourceCheckedAt: Date? = nil
    var now: Date = Date()
    private var best: WaitForecastPoint? {
        canRecommend ? points.min { a, b in a.minutes == b.minutes ? a.start < b.start : a.minutes < b.minutes } : nil
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Predicted waits", systemImage: "chart.xyaxis.line").font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            if points.isEmpty {
                Text(learningText).font(.subheadline).foregroundStyle(Color.pivotMuted)
            } else {
                Text("From \(ParkTimeFormatter.dateTime(points[0].start, timeZone: timeZone))")
                    .font(.caption).foregroundStyle(Color.pivotMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if let best {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Lowest estimated wait").font(.caption.weight(.medium)).foregroundStyle(Color.pivotMint)
                        Text("\(clock(best.start))–\(clock(best.end)) · about \(best.minutes) min")
                            .font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("lowest-predicted-wait")
                        Text("Among the remaining hours with enough history").font(.caption2).foregroundStyle(Color.pivotMuted)
                        WaitPredictionEvidence(point: best, sourceCheckedAt: sourceCheckedAt, timeZone: timeZone, now: now)
                    }
                } else {
                    Text("History only · a current operating ride and healthy feed are required for a ride-now suggestion.")
                        .font(.caption).foregroundStyle(Color.pivotMuted)
                }
                forecastChart
                Text("Swipe for all supported hours. Times are in the park’s time zone.")
                    .font(.caption2).foregroundStyle(Color.pivotMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Preliminary · limited confidence · \(points.map(\.days).min() ?? 0)+ observed days\n\(points.contains(where: \.crowdAdjusted) ? "Adjusted for today’s posted-wait crowd pressure" : "Historical pattern · no current crowd adjustment")")
                    .font(.caption).foregroundStyle(Color.pivotMuted)
                    .fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("Hourly estimates") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(points) { point in
                            Text("\(clock(point.start))–\(clock(point.end)) · ~\(point.minutes) min (\(point.lower)–\(point.upper)) · \(point.sameWeekday ? "same weekday" : "recent days")")
                                .font(.caption).fixedSize(horizontal: false, vertical: true)
                        }
                    }.padding(.top, 10)
                }.font(.subheadline).tint(Color.pivotMint)
                Text("Ranges describe observed variation, not a guaranteed interval. Waits can change with weather, events, and operations. Missing hours stay blank; this does not predict reopening.")
                    .font(.caption2).foregroundStyle(Color.pivotMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ride-wait-forecast")
    }

    private var forecastChart: some View {
        let start = points[0].start
        let end = points[points.count - 1].end
        let duration = max(1, end.timeIntervalSince(start))
        let maximum = Double(max(15, points.map(\.upper).max() ?? 15))
        let totalHeight = min(chartHeight, 300)
        let plotHeight = max(80, totalHeight - timeLabelHeight)
        let padding = min(annotationAllowance, plotHeight / 3)
        return GeometryReader { geometry in
            let plotWidth = max(geometry.size.width - axisAllowance, columnWidth * (CGFloat(duration / 3600) + 1))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    NativeWaitChartYAxis(maximum: maximum, height: plotHeight, padding: padding)
                        .frame(width: axisAllowance)
                    VStack(spacing: 0) {
                        Chart(points) { point in
                            let inset = point.end.timeIntervalSince(point.start) * 0.12
                            RectangleMark(xStart: .value("Hour start", point.start.addingTimeInterval(inset)),
                                          xEnd: .value("Hour end", point.end.addingTimeInterval(-inset)),
                                          yStart: .value("Zero wait", 0), yEnd: .value("Estimated wait", point.minutes))
                                .foregroundStyle(Color.pivotMint)
                                .annotation(position: .top) { Text("\(point.minutes)").font(.caption2).fixedSize().foregroundStyle(Color.pivotMuted) }
                        }
                        // Preserve real elapsed time and missing-hour gaps. Half
                        // a column at each edge protects the first/last full label.
                        .chartXScale(domain: start...end, range: .plotDimension(
                            startPadding: columnWidth / 2, endPadding: columnWidth / 2))
                        .chartYScale(domain: 0...maximum, range: .plotDimension(startPadding: padding, endPadding: padding))
                        .chartXAxis(.hidden)
                        .chartYAxis { AxisMarks(values: [0.0, maximum]) { _ in AxisGridLine() } }
                        .frame(width: plotWidth, height: plotHeight)
                        ZStack(alignment: .topLeading) {
                            ForEach(Array(axisTimes.enumerated()), id: \.element) { index, time in
                                HStack(spacing: 0) {
                                    Text(clock(time)).font(.caption2).fixedSize()
                                        .foregroundStyle(Color.pivotMuted)
                                        .accessibilityIdentifier("wait-forecast-time-\(index)")
                                }
                                .position(x: columnWidth / 2 + CGFloat(time.timeIntervalSince(start) / duration) * (plotWidth - columnWidth),
                                          y: timeLabelHeight / 2)
                            }
                        }
                        .frame(width: plotWidth, height: timeLabelHeight)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("wait-forecast-chart")
        }
        .frame(height: totalHeight + 10)
        .accessibilityLabel("Hourly wait estimates. Values and complete time ranges also listed below.")
    }

    private var axisTimes: [Date] {
        guard let first = points.first, let last = points.last else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var tick = calendar.dateInterval(of: .hour, for: first.start)?.start ?? first.start
        if tick < first.start { tick = calendar.date(byAdding: .hour, value: 1, to: tick) ?? first.start }
        var result: [Date] = []
        while tick <= last.end, result.count < 27 {
            result.append(tick)
            guard let next = calendar.date(byAdding: .hour, value: 1, to: tick), next > tick else { break }
            tick = next
        }
        return result.isEmpty ? [first.start] : result
    }
    private func clock(_ date: Date) -> String { ParkTimeFormatter.time(date, timeZone: timeZone) }
}

private struct WaitPredictionEvidence: View {
    let point: WaitForecastPoint
    let sourceCheckedAt: Date?
    let timeZone: TimeZone
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let sourceCheckedAt {
                Text("Wait source checked \(ParkTimeFormatter.dateTime(sourceCheckedAt, timeZone: timeZone)) (\(ParkTimeFormatter.age(sourceCheckedAt, relativeTo: now))).")
                    .accessibilityIdentifier("lowest-wait-source-time")
            }
            if let latest = point.latestObservationAt {
                Text("History last observed \(ParkTimeFormatter.dateTime(latest, timeZone: timeZone)).")
                    .accessibilityIdentifier("lowest-wait-history-time")
            }
            if point.shared {
                Text("PIVOT collects posted waits in the background. This hour uses \(point.days) previous days of shared ride history.")
                    .accessibilityIdentifier("lowest-wait-shared-history")
                if point.correctionMinutes != 0 {
                    Text("Adjusted \(point.correctionMinutes > 0 ? "+" : "")\(point.correctionMinutes) min after comparing forecasts with posted waits on \(point.scoredDays) days.")
                }
            } else {
                Text("Based on observations saved on this device. The shared forecast is unavailable.")
            }
        }
        .font(.caption2).foregroundStyle(Color.pivotMuted)
        .fixedSize(horizontal: false, vertical: true)
    }
}

#if DEBUG
/// Deterministic simulator coverage only; never included in the published app.
struct NativeWaitForecastUITestScreen: View {
    private let base = Date(timeIntervalSince1970: 1_792_004_400)
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Crowds & waits").font(.largeTitle.weight(.bold))
                ParkCrowdCard(estimate: ParkCrowdEstimate(typicalWait: 45, rideCount: 24, hourCount: 6, days: 3,
                    basis: "Estimate · same weekday · limited confidence"), subtitle: "Learning").pivotCard()
                WaitForecastTimeline(points: [45, 30, 15, 25].enumerated().map { index, wait in
                    WaitForecastPoint(start: base.addingTimeInterval(Double(index) * 3600), end: base.addingTimeInterval(Double(index + 1) * 3600),
                        minutes: wait, lower: max(0, wait - 10), upper: wait + 15, days: 3, sameWeekday: true, crowdAdjusted: true)
                }, timeZone: TimeZone(identifier: "America/New_York")!, canRecommend: !ProcessInfo.processInfo.arguments.contains("--forecast-saved"), learningText: "Learning")
                    .pivotCard()
                WaitForecastTimeline(points: [], timeZone: .current, canRecommend: false, learningText: "Learning this ride’s pattern")
                    .pivotCard()
            }.padding(20)
        }.background(Color.pivotBackground)
    }
}
#endif
