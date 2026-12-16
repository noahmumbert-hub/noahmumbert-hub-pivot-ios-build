import SwiftUI
#if DEBUG && os(iOS)
import Combine
import OSLog
import UIKit
#endif

struct RideListView: View {
    @Environment(\.pivotAccent) private var accent
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var store: DashboardStore
    @Binding var query: String
    @Binding var filter: RideListFilter
    @Binding var sort: RideSort
    let radarOnly: Bool
    var usesNativeList = false
    var nativeHeader: AnyView? = nil
    var nativeFooter: AnyView? = nil
    @State private var selectedRide: LiveRide?
    @FocusState private var searchFocused: Bool

#if DEBUG && os(iOS)
    private static let rideSearchTimingLog = Logger(subsystem: "com.noahmumbert.PIVOT",
                                                    category: "ride-search-timing")

    // NotificationCenter delivers this native editing event on the posting
    // thread. It separates UITextField's editing start from SwiftUI's later
    // FocusState observation without changing the field's touch handling.
    private static let nativeEditingObserver: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: UITextField.textDidBeginEditingNotification, object: nil, queue: nil
    ) { notification in
        guard let field = notification.object as? UITextField else { return }
        let isRideSearch = field.accessibilityIdentifier == "Ride search"
            || field.placeholder == "Search rides or lands"
        let uptimeMs = Int(ProcessInfo.processInfo.systemUptime * 1_000)
        RideListView.rideSearchTimingLog.notice(
            "event=native-begin-editing isRideSearch=\(isRideSearch, privacy: .public) uptimeMs=\(uptimeMs, privacy: .public)"
        )
    }

    // Fixture-only native input timestamps let CI compare the app's exact
    // query update with UITextField input without counting XCTest idle waits.
    private static let nativeTextObserver: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: UITextField.textDidChangeNotification, object: nil, queue: nil
    ) { notification in
        guard ProcessInfo.processInfo.arguments.contains("--apple-ui-fixtures"),
              let field = notification.object as? UITextField,
              field.accessibilityIdentifier == "Ride search" || field.placeholder == "Search rides or lands" else { return }
        let event: String
        switch field.text ?? "" {
        case "G": event = "native-exact-G"
        case "Guardians": event = "native-exact-Guardians"
        default: return
        }
        let uptimeMs = Int(ProcessInfo.processInfo.systemUptime * 1_000)
        RideListView.rideSearchTimingLog.notice(
            "event=\(event, privacy: .public) uptimeMs=\(uptimeMs, privacy: .public)"
        )
    }

    private func logRideSearchTiming(_ event: String) {
        guard !radarOnly, ProcessInfo.processInfo.arguments.contains("--apple-ui-fixtures") else { return }
        if event == "search-mounted" {
            _ = Self.nativeEditingObserver
            _ = Self.nativeTextObserver
        }
        let uptimeMs = Int(ProcessInfo.processInfo.systemUptime * 1_000)
        Self.rideSearchTimingLog.notice("event=\(event, privacy: .public) uptimeMs=\(uptimeMs, privacy: .public)")
    }
#endif

    private var rides: [LiveRide] {
        store.visibleRides(query: query, filter: effectiveFilter, sort: sort)
    }

    var body: some View {
        Group {
            if usesNativeList {
                nativeList
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    controls
                    LazyVStack(spacing: 0) {
                        if store.isLoading && store.snapshot == nil {
                            HStack(spacing: 10) {
                                ProgressView().tint(.primary)
                                Text("Loading current rides…").font(.subheadline)
                            }
                            .frame(maxWidth: .infinity)
                            .pivotCard()
                        } else if rides.isEmpty {
                            ContentUnavailableView {
                                Label(emptyTitle, systemImage: effectiveFilter == .radar ? (store.canAssertNoClosures() ? "checkmark.circle" : "questionmark.circle") : "magnifyingglass")
                            } description: { Text(emptyDetail) }
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .pivotCard()
                        } else {
                            ForEach(rides) { ride in
                                RideRowView(ride: ride, timeZone: store.selectedPark?.timeZone ?? ParkTimeFormatter.selectedParkTimeZone,
                                    showReopening: effectiveFilter == .radar) { selectedRide = ride }
                                if ride.id != rides.last?.id { Divider().padding(.leading, 16) }
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $selectedRide) { ride in
            RideDetailScreenView(initialRide: ride, timeZone: store.selectedPark?.timeZone ?? ParkTimeFormatter.selectedParkTimeZone)
                .modifier(PivotUITestTypeSize(probeIdentifier: "Ride information body size"))
        }
    }

    // Let the native List own the Waits viewport and cell virtualization. A
    // SwiftUI LazyVStack measuring inside a hidden tab's ScrollView can oscillate.
    private var nativeList: some View {
        List {
            if let nativeHeader {
                Section { nativeHeader.parkDashboardHeaderRow() }
            }
            Section {
                controls
                    .buttonStyle(.plain)
                    .padding(.horizontal, PivotLayout.gutter)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("waits-controls-row")
                    .listRowInsets(EdgeInsets())
                    .listRowSeparatorTint(Color.pivotBorder)
                if store.isLoading && store.snapshot == nil {
                    HStack(spacing: 10) {
                        ProgressView().tint(.primary)
                        Text("Loading current rides…").font(.subheadline)
                    }.frame(maxWidth: .infinity)
                } else if rides.isEmpty {
                    ContentUnavailableView {
                        Label(emptyTitle, systemImage: effectiveFilter == .radar ? (store.canAssertNoClosures() ? "checkmark.circle" : "questionmark.circle") : "magnifyingglass")
                    } description: { Text(emptyDetail) }
                } else {
                    ForEach(rides) { ride in
                        RideRowView(ride: ride, timeZone: store.selectedPark?.timeZone ?? ParkTimeFormatter.selectedParkTimeZone,
                                    showReopening: effectiveFilter == .radar) { selectedRide = ride }
                            .listRowInsets(EdgeInsets())
                            .listRowSeparatorTint(Color.pivotBorder)
                    }
                }
            }
            .listRowBackground(Color.pivotSurface)
            if let nativeFooter {
                Section { nativeFooter }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .accessibilityIdentifier("waits-rides-list")
        .parkDashboardListStyle()
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await store.refreshNow() }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if radarOnly {
                HStack {
                    Text("All down rides").font(.title3.weight(.semibold))
                    Spacer()
                    Text(rides.count == 1 ? "1 ride" : "\(rides.count) rides").font(.caption).foregroundStyle(Color.pivotMuted)
                }
            } else {
                ActiveScreenTimeline(every: 15) { date in
                    let health = store.feedHealth(at: date)
                    let inactive = health.isLive && parkInactive
                    let live = health.isLive && !inactive
                    let checked = "Checked " + ParkTimeFormatter.age(store.snapshot?.fetchedAt, relativeTo: date)
                    let liveSummary = dynamicTypeSize.isAccessibilitySize ? "\(checked) · Updates every 5s" : checked
                    let summary = inactive ? "Waits resume when the park is active." : (live ? liveSummary : health.status)
                    VStack(alignment: .leading, spacing: 3) {
                        let heading = dynamicTypeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                        heading {
                            PivotSectionTitle("Current rides")
                            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                            HStack(spacing: 5) {
                                PivotStatusDot(color: live ? .pivotMint : .secondary)
                                Text(inactive ? "Inactive" : health.badgeLabel)
                                    .font(.caption.weight(.medium))
                                    .accessibilityIdentifier("waits-feed-health")
                            }
                            .foregroundStyle(live ? Color.pivotMint : Color.pivotMuted)
                        }
                        Text(summary)
                            .font(.caption2)
                            .foregroundStyle(Color.pivotMuted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(inactive || dynamicTypeSize.isAccessibilitySize ? summary : health.status)
                            .accessibilityIdentifier("waits-feed-freshness")
                    }
                }
            }

            if let error = store.errorMessage, store.snapshot == nil {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "wifi.exclamationmark").foregroundStyle(Color.pivotWarning)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Couldn’t refresh waits").font(.subheadline.weight(.semibold))
                        Text(error).font(.caption).foregroundStyle(Color.pivotMuted)
                    }
                    Spacer(minLength: 0)
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(Color.pivotMuted).accessibilityHidden(true)
                    TextField("Search rides or lands", text: $query,
                              prompt: Text(dynamicTypeSize.isAccessibilitySize ? "Search" : "Search rides or lands")
                                .foregroundColor(.pivotMuted))
                        .font(.body)
                        .frame(minHeight: PivotLayout.target)
                        .accessibilityLabel("Search rides or lands")
                        .accessibilityIdentifier("Ride search")
                        .focused($searchFocused)
                        .submitLabel(.search)
                        .onSubmit { searchFocused = false }
#if DEBUG && os(iOS)
                        .onAppear { logRideSearchTiming("search-mounted") }
                        .onChange(of: searchFocused) { _, focused in
                            if focused { logRideSearchTiming("focus-acquired") }
                        }
                        .onChange(of: query) { oldQuery, newQuery in
                            if oldQuery.isEmpty && !newQuery.isEmpty {
                                logRideSearchTiming("first-query-nonempty")
                            }
                            if newQuery == "G" { logRideSearchTiming("query-exact-G") }
                            if newQuery == "Guardians" { logRideSearchTiming("query-exact-Guardians") }
                        }
                        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                            logRideSearchTiming("keyboard-will-show")
                        }
                        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                            logRideSearchTiming("keyboard-did-show")
                        }
#endif
#if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
#endif
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(Color.pivotMuted)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Clear ride search")
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, query.isEmpty ? 12 : 2)
                .frame(minHeight: 46)
                .background {
                    Color.clear.contentShape(Rectangle()).onTapGesture { searchFocused = true }
                        .accessibilityHidden(true)
                }
                .background(Color.pivotBackground, in: RoundedRectangle(cornerRadius: 13))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("ride-search-control")

                Menu {
                    Picker("Sort rides", selection: $sort) {
                        ForEach(RideSort.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 46, height: 46)
                        .background(Color.pivotBackground, in: RoundedRectangle(cornerRadius: 13))
                }
                .foregroundStyle(.primary)
                .accessibilityLabel("Sort rides. Current sort: \(sort.rawValue)")
                .accessibilityIdentifier("ride-sort-menu")
            }

            if !radarOnly && !parkInactive {
                let choices = stackFilters ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
                choices {
                    ForEach(RideListFilter.allCases) { option in
                        rideFilterButton(option)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("ride-status-filter")
            }
        }
    }

    private var parkInactive: Bool { store.snapshot?.parkActive == false }
    private var effectiveFilter: RideListFilter { radarOnly ? .radar : parkInactive ? .all : filter }
    private var stackFilters: Bool { dynamicTypeSize >= .accessibility3 }

    private func rideFilterButton(_ option: RideListFilter) -> some View {
        let title = option == .all ? "All" : option == .radar ? RideWaitPresentation.downTitle : "Open"
        let count = switch option {
        case .all: store.reviewedRides.count
        case .open: store.reviewedRides.filter { $0.status == .open }.count
        case .radar: store.reviewedRides.filter(\.isRadarDown).count
        }
        let selected = filter == option
        return Button { filter = option } label: {
            HStack(spacing: 5) {
                Text(title).font(.subheadline.weight(selected ? .bold : .medium))
                if stackFilters || !dynamicTypeSize.isAccessibilitySize {
                    Text("\(count)").font(.caption.monospacedDigit())
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: PivotLayout.target)
            .foregroundStyle(selected ? accent : Color.pivotMuted)
            .background(selected ? accent.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue("\(count) \(count == 1 ? "ride" : "rides")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var emptyTitle: String {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "No matching rides" }
        switch effectiveFilter {
        case .all: return "No current ride data"
        case .open: return "No open ride waits"
        case .radar: return store.canAssertNoClosures() ? "No reviewed rides reported down" : "Current ride status unavailable"
        }
    }

    private var emptyDetail: String {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Try another ride or land name." }
        switch effectiveFilter {
        case .all: return "Pull to refresh and check for current attraction data."
        case .open: return "No reviewed attractions currently report an open wait."
        case .radar: return store.canAssertNoClosures() ? "No down rides in the current observations at \(store.selectedPark?.name ?? "this park")." : "Missing or saved data cannot establish that there are no closures. Pull to refresh."
        }
    }
}

private struct RideRowView: View {
    @ScaledMetric(relativeTo: .largeTitle) private var numeralSize: CGFloat = 40
    @ScaledMetric(relativeTo: .footnote) private var statusWidth: CGFloat = 84
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var store: DashboardStore
    let ride: LiveRide
    let timeZone: TimeZone
    let showReopening: Bool
    let onSelect: () -> Void

    var body: some View {
        ActiveScreenTimeline(every: ride.status == .down || ride.status == .stale ? 1 : 15) { date in
            let current = RideWaitPresentation.resolve(rideID: ride.id, parkID: store.selectedPark?.id,
                snapshot: store.snapshot, refreshFailed: store.errorMessage != nil, at: date)
            let downtime = showReopening && current.isCurrent && store.snapshot?.parkActive == true
                ? ride.downTimePresentation(referenceDate: date) : nil
            VStack(alignment: .leading, spacing: 0) {
                Button(action: onSelect) {
                    Group {
                        if typeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: PivotLayout.rowSpacing) {
                                    RideThumbnailView(ride: ride, parkID: store.selectedPark?.id)
                                    Spacer(minLength: 0)
                                    waitDisplay(current)
                                }
                                rideDescription(downtime)
                            }
                        } else {
                            HStack(spacing: PivotLayout.rowSpacing) {
                                RideThumbnailView(ride: ride, parkID: store.selectedPark?.id)
                                rideDescription(downtime)
                                waitDisplay(current).layoutPriority(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilitySummary(current, downtime: downtime))
                .accessibilityHint("Opens ride information")
                .accessibilityIdentifier("ride-row-action-\(ride.id)")

                NativeWaitHistoryView(ride: ride, timeZone: timeZone)

                // Use the same validated guidance in both list filters.
                if showReopening && (ride.status == .down || (ride.status == .stale && ride.lastVerifiedStatus != nil)) {
                    let guidance = ReopeningGuidance.presentation(ride: ride, snapshot: store.snapshot,
                        feedHealth: store.feedHealth(at: date), at: date, timeZone: timeZone)
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: ride.hasWeatherHold ? "cloud.bolt" : "arrow.uturn.forward")
                            .foregroundStyle(statusColor)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(guidance.headline).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("reopening-headline-\(ride.id)")
                            if let range = guidance.range {
                                Text(range).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("reopening-window-\(ride.id)")
                            }
                            Text(guidance.bestPredictionLabel).font(.caption.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("reopening-best-prediction-\(ride.id)")
                            if let history = guidance.recordedHistory {
                                Text(history).font(.caption.weight(.medium)).foregroundStyle(Color.pivotMuted)
                                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("reopening-history-\(ride.id)")
                            }
                            Text(guidance.detail).font(.caption).foregroundStyle(Color.pivotMuted)
                                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("reopening-detail-\(ride.id)")
                            if guidance.range == nil, let advice = ClosedRideAdvice.presentation(
                                ride: ride, parkID: store.selectedPark?.id, snapshot: store.snapshot,
                                feedHealth: store.feedHealth(at: date), refreshFailed: store.errorMessage != nil,
                                at: date, timeZone: timeZone) {
                                if let verified = advice.lastVerified {
                                    Text(verified).font(.caption).foregroundStyle(Color.pivotMuted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                if let alternative = advice.alternative {
                                    Text(alternative).font(.caption.weight(.medium))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.bottom, 8)
                } else if !showReopening, ride.status == .down, ride.estimate?.recoveryProfile != nil {
                    let guidance = ReopeningGuidance.presentation(ride: ride, snapshot: store.snapshot,
                        feedHealth: store.feedHealth(at: date), at: date, timeZone: timeZone)
                    if guidance.range != nil {
                        Label(guidance.bestPredictionLabel, systemImage: "clock")
                            .font(.caption.weight(.semibold)).foregroundStyle(.primary)
                            .lineLimit(nil).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                            .accessibilityIdentifier("ride-reopening-summary-\(ride.id)")
                    }
                }

            }
            .padding(.horizontal, PivotLayout.gutter)
            .padding(.top, 10)
            .padding(.bottom, 2)
            .background(Color.pivotSurface)
        }
    }

    private func rideDescription(_ downtime: DownTimePresentation?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(ride.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            if !ride.land.isEmpty {
                Text(ride.land).font(.caption).foregroundStyle(Color.pivotMuted)
            }
            if let downtime {
                Text(downtime.text).font(.caption.weight(.medium)).foregroundStyle(.primary)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func waitDisplay(_ current: RideWaitPresentation) -> some View {
        if let wait = current.waitMinutes {
            VStack(alignment: .trailing, spacing: -2) {
                Text(verbatim: String(wait))
                    .font(.system(size: numeralSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(wait <= 20 ? Color.pivotMint : wait <= 50 ? Color.primary : Color.pivotWarning)
                Text("min").font(.caption.weight(.medium)).foregroundStyle(Color.pivotMuted)
            }
            .fixedSize(horizontal: true, vertical: true)
            .accessibilityHidden(true)
        } else if current.isCurrent && store.snapshot?.parkActive == false {
            Image(systemName: "chevron.right")
                .font(.caption.bold()).foregroundStyle(Color.pivotMuted).accessibilityHidden(true)
        } else if let status = current.rowStatus(for: ride.status, parkActive: store.snapshot?.parkActive == true) {
            Text(status)
                .font(.footnote.weight(.semibold))
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : statusWidth, alignment: .trailing)
                .foregroundStyle(current.isCurrent && ride.status == .down ? statusColor : Color.pivotMuted)
                .accessibilityHidden(true)
        }
    }

    private var statusColor: Color {
        switch ride.status {
        case .open: .pivotMint
        case .down where ride.hasWeatherHold: PivotAccent.blue.color
        case .down: .pivotDestructive
        default: .pivotMuted
        }
    }

    private func accessibilitySummary(_ current: RideWaitPresentation, downtime: DownTimePresentation?) -> String {
        var parts = [ride.name]
        if let wait = current.waitMinutes {
            parts.append("\(wait) minute wait")
            if wait == 0 { parts.append("Walk-on") }
        } else {
            if !current.isCurrent { parts.append("Data unavailable") }
            parts.append(current.title)
        }
        if !ride.land.isEmpty { parts.append(ride.land) }
        if let downtime {
            parts.append(downtime.accessibilityLabel)
        }
        return parts.joined(separator: ". ")
    }
}
