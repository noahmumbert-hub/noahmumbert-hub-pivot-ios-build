import SwiftUI

private enum ParkOperatorFilter: String, CaseIterable, Identifiable {
    case all = "All parks"
    case disney = "Disney"
    case universal = "Universal"
    case unitedParks = "United Parks"
    case merlin = "Merlin"
    case legacyCedarFair = "Legacy Cedar Fair"
    case legacySixFlags = "Legacy Six Flags"

    var id: String { rawValue }
    var title: String { rawValue.replacingOccurrences(of: "Legacy ", with: "") }

    func parks(matching query: String = "") -> [FloridaPark] {
        ParkBrowser.parks.filter { park in
            (self == .all || park.portfolioName == rawValue) && ParkBrowser.matches(park, query: query)
        }
    }
}

enum ParkBrowser {
    static let parks: [FloridaPark] = {
        let featured: [FloridaPark] = [.magicKingdom, .epcot, .hollywoodStudios, .animalKingdom,
                                       .universalStudiosFlorida, .islandsOfAdventure, .epicUniverse, .volcanoBay,
                                       .disneyland, .disneyCaliforniaAdventure, .universalStudiosHollywood,
                                       .blizzardBeach, .typhoonLagoon, .legolandFlorida, .peppaPigFlorida]
        return featured + FloridaPark.allCases.filter { !featured.contains($0) }
    }()

    static func location(_ park: FloridaPark) -> String {
        guard let city = ParkArtworkCatalog.destination(park)?.city else { return park.region }
        return "\(city), \(park.region)"
    }

    static func matches(_ park: FloridaPark, query: String) -> Bool {
        func words(_ text: String) -> [Substring] {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
                .split { !$0.isLetter && !$0.isNumber }
        }
        let search = words(query)
        guard !search.isEmpty else { return true }
        let aliases = switch park {
        case .disneyland: "Disneyland Park"
        case .disneyCaliforniaAdventure: "DCA"
        case .universalStudiosHollywood: "USH"
        case .blizzardBeach, .typhoonLagoon: "Orlando water park"
        default: ""
        }
        let parkText = [park.name, location(park), park.destination, park.operatorName,
                        park.portfolioName, park.country, aliases,
                        park.region == "CA" ? "California" : park.region == "FL" ? "Florida" : ""].joined(separator: " ")
        let index = words(parkText).joined(separator: " ")
        return search.allSatisfy { index.contains($0) }
    }
}

private struct ParkGallery: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.pivotAccent) private var accent
    @EnvironmentObject private var store: DashboardStore
    let parks: [FloridaPark]
    let select: (FloridaPark) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 260 : 146), spacing: 12)],
                  spacing: 12) {
            ForEach(parks) { park in
                let selected = park == store.selectedPark
                let shape = RoundedRectangle(cornerRadius: PivotLayout.cornerRadius, style: .continuous)
                Button { select(park) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(park.name).font(.subheadline.bold())
                        Text(ParkBrowser.location(park)).font(.caption)
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.bottom, 12).padding(.top, 58)
                    .frame(maxWidth: .infinity, minHeight: 148, maxHeight: .infinity, alignment: .bottomLeading)
                    .background {
                        GeometryReader { geometry in
                            Image(ParkArtworkCatalog.destination(park)?.assetName ?? "Twilight")
                                .resizable().scaledToFill()
                                .frame(width: geometry.size.width, height: geometry.size.height)
                                .overlay {
                                    LinearGradient(colors: [.clear, .black.opacity(0.15), .black.opacity(0.82), .black.opacity(0.97)],
                                                   startPoint: .top, endPoint: .bottom)
                                }
                                .clipped()
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(selected ? accent : Color.pivotBorder, lineWidth: selected ? 2 : 0.5)
                    }
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill").font(.title3)
                                .foregroundStyle(.white, Color(red: 0.02, green: 0.4, blue: 0.33))
                                .padding(10).accessibilityHidden(true)
                        }
                    }
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("park-tile-\(park.id)")
            }
        }
    }
}

private struct ParkCreditsLink: View {
    var body: some View {
        NavigationLink {
            List(ParkBrowser.parks) { park in
                if let cover = ParkArtworkCatalog.destination(park), let source = cover.sourceURL {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(park.name).font(.headline)
                        Link(cover.credit ?? "Original photo", destination: source).pivotTouchTarget()
                        if let license = cover.license {
                            if let link = cover.licenseURL { Link(license, destination: link).pivotTouchTarget() }
                            else { Text(license) }
                        }
                        Text("Cropped and shaded for readability.").font(.footnote).foregroundStyle(Color.pivotMuted)
                    }.buttonStyle(.plain).listRowBackground(Color.pivotSurface)
                }
            }
            .parkDashboardListStyle()
            .navigationTitle("Park photography")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
        } label: {
            Label("Park photo credits", systemImage: "info.circle").font(.footnote).pivotTouchTarget()
        }
    }
}

struct ParkWelcomeView: View {
    @EnvironmentObject private var store: DashboardStore
    @Environment(\.pivotAccent) private var accent
    @State private var group = ParkOperatorFilter.all
    let onBrowse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Find your park").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("Live wait times, show schedules, and ride reopening estimates.")
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                Button(action: onBrowse) {
                    Label("Search by park or city", systemImage: "magnifyingglass")
                        .font(.body)
                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).padding(.horizontal, 12)
                        .background(.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.4)) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Change park. Current park: none")
                .accessibilityHint("Search by park or city")
                Button { store.requestParkFromLocation() } label: {
                    Label(store.locationStatus == .searching ? "Finding your park…" : "Near me", systemImage: "location")
                        .font(.subheadline.bold()).foregroundStyle(Color(red: 0.03, green: 0.1, blue: 0.1))
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background(Color(red: 0.47, green: 0.89, blue: 0.75), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain).disabled(store.locationStatus == .searching)
                if store.locationStatus != .idle && store.locationStatus != .searching {
                    Text(store.locationStatus.label).font(.caption)
                }
            }
            .foregroundStyle(.white)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                GeometryReader { geometry in
                    Image("Twilight").resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .trailing)
                        .overlay {
                            LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.46)],
                                           startPoint: .leading, endPoint: .trailing)
                        }.clipped()
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: PivotLayout.cornerRadius, style: .continuous))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ParkOperatorFilter.allCases) { item in
                        let selected = item == group
                        Button { group = item } label: {
                            Text(item.title).font(.subheadline.weight(.medium))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .foregroundStyle(selected ? accent : Color.primary)
                                .background(selected ? accent.opacity(0.12) : Color.pivotSurface, in: Capsule())
                                .overlay { Capsule().strokeBorder(selected ? accent.opacity(0.45) : Color.pivotBorder) }
                                .pivotTouchTarget()
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            ParkGallery(parks: group.parks()) { store.selectPark($0) }
            ParkCreditsLink().foregroundStyle(Color.pivotMuted)
        }
    }
}

struct ParkPickerView: View {
    @Environment(\.pivotAccent) private var accent
    @Environment(\.dynamicTypeSize) private var type
    @EnvironmentObject private var store: DashboardStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("pivot:park-grid") private var gallery = true
    @State private var query = ""
    @State private var operatorFilter = ParkOperatorFilter.all

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                picker(at: context.date)
                    .task(id: FloridaPark.allCases.map {
                        ParkHoursSnapshot.localDate(for: $0, at: context.date)
                    }.joined(separator: "|")) { store.loadParkHours() }
            }
            .navigationTitle("Choose a park")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search by park or city")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Park operator", selection: $operatorFilter) {
                            ForEach(ParkOperatorFilter.allCases) { Text($0.title).tag($0) }
                        }
                    } label: {
                        Image(systemName: operatorFilter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .accessibilityLabel("Filter parks by operator").accessibilityValue(operatorFilter.title)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onChange(of: store.locationStatus) { _, status in
            if case .found = status { dismiss() }
        }
    }

    private func select(_ park: FloridaPark?) {
        store.selectPark(park)
        dismiss()
    }

    private func picker(at now: Date) -> some View {
        let parks = operatorFilter.parks(matching: query)
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return List {
            if !searching {
                Section {
                    Button { store.requestParkFromLocation() } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.locationStatus == .searching ? "Finding your park…" : "Use my location")
                                    .foregroundStyle(.primary)
                                if store.locationStatus != .idle && store.locationStatus != .searching {
                                    Text(store.locationStatus.label).font(.caption).foregroundStyle(Color.pivotMuted)
                                }
                            }
                        } icon: { Image(systemName: "location") }.frame(minHeight: 44)
                    }.disabled(store.locationStatus == .searching)
                    Button { select(nil) } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("No park").foregroundStyle(.primary)
                                Text("Pause ride data and alerts").font(.caption).foregroundStyle(Color.pivotMuted)
                            }
                        } icon: { Image(systemName: "bell.slash") }.frame(minHeight: 44)
                    }
                }.listRowBackground(Color.pivotSurface)
                Picker("Park view", selection: $gallery) {
                    Text("Photos").tag(true)
                    Text("Park hours").tag(false)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            if operatorFilter != .all {
                Button { operatorFilter = .all } label: {
                    Label("Clear \(operatorFilter.title) filter", systemImage: "xmark.circle")
                }.listRowBackground(Color.pivotSurface)
            }
            if parks.isEmpty {
                ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
            } else if gallery && !searching {
                ParkGallery(parks: parks) { select($0) }
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                Section {
                    ForEach(parks) { park in parkRow(park, at: now) }
                }.listRowBackground(Color.pivotSurface)
            }
            if !searching {
                ParkCreditsLink().listRowBackground(Color.clear).foregroundStyle(Color.pivotMuted)
            }
        }
        .parkDashboardListStyle(topMargin: searching ? 12 : 0)
        .scrollDismissesKeyboard(.interactively)
    }

    private func parkRow(_ park: FloridaPark, at now: Date) -> some View {
        Button { select(park) } label: {
            HStack(spacing: 12) {
                if !type.isAccessibilitySize, let cover = ParkArtworkCatalog.destination(park) {
                    Image(cover.assetName).resizable().scaledToFill().frame(width: 54, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(park.name).font(.headline)
                    Text(ParkBrowser.location(park)).font(.caption).foregroundStyle(Color.pivotMuted)
                    if let hours = store.parkHours(for: park, at: now) {
                        Text(scheduleLine(hours, park: park)).font(.caption.weight(.semibold))
                        Text(earlyEntryLine(hours, park: park)).font(.caption)
                        if hours.stale { Text("Saved schedule").font(.caption).foregroundStyle(Color.pivotWarning) }
                    } else {
                        Text("Park hours updating").font(.caption).foregroundStyle(Color.pivotMuted)
                    }
                }.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if store.selectedPark == park {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                }
            }.contentShape(Rectangle()).padding(.vertical, 4)
        }.buttonStyle(.plain)
    }

    private func scheduleLine(_ hours: ParkHoursSnapshot, park: FloridaPark) -> String {
        guard let regular = hours.regular else { return "Park hours updating" }
        return "Park open · " + ParkTimeFormatter.time(regular.openingTime, timeZone: park.timeZone) + "–" + ParkTimeFormatter.time(regular.closingTime, timeZone: park.timeZone)
    }

    private func earlyEntryLine(_ hours: ParkHoursSnapshot, park: FloridaPark) -> String {
        guard let earlyEntry = hours.earlyEntry else { return "Early entry · Not posted" }
        return earlyEntry.label + " · " + ParkTimeFormatter.time(earlyEntry.openingTime, timeZone: park.timeZone) + "–" + ParkTimeFormatter.time(earlyEntry.closingTime, timeZone: park.timeZone)
    }
}
