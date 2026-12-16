import SwiftUI

private enum DashboardSection: String {
    case today
    case waits
    case shows
    case map
    case data
}

@MainActor
struct RootView: View {
    @Environment(\.pivotAccent) private var accent
    @EnvironmentObject private var store: DashboardStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @ScaledMetric(relativeTo: .title3) private var brandMarkHeight: CGFloat = 28

    @StateObject private var dayExperience = makeDayStore()

    private static func makeDayStore() -> NativeDayExperienceStore {
#if DEBUG
        if let scenario = PlanTestScenario.current { return scenario.makeStore() }
        // One review journey can save a performance. Keep the next launch
        // independent, even if the previous test stopped before removing it.
        if ProcessInfo.processInfo.arguments.contains("--dashboard-review") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            return NativeDayExperienceStore(directory: directory)
        }
#endif
        return NativeDayExperienceStore()
    }

    @State private var showParkPicker = false
    @State private var showAlertSettings = false
    @State private var showSettings = false
    @State private var rideFilter: RideListFilter = .all
    @AppStorage(RideSort.storageKey) private var rideSort: RideSort = .shortest
    @State private var rideQuery = ""
    @State private var radarQuery = ""
    @State private var selectedDockSection: DashboardSection = .waits

    var body: some View {
        TabView(selection: $selectedDockSection) {
            waitsTab
                .tabItem { Label("Waits", systemImage: "clock") }
                .tag(DashboardSection.waits)

            dashboardTab(.today)
                .tabItem { Label("Plan", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                .tag(DashboardSection.today)

            showsTab
                .environment(\.pivotScreenIsActive, selectedDockSection == .shows)
                .tabItem { Label("Shows", systemImage: "sparkles") }
                .tag(DashboardSection.shows)

            mapTab
                .tabItem { Label("Map", systemImage: "map") }
                .tag(DashboardSection.map)

            moreTab
                .tabItem { Label("More", systemImage: "ellipsis") }
                .tag(DashboardSection.data)
        }
        .environmentObject(dayExperience)
        .tint(accent)
        .pivotFixedNativeTabBar()
        .overlay(alignment: .top) {
            // A hidden navigation bar lets scrolled text pass behind the
            // clock. Protect that strip without moving the header or the map.
            if selectedDockSection != .map {
                GeometryReader { geometry in
                    let inset = geometry.safeAreaInsets.top
                    Color.pivotBackground.frame(height: inset).offset(y: -inset)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .sensoryFeedback(.selection, trigger: selectedDockSection)
        .onChange(of: store.selectedPark?.id) { _, _ in
            rideQuery = ""
            radarQuery = ""
            rideFilter = .all
        }
        .sheet(isPresented: $showSettings) { PivotSettingsView() }
        .sheet(isPresented: $showParkPicker) {
            ParkPickerView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showAlertSettings) {
            AlertSettingsView()
                .environmentObject(store)
        }
        .overlay(alignment: .top) {
            if let toast = store.toastMessage {
                toastView(toast)
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: toast) {
                        try? await Task.sleep(nanoseconds: 3_500_000_000)
                        if store.toastMessage == toast {
                            withAnimation { store.toastMessage = nil }
                        }
                    }
            }
        }
        .task { await store.bootstrap() }
        .task(id: scenePhase) {
            // Bootstrap can suspend while the scene becomes active. Keep scene
            // ownership separate so its captured launch phase cannot later
            // cancel the current foreground polling generation.
            store.setSceneActive(scenePhase == .active)
        }
    }

    private var waitsTab: some View {
        NavigationStack {
            Group {
                if store.selectedPark != nil {
                    RideListView(query: $rideQuery, filter: $rideFilter, sort: $rideSort,
                        radarOnly: false, usesNativeList: true,
                        nativeHeader: AnyView(waitsHeader), nativeFooter: AnyView(attributionFooter))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            header
                            ParkWelcomeView(onBrowse: { showParkPicker = true })
                        }
                        .padding(.horizontal, PivotLayout.gutter)
                        .padding(.top, 8).padding(.bottom, 22)
                    }.background(Color.pivotBackground)
                        .refreshable { await store.refreshNow() }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .environment(\.pivotScreenIsActive, selectedDockSection == .waits)
    }

    private var waitsHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            topChrome
            // An empty timeline still occupies a VStack slot. Put its spacing
            // inside the visible notice so a healthy feed leaves no blank row.
            RetainedSnapshotNotice(topSpacing: 12)
            if store.selectedPark?.id == 65, store.snapshot?.parkId == 65,
               let event = store.snapshot?.halloweenHorrorNights {
                horrorNightSection(event, showHouses: true).padding(.top, 12)
            }
        }
    }

    private var mapTab: some View {
        NavigationStack {
            ParkMapView(park: store.selectedPark, snapshot: store.snapshot,
                        onChoosePark: { showParkPicker = true }, refreshFailed: store.errorMessage != nil,
                        isRefreshing: store.isRefreshing, onRefresh: { await store.refreshNow() },
                        parkControls: AnyView(mapParkSwitch))
                .id(store.selectedPark?.id)
                .toolbarBackground(.hidden, for: .tabBar)
                .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var showsTab: some View {
        NavigationStack {
            ShowScheduleView(header: topChrome, dayExperience: dayExperience,
                             onChoosePark: { showParkPicker = true })
                .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var moreTab: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: PivotLayout.sectionSpacing) {
                    topChrome
                    moreGroup("App setup") {
                        Button { showSettings = true } label: {
                            moreRow("Settings", icon: "gearshape")
                        }
                        Divider()
                        Button { showParkPicker = true } label: {
                            moreRow("Park & location", icon: "mappin.and.ellipse")
                        }
                        Divider()
                        Button { showAlertSettings = true } label: {
                            moreRow("Ride alerts & Live Activity", icon: "bell")
                        }
                    }
                    moreGroup("Park information") {
                        NavigationLink {
                            ScrollView { parkHoursCard.padding(PivotLayout.gutter) }
                                .background(Color.pivotBackground)
                                .navigationTitle("Park hours & early entry").navigationBarTitleDisplayMode(.inline)
                        } label: { moreRow("Park hours & early entry", icon: "calendar.badge.clock") }
                        Divider()
                        NavigationLink { closuresScreen } label: {
                            moreRow("Closures & park weather", icon: "cloud.sun")
                        }
                        Divider()
                        NavigationLink { FloridaRideDirectoryView(preferred: store.selectedPark) } label: {
                            moreRow("Florida ride profiles", icon: "clock.arrow.circlepath")
                        }
                        .accessibilityIdentifier("florida-ride-directory")
                        Divider()
                        NavigationLink {
                            ScrollView { dataMethod.padding(PivotLayout.gutter) }
                                .background(Color.pivotBackground)
                                .navigationTitle("Data & methods").navigationBarTitleDisplayMode(.inline)
                        } label: { moreRow("Data & methods", icon: "info.circle") }
                    }
                    moreGroup("Current source") {
                        ActiveScreenTimeline(every: 15) { date in
                            Text(store.feedHealth(at: date).status)
                                .font(.subheadline).foregroundStyle(Color.pivotMuted)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 12)
                        }
                        Divider()
                        Button("Refresh ride data now") { Task { await store.refreshNow() } }
                            .buttonStyle(PivotTextButtonStyle())
                            .disabled(store.selectedPark == nil || store.isRefreshing)
                    }
                    attributionFooter.frame(maxWidth: .infinity)
                }
                .padding(.horizontal, PivotLayout.gutter)
                .padding(.top, 8).padding(.bottom, 18)
            }
            .background(Color.pivotBackground)
            .toolbar(.hidden, for: .navigationBar)
        }
        .environment(\.pivotScreenIsActive, selectedDockSection == .data)
    }

    private func moreGroup<Rows: View>(_ title: LocalizedStringKey, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PivotSectionTitle(title).padding(.vertical, 12)
            Divider()
            rows()
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .pivotCard(padding: 0)
    }

    private func moreRow(_ title: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: icon).foregroundStyle(accent)
                    .frame(width: 24).accessibilityHidden(true)
            }
            Text(title).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold)).foregroundStyle(Color.pivotMuted)
                .accessibilityHidden(true)
        }
        .font(.body).foregroundStyle(.primary)
        .padding(.vertical, 12)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }

    private var closuresScreen: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    RetainedSnapshotNotice()
                    radarSelection
                    radarCard { withAnimation { proxy.scrollTo("down-rides", anchor: .top) } }
                    if store.selectedPark != nil {
                        weatherStrip
                        if let estimate = store.snapshot?.weather.lightningDeparture {
                            NativeLightningDepartureCard(estimate: estimate,
                                timeZone: store.selectedPark?.timeZone ?? .current,
                                refreshFailed: store.errorMessage != nil || store.snapshot?.feedHealthy != true)
                        }
                        sourceStrip
                        rideList(radarOnly: true).id("down-rides")
                    }
                }.padding(16)
            }.refreshable { await store.refreshNow() }
        }
        .background(Color.pivotBackground)
        .navigationTitle("Closures & weather").navigationBarTitleDisplayMode(.inline)
    }

    private func dashboardTab(_ section: DashboardSection) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: PivotLayout.sectionSpacing) {
                    VStack(spacing: 0) {
                        topChrome
                        RetainedSnapshotNotice(topSpacing: PivotLayout.sectionSpacing)
                    }
                    if store.selectedPark?.id == 65, store.snapshot?.parkId == 65,
                       let event = store.snapshot?.halloweenHorrorNights {
                        horrorNightSection(event, showHouses: false)
                    }
                    NativeDayPlannerView(
                        experience: dayExperience,
                        onChoosePark: { showParkPicker = true }
                    )
                    attributionFooter
                }.padding(.horizontal, PivotLayout.gutter).padding(.top, 8).padding(.bottom, 18)
            }
            .clipped()
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await store.refreshNow() }
            .background(Color.pivotBackground)
            .toolbar(.hidden, for: .navigationBar)
        }
        .environment(\.pivotScreenIsActive, selectedDockSection == section)
    }

    private func radarCard(onShowDown: @escaping () -> Void) -> some View {
        RadarCardView(
            onChoosePark: { showParkPicker = true },
            onShowRadar: onShowDown
        )
    }

    private func rideList(radarOnly: Bool) -> some View {
        RideListView(
            query: radarOnly ? $radarQuery : $rideQuery,
            filter: $rideFilter,
            sort: $rideSort,
            radarOnly: radarOnly
        )
    }

    private func horrorNightSection(_ event: HorrorNightSnapshot, showHouses: Bool) -> some View {
        NativeHorrorNightPanel(event: event, showHouses: showHouses,
                              refreshFailed: store.errorMessage != nil)
    }

    private var radarSelection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Menu {
                Picker("Featured ride", selection: Binding<Int?>(get: { store.pinnedRadarRideID }, set: { store.pinRadarRide($0) })) {
                    Text("Automatic · highest recent demand").tag(Optional<Int>.none)
                    ForEach(store.reviewedRides) { ride in
                        Text(ride.name).tag(Optional(ride.id))
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    Text(radarSelectionTitle)
                        .font(.body).lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("radar-featured-ride-selection")
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold)).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("radar-featured-ride-picker")
            .accessibilityLabel("Featured ride")
            .accessibilityValue(radarSelectionTitle)
            .accessibilityHint("Choose a ride or use the highest recent demand automatically")
            if let pinned = store.pinnedRadarRideID, store.radarRide?.id != pinned {
                Text("Your pinned ride has no current closure report. Radar will feature other reported closures.")
                    .font(.caption).foregroundStyle(Color.pivotMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .pivotCard(padding: 14)
        .disabled(store.selectedPark == nil)
    }

    private var radarSelectionTitle: String {
        guard let id = store.pinnedRadarRideID else { return "Automatic · highest recent demand" }
        return store.reviewedRides.first(where: { $0.id == id })?.name ?? "Pinned ride unavailable"
    }

    private var attributionFooter: some View {
        Text("Independent park-day information · PIVOT is not affiliated with Disney, Universal, ThemeParks.wiki, or Rope Drop News.")
            .font(.caption)
            .foregroundStyle(Color.pivotMuted)
            .multilineTextAlignment(.center)
            .padding(.vertical, 8)
    }

    private var header: some View {
        let mark = min(brandMarkHeight, 44)
        return HStack(spacing: 8) {
            // The decorative image and the wordmark need separate frames.
            // VoiceOver should measure just the scalable text.
            Image("PivotMark")
                .resizable().scaledToFit().frame(width: mark * 26 / 28, height: mark)
                .foregroundStyle(accent).accessibilityHidden(true)
            Text("PIVOT")
                .font(.title3.bold())
                .tracking(1.6)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("PIVOT header")

            Spacer(minLength: 8)

            alertButton

            Button {
                Task { await store.refreshNow() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 24, height: 24)
                    .rotationEffect(store.isRefreshing && !reduceMotion ? .degrees(360) : .zero)
                    .animation(
                        store.isRefreshing && !reduceMotion
                            ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                            : .default,
                        value: store.isRefreshing
                    )
            }
            .buttonStyle(PivotIconButtonStyle())
            .disabled(store.selectedPark == nil || store.isRefreshing)
            .accessibilityLabel("Refresh ride data now")
        }
    }

    private var alertButton: some View {
        Button { showAlertSettings = true } label: {
            Image(systemName: store.alertsEnabled ? "bell.badge.fill" : "bell")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(store.alertsEnabled ? Color.pivotMint : Color.primary)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(PivotIconButtonStyle())
        .accessibilityLabel(store.alertsEnabled ? "Ride alerts on" : "Set up ride alerts")
    }

    private var topChrome: some View {
        VStack(alignment: .leading, spacing: 12) {
            header.zIndex(1)
            parkSwitch
        }
    }

    private var mapParkSwitch: some View {
        Button { showParkPicker = true } label: {
            HStack(spacing: 10) {
                Image(systemName: ParkArtworkCatalog.symbol(for: store.selectedPark))
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                let title = store.selectedPark?.name ?? "Choose your park"
                Group {
                    if typeSize >= .accessibility3 {
                        ViewThatFits(in: .horizontal) {
                            Text(title).fixedSize()
                            Text("Park").fixedSize()
                        }
                    } else {
                        Text(title).lineLimit(2).minimumScaleFactor(0.7)
                    }
                }
                .font(.headline)
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .pivotFloatingControl(in: Capsule())
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Change park. Current park: \(store.selectedPark?.name ?? "none")")
    }

    private var parkSwitch: some View {
        ParkBannerView(park: store.selectedPark,
                       hours: store.selectedPark.flatMap { store.parkHours(for: $0) },
                       isLocating: store.locationStatus == .searching,
                       onChoosePark: { showParkPicker = true })
    }

    private var sourceStrip: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let health = store.feedHealth(at: context.date)
            sourceStrip(health: health)
        }
    }

    private func sourceStrip(health: DashboardFeedHealth) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                PivotStatusDot(color: health.isLive ? .pivotMint : .orange)
                Text(health.status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.caption)
                    .foregroundStyle(Color.pivotMuted)
            }

            Text("Waits & operating status: ThemeParks.wiki \(themeSourceHealth) · PIVOT checks every 15s")
                .font(.caption2)
                .foregroundStyle(Color.pivotMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.pivotSurface.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.pivotBorder, lineWidth: 1)
        }
    }

    @ViewBuilder
    private var weatherStrip: some View {
        if let weather = store.snapshot?.weather {
            TimelineView(.periodic(from: .now, by: 1)) { context in
            let inferredRides = store.snapshot?.rides.filter {
                $0.status == .down && $0.delayEvidence?.weatherOriginSignal == "RADAR_CLOSURE_WAVE"
            } ?? []
            let contradictoryOpenDescription = inferredRides.compactMap {
                $0.delayEvidence?.closureWaveOpenNonVetoDescription
            }.first
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) {
                    weatherCondition(weather)
                    Spacer()
                    lightningCondition(
                        weather,
                        at: context.date,
                        inferredWeatherClosureCount: inferredRides.count,
                        contradictoryOpenDescription: contradictoryOpenDescription
                    )
                }
                VStack(alignment: .leading, spacing: 16) {
                    weatherCondition(weather)
                    Divider().overlay(Color.pivotBorder)
                    lightningCondition(
                        weather,
                        at: context.date,
                        inferredWeatherClosureCount: inferredRides.count,
                        contradictoryOpenDescription: contradictoryOpenDescription
                    )
                }
            }
            .pivotCard(padding: 16)
            }
        }
    }

    private func weatherCondition(_ weather: WeatherSnapshot) -> some View {
        HStack(spacing: 11) {
            Image(systemName: "cloud.sun.fill")
                .foregroundStyle(Color.pivotWeather)
                .font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                Text(weatherTitle(weather))
                    .font(.subheadline.weight(.semibold))
                Text("\(weather.location.parkName) coordinate · NOAA/NWS")
                    .font(.caption2)
                    .foregroundStyle(Color.pivotMuted)
            }
        }
    }

    private func lightningCondition(
        _ weather: WeatherSnapshot,
        at now: Date,
        inferredWeatherClosureCount: Int,
        contradictoryOpenDescription: String?
    ) -> some View {
        let health = DashboardLightningHealth.presentation(lightning: weather.lightning, feedHealth: store.feedHealth(at: now), at: now)
        let state = weather.lightning.clearanceState
        let radius = weather.lightning.sampleRadiusMiles > 0 ? weather.lightning.sampleRadiusMiles : 5
        let radiusLabel = radius.rounded() == radius ? "\(Int(radius))" : String(format: "%.1f", radius)
        let required = max(1, weather.lightning.requiredClearMinutes ?? 30)
        let clearMinutes = max(0, weather.lightning.clearMinutes ?? 0)
        let detected = health.isCurrent && (inferredWeatherClosureCount >= 2 ||
            (state == "ACTIVE" || state == "COUNTDOWN"))
        let title: String
        let detail: String
        if !health.isCurrent {
            title = health.title
            detail = "Current lightning conditions cannot be verified. Last observation \(ParkTimeFormatter.observationTime(weather.lightning.sourceUpdatedAt)); last check \(ParkTimeFormatter.observationTime(weather.lightning.checkedAt))."
        } else if weather.lightning.sourceKind == "GLM", let glm = weather.lightning.glm {
            title = glm.state == "VERIFIED" ? "Estimated weather-clear interval complete" : glm.state == "UNKNOWN" ? "Lightning timer · coverage incomplete" : "Weather-clear estimate · \(glm.clearMinutes)/30 min observed"
            detail = "Last GLM detection \(ParkTimeFormatter.observationTime(glm.lastDetectedAt)) · target \(ParkTimeFormatter.observationTime(glm.targetAt)). Only newer detections move the target; missing observations do not count as clear. Locations are approximate, not exact ground strikes."
        } else if inferredWeatherClosureCount >= 2 {
            title = "Weather impact detected · \(inferredWeatherClosureCount) exposed rides down"
            detail = "Newest lightning frame does not yet cover the closure wave · synchronized park closures corroborated by live NOAA radar and NWS storm context\(contradictoryOpenDescription.map { " · \($0)" } ?? "")"
        } else if weather.lightning.status != "LIVE" {
            title = "Lightning data updating"
            detail = "NOAA nowCOAST \(radiusLabel)-mile zone is not current · \(weather.lightning.completeFrames30Minutes ?? 0) complete recent frames"
        } else if state == "ACTIVE" {
            let nearest = weather.lightning.nearestPositiveSampleMiles.map { String(format: " · nearest positive sample %.1f mi", $0) } ?? ""
            title = "Mapped lightning inside \(radiusLabel) mi"
            detail = "NOAA positive sample\(nearest) · 30-minute clock uses the possible strike time inside the 15-minute density interval · conservative clear end \(ParkTimeFormatter.dateTime(weather.lightning.clearanceAt))"
        } else if state == "COUNTDOWN" {
            title = "Mapped clear interval · \(clearMinutes)/\(required) min"
            detail = "No mapped in-zone detection in complete NOAA frames · target \(ParkTimeFormatter.dateTime(weather.lightning.clearanceAt)) · \(radarTrendText(weather.radar?.trend))"
        } else if state == "VERIFIED" {
            title = "Mapped lightning-clear interval complete"
            detail = "\(required)-minute mapped clear interval complete at \(ParkTimeFormatter.dateTime(weather.lightning.clearanceVerifiedAt ?? weather.lightning.clearanceAt)) · park operations decide reopening"
        } else if weather.lightning.lastDensityDetectedAt != nil {
            title = "Waiting for a complete clear interval"
            detail = "Last in-zone sample \(ParkTimeFormatter.dateTime(weather.lightning.lastDensityDetectedAt)) · \(weather.lightning.completeFrames30Minutes ?? 0) complete NOAA frames · \(radarTrendText(weather.radar?.trend))"
        } else {
            title = "No mapped lightning inside \(radiusLabel) mi"
            detail = "No mapped detections in the available observations · \(radarTrendText(weather.radar?.trend)) · \(weather.lightning.completeFrames30Minutes ?? 0) complete NOAA frames"
        }
        let rule = inferredWeatherClosureCount >= 2
            ? "Park-specific provisional fallback · no verified strike claimed · modeled restart buffer; scalar radar intensity does not measure storm departure."
            : "Mapped observations are approximate. The \(required)-minute interval is a PIVOT model; park operators decide closures and reopening."
        return HStack(spacing: 10) {
            Image(systemName: detected ? "bolt.fill" : "bolt.slash")
                .foregroundStyle(detected ? Color.pivotWeather : Color.pivotMuted)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.semibold))
                DisclosureGroup("Weather & lightning details") {
                    VStack(alignment: .leading, spacing: 8) {
                        if let glm = weather.lightning.glm {
                            Text("GOES-\(glm.satellite) GLM · \(glm.status.lowercased()) · observed through \(ParkTimeFormatter.observationTime(glm.observedThrough)) · \(weather.lightning.sourceKind == "GLM" ? "detection-time clock" : "density fallback clock")")
                                .foregroundStyle(Color.pivotMuted)
                        }
                        Text(detail).foregroundStyle(Color.pivotMuted)
                        Text(rule).foregroundStyle(Color.pivotWeather)
                    }
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                }
                .font(.caption)
                .tint(Color.pivotWeather)
            }
        }
    }

    private func radarTrendText(_ trend: String?) -> String {
        switch trend {
        case "CLEAR": "Radar clear"
        case "EXITING": "Radar reflectivity decreasing"
        case "BUILDING": "Radar echoes building"
        case "STEADY": "Radar echoes steady"
        default: "Radar updating"
        }
    }

    private func weatherTitle(_ weather: WeatherSnapshot) -> String {
        let temperature = weather.temperatureF.map { " · \(Int($0.rounded()))°" } ?? ""
        let rain = weather.precipitationChance.map { " · \(Int($0.rounded()))% rain" } ?? ""
        return (weather.condition ?? "Weather updating") + temperature + rain
    }

    @ViewBuilder
    private var parkHoursCard: some View {
        if let park = store.selectedPark {
            if let hours = store.parkHours(for: park) {
                VStack(alignment: .leading, spacing: 14) {
                    PivotSectionTitle("Park hours")
                    Text(park.name).font(.headline)
                    Text("\(hours.date) · Park local time").font(.subheadline).foregroundStyle(Color.pivotMuted)
                    Divider()
                    periodRow("Park open", period: hours.regular, fallback: "Hours updating", park: park)
                    Divider()
                    periodRow(hours.earlyEntry?.label ?? "Early entry", period: hours.earlyEntry,
                              fallback: "Not posted", park: park)
                    Divider()
                    if hours.stale {
                        Label("Saved schedule · refresh pending", systemImage: "clock.arrow.circlepath")
                            .font(.footnote).foregroundStyle(Color.pivotWarning)
                    }
                    if let warning = hours.warning {
                        Text(warning).font(.footnote).foregroundStyle(Color.pivotWarning)
                    }
                    Text("Checked \(ParkTimeFormatter.dateTime(hours.fetchedAt, timeZone: park.timeZone))")
                        .font(.footnote).foregroundStyle(Color.pivotMuted)
                    if let url = URL(string: hours.source.url) {
                        Link(destination: url) {
                            Label("Schedule on ThemeParks.wiki", systemImage: "arrow.up.right")
                                .font(.subheadline.weight(.semibold)).pivotTouchTarget()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).pivotCard()
            } else {
                ContentUnavailableView {
                    Label("Waiting for park hours", systemImage: "clock")
                } description: {
                    Text("A schedule for \(park.name) hasn’t arrived yet.")
                } actions: {
                    Button("Check again") { store.loadParkHours(for: [park]) }
                }
            }
        } else {
            Button { showParkPicker = true } label: {
                Label("Choose a park to see hours", systemImage: "calendar").pivotTouchTarget()
            }
        }
    }

    private func periodRow(_ title: String, period: ParkHoursPeriod?, fallback: String, park: FloridaPark) -> some View {
        let value = period.map {
            ParkTimeFormatter.time($0.openingTime, timeZone: park.timeZone) + " – "
            + ParkTimeFormatter.time($0.closingTime, timeZone: park.timeZone)
        } ?? fallback
        return dataRow(title, value)
    }

    private var dataMethod: some View {
        VStack(alignment: .leading, spacing: PivotLayout.sectionSpacing) {
            VStack(alignment: .leading, spacing: 12) {
                PivotSectionTitle("Park data")
                dataRow("ThemeParks.wiki updated", ParkTimeFormatter.dateTime(store.snapshot?.themeParksWikiUpdatedAt))
                dataRow("PIVOT fetched", ParkTimeFormatter.dateTime(store.snapshot?.fetchedAt))
                dataRow("PIVOT auto-check", "Every 5 seconds while open")
                dataRow("ThemeParks.wiki cadence", "Source updates on its own schedule")
                dataRow("Wait & status source", "ThemeParks.wiki current ride feed")
                dataRow("Showtimes", "Selected park’s full daily provider schedule")
                dataRow("Park hours", ParkTimeFormatter.dateTime(store.snapshot?.parkHours?.fetchedAt))
                dataRow("Park-hours refresh", "At the selected park’s local midnight")
                dataRow("Theme status", themeDataStatus)
                dataRow("NWS conditions", ParkTimeFormatter.dateTime(store.snapshot?.weather.nws.observedAt))
                dataRow("NOAA last checked", ParkTimeFormatter.dateTime(store.snapshot?.weather.lightning.checkedAt))
                dataRow("NOAA lightning frame", ParkTimeFormatter.dateTime(store.snapshot?.weather.lightning.sourceUpdatedAt))
                dataRow("NOAA radar frame", ParkTimeFormatter.dateTime(store.snapshot?.weather.radar?.sourceUpdatedAt))
                dataRow("Weather location", weatherLocationDescription)
                dataRow("Park timezone", store.snapshot?.park.timezone ?? "Choose a park")
            }
            .font(.subheadline)
            .pivotCard()
            VStack(alignment: .leading, spacing: 6) {
                PivotSectionTitle("How PIVOT works")
                Divider()
                DisclosureGroup("Planning and schedules") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Plan starts with your selected rides and must-dos. Marking a ride done uses it as your next starting point. Meals, shows and return windows reserve walking and arrival time. Plan compares a closure or a posted wait increase of at least 15 minutes with your saved order. Review a swap before tapping to change the route. Undo restores your order. Park data can change, so check the signs and published showtimes. A day pack is a separate offline copy.")
                        Text("Shows and entertainment are a separate daily schedule stream. PIVOT displays every published performance time for the selected park, preserves the full schedule after times pass, and clearly distinguishes a completed day, no scheduled performances, and a provider outage. Showtimes are not ride waits and never enter Reopen Radar.")
                        Text("Park hours and early entry come from each selected park’s dated ThemeParks.wiki schedule. Every park has its own local-date cache, so schedules and operating boundaries cannot leak between properties or time zones. A prior schedule is labeled stale if the provider is temporarily unavailable.")
                    }
                    .font(.subheadline).foregroundStyle(Color.pivotMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                }
                Divider()
                DisclosureGroup("Ride updates") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("PIVOT covers \(FloridaPark.allCases.count) reviewed parks across Disney, Universal, United Parks, the legacy Cedar Fair portfolio, and the legacy Six Flags portfolio. The list contains reviewed ride attractions and ride-like queued experiences; stage shows, meet-and-greets, play areas, walkthroughs, duplicate queues, and unreviewed entries are excluded.")
                        Text("ThemeParks.wiki supplies PIVOT’s posted waits and operating status for each reviewed ride. PIVOT checks the selected park every 5 seconds while the app is active, but the provider updates on its own schedule. Reviewed operator refurbishment schedules, including expected reopen dates when published, override stale live statuses and are excluded from unexpected-downtime learning.")
                    }
                    .font(.subheadline).foregroundStyle(Color.pivotMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                }
                Divider()
                DisclosureGroup("Reopening forecasts") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Forecasts are independent PIVOT estimates, not park-supplied reopening times, and cannot guarantee when a ride will resume.")
                        Text("Weather-delay estimates use only fresh NOAA lightning-density frames for the selected park. Each frame covers 15 minutes, not an exact strike time. The conditional reopening range assumes no further lightning within the modeled five-mile zone and adds restart time. Radar, closure waves, and GLM do not create weather labels. Stale data is not a safety all-clear. Raw closure history is retained, while sufficiently supported per-ride outliers are excluded from normal reopening estimates.")
                        Text("If a weather-exposed ride closes before a later lightning period, PIVOT keeps the ride-history forecast unchanged through its latest window. Lightning constrains a follow-up only after that window fully ends, a newer source update still confirms the ride down, and the selected park’s five-mile clear clock remains incomplete. If lightning clears first, the normal ride follow-up stays in control. At a later weather handoff, the ride portion is right-censored and only the weather-recovery tail is scored, preventing storm-held time from inflating breakdown history.")
                        Text("PIVOT learns from eligible closures it observes. Confirmed reopenings become completed episodes; active or interrupted episodes remain right-censored instead of being treated as reopenings. Same-ride history leads when available, followed by park, destination, operator-and-climate cohort, and the PIVOT network baseline. Active forecasts never train themselves.")
                        Text("Each issued forecast is anchored to the observed outage and stays fixed instead of sliding forward with the clock. Operational windows are capped at 40–60 minutes by evidence depth; active weather windows at 60 minutes and verified-clearance restart windows at 30. If a fresh report confirms a ride is still down after its window ends, PIVOT records the miss and issues a new conditional follow-up window. A new positive in-zone lightning frame can reset a weather window once, and complete frames reaching 30 clear minutes can issue one clearance-confirmed revision. Earlier windows remain retained for audit and are scored only against the part of the episode they modeled.")
                        Text("Rope Drop News rolling reliability can add a very low-weight, shape-preserving cold-start adjustment for a matched ride. It is aggregate-only—not event-level—and contributes zero closures or park days to PIVOT’s evidence counts.")
                    }
                    .font(.subheadline).foregroundStyle(Color.pivotMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                }
                Divider()
                DisclosureGroup("Ride alerts and Live Activity") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Ride alerts are stored only on this device and follow the selected park. Choosing No park pauses requests, alerts, and the Live Activity. iOS suspends PIVOT’s 5-second checks after the app leaves the foreground, so the Live Activity marks itself stale rather than implying background freshness.")
                    }
                    .font(.subheadline).foregroundStyle(Color.pivotMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                }
                Divider()
                DisclosureGroup("Sources") {
                    VStack(alignment: .leading, spacing: 12) {
                        Link("Powered by ThemeParks.wiki ↗", destination: URL(string: "https://www.themeparks.wiki/")!).pivotTouchTarget()
                        Link("Universal Orlando refurbishment schedules ↗", destination: URL(string: "https://www.universalorlando.com/web/en/us/things-to-do/rides-attractions/jurassic-park-river-adventure")!).pivotTouchTarget()
                        Link("Data from Rope Drop News, CC BY 4.0 ↗", destination: URL(string: "https://ropedropnews.com/developers")!).pivotTouchTarget()
                        Link("NOAA / National Weather Service ↗", destination: URL(string: "https://www.weather.gov/")!).pivotTouchTarget()
                        Link("NOAA nowCOAST lightning density and radar ↗", destination: URL(string: "https://nowcoast.noaa.gov/")!).pivotTouchTarget()
                    }
                    .font(.subheadline).foregroundStyle(Color.pivotMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                }
            }
            .disclosureGroupStyle(PivotDisclosureStyle())
            .pivotCard()
        }.tint(accent)
    }

    private var themeSourceHealth: String {
        guard let theme = store.snapshot?.themeParksWiki, theme.available else { return "unavailable" }
        return theme.cacheStale ? "stale" : "live"
    }

    private var themeDataStatus: String {
        guard let theme = store.snapshot?.themeParksWiki, theme.available else {
            return store.snapshot == nil ? "Choose a park" : "Temporarily unavailable"
        }
        let freshness = theme.cacheStale ? "stale" : "live"
        return "\(freshness) · \(theme.matchedRideCount) ride matches"
    }

    private var weatherLocationDescription: String {
        guard let location = store.snapshot?.weather.location else { return "Choose a park" }
        return String(
            format: "%@ · %.4f, %.4f",
            location.parkName,
            location.latitude,
            location.longitude
        )
    }

    private func dataRow(_ title: String, _ value: String) -> some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            Text(title).foregroundStyle(Color.pivotMuted)
            if typeSize < .xxLarge { Spacer(minLength: 0) }
            Text(value).fontWeight(.medium)
                .multilineTextAlignment(typeSize >= .xxLarge ? .leading : .trailing)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toastView(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(Color.pivotMint)
                .accessibilityHidden(true)
            Text(message)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .pivotFloatingControl(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
    }
}

private extension View {
    @ViewBuilder
    func pivotFixedNativeTabBar() -> some View {
        if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior(.never)
        } else {
            self
        }
    }
}

private struct PivotScreenIsActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var pivotScreenIsActive: Bool {
        get { self[PivotScreenIsActiveKey.self] }
        set { self[PivotScreenIsActiveKey.self] = newValue }
    }
}

/// Hidden tabs keep their scroll and view state without scheduling freshness
/// layout every second. Returning to the tab immediately evaluates the new time.
struct ActiveScreenTimeline<Content: View>: View {
    @Environment(\.pivotScreenIsActive) private var isActive
    private let interval: TimeInterval
    private let content: (Date) -> Content

    init(every interval: TimeInterval = 1, @ViewBuilder content: @escaping (Date) -> Content) {
        self.interval = interval
        self.content = content
    }

    var body: some View {
        if isActive {
            TimelineView(.periodic(from: .now, by: interval)) { context in
                content(context.date)
            }
        } else {
            content(Date())
        }
    }
}

/// A single freshness warning for every dashboard tab and the full-screen ride
/// detail. Time alone can expire a retained snapshot, even without a new response.
struct RetainedSnapshotNotice: View {
    @EnvironmentObject private var store: DashboardStore
    var topSpacing: CGFloat = 0

    var body: some View {
        ActiveScreenTimeline { date in
            let health = store.feedHealth(at: date)
            if let guidance = health.retainedGuidance {
                VStack(alignment: .leading, spacing: 5) {
                    Label(health.status, systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.orange)
                    Text(guidance)
                        .font(.caption)
                        .foregroundStyle(Color.pivotMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .pivotCard(padding: 14)
                .padding(.top, topSpacing)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("retained-snapshot-notice")
            }
        }
    }
}
