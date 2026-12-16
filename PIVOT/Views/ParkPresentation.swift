import SwiftUI

/// Media stays keyed to stable park and ride IDs. A missing image never borrows
/// another park's photo, and artwork has no influence on live operational data.
struct ParkArtwork: Decodable {
    let parkId: Int
    let rideId: Int
    let assetName: String
    let url: URL
    let sourceURL: URL
    let credit: String
    let license: String
    let licenseURL: URL
    let alt: String

    var photo: RidePhoto {
        RidePhoto(url: url, sourceURL: sourceURL, credit: credit,
                  license: license, licenseURL: licenseURL, alt: alt)
    }
}

enum ParkArtworkCatalog {
    private struct Catalog: Decodable {
        let records: [ParkArtwork]
        let destinations: [ParkDestination]
    }
    private static let catalog: Catalog? = {
        guard let url = Bundle.main.url(forResource: "park-artwork", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Catalog.self, from: data)
    }()
    static let records = catalog?.records ?? []
    static let destinations = catalog?.destinations ?? []

    static func destination(_ park: FloridaPark) -> ParkDestination? {
        destinations.first { $0.id == park.id }
    }

    static func ride(parkID: Int?, rideID: Int) -> ParkArtwork? {
        records.first { $0.parkId == parkID && $0.rideId == rideID }
    }

    static func hero(for park: FloridaPark) -> ParkArtwork? {
        let preferred = [5: 159, 6: 129, 7: 123]
        return records.first { $0.parkId == park.id && $0.rideId == preferred[park.id] }
            ?? records.first { $0.parkId == park.id }
    }

    static func symbol(for park: FloridaPark?) -> String {
        guard let park else { return "mappin.and.ellipse" }
        switch park {
        case .epcot: return "globe.americas.fill"
        case .magicKingdom, .disneyland: return "sparkles"
        case .disneyCaliforniaAdventure: return "sun.max.fill"
        case .hollywoodStudios, .universalStudiosFlorida, .universalStudiosHollywood: return "film.fill"
        case .animalKingdom, .buschGardensTampaBay, .sixFlagsDiscoveryKingdom: return "leaf.fill"
        case .legolandFlorida: return "square.grid.2x2.fill"
        case .peppaPigFlorida: return "balloon.fill"
        case .seaWorldOrlando, .volcanoBay, .blizzardBeach, .typhoonLagoon, .hurricaneHarborLosAngeles,
             .hurricaneHarborNewJersey, .hurricaneHarborPhoenix, .schlitterbahnNewBraunfels: return "water.waves"
        case .epicUniverse: return "sparkle"
        default: return "ticket.fill"
        }
    }
}

/// Park photography is bundled separately from the downloadable ride illustrations.
struct ParkDestination: Decodable, Identifiable {
    let id: Int
    let city: String
    let credit: String?
    let sourceURL: URL?
    let license: String?
    let licenseURL: URL?
    var assetName: String {
        if sourceURL != nil { return "ParkCover-\(id)" }
        switch FloridaPark(rawValue: id) {
        case .legolandFlorida, .peppaPigFlorida: return "Twilight"
        default: return "WaterPark"
        }
    }
}

struct ParkBannerView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let park: FloridaPark?
    let hours: ParkHoursSnapshot?
    let isLocating: Bool
    let onChoosePark: () -> Void
    @State private var showPhotoCredit = false

    private var cover: ParkDestination? { park.flatMap(ParkArtworkCatalog.destination) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onChoosePark) {
                HStack(spacing: 10) {
                    if typeSize < .accessibility3 {
                        Image(systemName: ParkArtworkCatalog.symbol(for: park))
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color(red: 0.47, green: 0.89, blue: 0.75))
                            .frame(width: 44, height: 44)
                            .background(.white.opacity(0.11), in: Circle())
                    }
                    Text(park?.name ?? "Choose your park")
                        .font(.title3.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 0)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Change park. Current park: \(park?.name ?? "none")")

            if let park {
                Rectangle().fill(.white.opacity(0.18)).frame(width: 164, height: 1).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    scheduleLine("Park hours", value: hours?.regular.map { timeRange($0, park: park) } ?? "Updating", icon: "clock", identifier: "park-hours")
                    scheduleLine(hours?.earlyEntry?.label ?? "Early entry",
                                 value: hours?.earlyEntry.map { timeRange($0, park: park) } ?? (hours == nil ? "Updating" : "Not posted"),
                                 icon: "ticket", identifier: "park-early-entry")
                }.padding(.trailing, cover?.sourceURL == nil ? 0 : 34)
                if hours?.stale == true {
                    Label("Saved schedule · refresh pending", systemImage: "clock.arrow.circlepath")
                        .font(.caption).foregroundStyle(Color(red: 1, green: 0.78, blue: 0.52))
                }
            } else {
                Text("Wait times, shows, and a plan for your day.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.82))
            }
            if isLocating {
                Label("Finding nearby supported park…", systemImage: "location")
                    .font(.caption).foregroundStyle(.white)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let photo = Image(cover?.assetName ?? "Twilight")
            ZStack {
                Color(red: 0.06, green: 0.12, blue: 0.17)
                // Draw the crop inside a fixed-size surface. An oversize
                // SwiftUI image can extend the List row's accessibility frame
                // into the controls above it even when the pixels are clipped.
                Canvas { context, size in
                    let image = context.resolve(photo)
                    guard image.size.width > 0, image.size.height > 0 else { return }
                    let scale = max(size.width / image.size.width, size.height / image.size.height)
                    let width = image.size.width * scale
                    let height = image.size.height * scale
                    context.clip(to: Path(CGRect(origin: .zero, size: size)))
                    context.draw(image, in: CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2,
                                                  width: width, height: height))
                }
                LinearGradient(stops: [
                    .init(color: Color(red: 0.035, green: 0.08, blue: 0.12).opacity(0.94), location: 0),
                    .init(color: Color(red: 0.035, green: 0.08, blue: 0.12).opacity(typeSize.isAccessibilitySize ? 0.84 : 0.72), location: 0.52),
                    .init(color: .black.opacity(typeSize.isAccessibilitySize ? 0.68 : 0.37), location: 1)
                ], startPoint: .leading, endPoint: .trailing)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .overlay(alignment: .bottomTrailing) {
            if cover?.sourceURL != nil {
                Button { showPhotoCredit = true } label: {
                    ZStack {
                        Rectangle().fill(.clear)
                        Image(systemName: "info.circle")
                            .font(.system(size: 17)).foregroundStyle(.white.opacity(0.9))
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Photo credit")
                .accessibilityIdentifier("park-photo-credit-\(park?.id ?? -1)")
                .padding(8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: PivotLayout.cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: PivotLayout.cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.16), lineWidth: 1).allowsHitTesting(false)
        }
        .overlay {
#if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--apple-ui-fixtures") {
                // A contain group's AX frame can extend to its children's
                // enlarged frames. Measure the actual card rectangle separately.
                Rectangle().fill(Color.black.opacity(0.001))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Park banner layout bounds")
                    .accessibilityIdentifier("park-banner-layout-bounds-\(park?.id ?? -1)")
                    .allowsHitTesting(false)
            }
#endif
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("park-banner-\(park?.id ?? -1)")
        .sheet(isPresented: $showPhotoCredit) {
            if let park, let cover {
                ParkPhotoCreditView(park: park, cover: cover)
            }
        }
    }

    private func timeRange(_ period: ParkHoursPeriod, park: FloridaPark) -> String {
        ParkTimeFormatter.time(period.openingTime, timeZone: park.timeZone) + " – "
            + ParkTimeFormatter.time(period.closingTime, timeZone: park.timeZone)
    }

    private func scheduleLine(_ title: String, value: String, icon: String, identifier: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            // Decorative glyphs stay within their fixed columns as the adjacent
            // schedule text grows with Dynamic Type.
            Image(systemName: icon).font(.system(size: 16)).frame(width: 22).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.white.opacity(0.85))
                    .accessibilityIdentifier(identifier + "-title")
                Text(value).accessibilityIdentifier(identifier + "-value")
            }.font(.caption).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ParkPhotoCreditView: View {
    let park: FloridaPark
    let cover: ParkDestination
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Text(park.name).font(.headline)
                if let credit = cover.credit { Text("Photo: \(credit)") }
                if let source = cover.sourceURL { Link("Original photo", destination: source) }
                if let license = cover.license {
                    if let url = cover.licenseURL { Link(license, destination: url) }
                    else { Text(license) }
                }
                Text("Cropped and shaded for readability.").foregroundStyle(.secondary)
            }.navigationTitle("Photo credit").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .modifier(PivotUITestTypeSize(probeIdentifier: "park-photo-credit-type-probe"))
    }
}

struct RideThumbnailView: View {
    let ride: LiveRide
    let parkID: Int?
    @ObservedObject private var downloads = RideArtworkDownloads.shared
    private var illustration: RideIllustration? { RideIllustrationCatalog.ride(parkID: parkID, rideID: ride.id) }
    private var asset: RideArtworkAsset? { illustration?.downloadAsset(detail: false) }
    var body: some View {
        Group {
            if let illustration, let asset, downloads.localURL(for: asset) != nil {
                RideIllustrationImage(artwork: illustration)
            } else if let artwork = ParkArtworkCatalog.ride(parkID: parkID, rideID: ride.id) {
                Image(artwork.assetName).resizable().scaledToFill()
            } else if let photo = ride.details?.photo {
                AsyncImage(url: photo.url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else { placeholder }
                }
            } else { placeholder }
        }
        .frame(width: 46, height: 46)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .accessibilityHidden(true)
        .task(id: asset?.sha256) {
            if let asset { await downloads.request(asset) }
        }
    }
    private var placeholder: some View {
        ZStack {
            Color.pivotSurfaceRaised
            Image(systemName: "ticket.fill").font(.system(size: 18)).foregroundStyle(Color.pivotMuted)
        }
    }
}

#if DEBUG
/// Synthetic observations only. Real park/ride IDs exercise the shared layout
/// without depending on a park being open or the provider responding in CI.
enum ReferenceParkUITestFixture {
    // Pin the schedule (but not the live feed's freshness checks) to 1 PM
    // park time so separate simulator runs exercise the same performance slots.
    static let reviewTime: Date? = {
        guard ProcessInfo.processInfo.arguments.contains("--dashboard-review") else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = FloridaPark.epcot.timeZone
        return calendar.date(bySettingHour: 13, minute: 0, second: 0, of: Date())
    }()

    private static func reviewShows(at time: Date) -> [LiveShow] {
        func show(_ id: String, _ name: String, _ minutes: [Int]) -> LiveShow {
            let slots = minutes.map { offset -> LiveShowtime in
                let start = time.addingTimeInterval(Double(offset * 60))
                return LiveShowtime(type: "Performance", startTime: start, endTime: start.addingTimeInterval(900))
            }
            let next = slots.first { $0.startTime > time }
            return LiveShow(id: id, name: name, status: nil, showtimes: slots, nextShowAt: next?.startTime,
                            nextShowEndAt: next?.endTime, nextShowType: next?.type, sourceUpdatedAt: time)
        }
        return [
            show("drums", "Matsuriza", [-5, 85]),
            show("mariachi", "Mariachi Cobre", [-90, 12, 102, 192]),
            show("voices", "Voices of Liberty", [40, 120]),
            show("encanto", "¡Celebración Encanto!", [95, 155]),
            show("luminous", "Luminous The Symphony of Us", [480]),
            show("jammitors", "JAMMitors", [])
        ]
    }

    static func snapshot(for park: FloridaPark, at now: Date = Date()) -> LiveParkSnapshot {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
        var payload = try! JSONSerialization.jsonObject(with: encoder.encode(NativeParkMapUITestScreen.rootSnapshot(at: now))) as! [String: Any]
        payload["parkId"] = park.id
        if ProcessInfo.processInfo.arguments.contains("--inactive-park-review") { payload["parkActive"] = false }
        payload["park"] = ["name": park.name, "destination": park.destination, "operator": park.operatorName,
                           "country": park.country, "timezone": park.timeZoneIdentifier]
        var hours = payload["parkHours"] as! [String: Any]
        hours["parkId"] = park.id; hours["parkName"] = park.name; hours["timezone"] = park.timeZoneIdentifier
        hours["date"] = ParkHoursSnapshot.localDate(for: park, at: now)
        if let time = reviewTime {
            let anchor = time.timeIntervalSince1970
            hours["regular"] = ["openingTime": anchor - 14400, "closingTime": anchor + 28800,
                                "label": "Park open", "type": "OPERATING"] as [String: Any]
            hours["earlyEntry"] = ["openingTime": anchor - 16200, "closingTime": anchor - 14400,
                                   "label": "Early entry", "type": "EXTRA_HOURS"] as [String: Any]
        }
        payload["parkHours"] = hours
        if ProcessInfo.processInfo.arguments.contains("--ride-search-expired") {
            payload["fetchedAt"] = now.timeIntervalSince1970 - 300
        }
        if ProcessInfo.processInfo.arguments.contains("--ride-search-unavailable") {
            payload["feedHealthy"] = false
        }
        let points = try! ParkMapCatalog.load().parks[String(park.id)]!.points.filter { $0.rideId != nil }
        let requestedRideID = ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--reference-ui-ride=") }
            .flatMap { Int($0.replacingOccurrences(of: "--reference-ui-ride=", with: "")) }
        let epcotIDs = reviewTime == nil ? [10916, 10914, 159] : [10916, 10914, 159, 160, 155]
        let featuredIDs = requestedRideID.map { [$0] } ?? (park == .epcot ? epcotIDs : [])
        let selected = featuredIDs.isEmpty ? Array(points.prefix(3)) : featuredIDs.compactMap { id in points.first { $0.rideId == id } }
        let base = (payload["rides"] as! [[String: Any]])[0]
        let unchangedProviderWait = ProcessInfo.processInfo.arguments.contains("--ride-search-unchanged-provider")
        let radarScenario = ProcessInfo.processInfo.arguments.contains("--reopening-ui-test")
        if unchangedProviderWait || radarScenario {
            let expired = ProcessInfo.processInfo.arguments.contains("--ride-search-provider-fetch-expired")
            payload["themeParksWiki"] = [
                "available": true, "cacheStale": false,
                "fetchedAt": now.timeIntervalSince1970 - (expired ? 901 : 0),
                "sourceUpdatedAt": now.timeIntervalSince1970 - (radarScenario ? 0 : 901),
                "cacheAgeSeconds": expired ? 901 : 0, "cacheHit": true,
                "matchedRideCount": radarScenario ? selected.count : 1, "unmatchedRides": [], "role": "PRIMARY",
                "statusSemantics": "Current provider status", "usedForWaitTimes": true,
                "usedForOperationalEligibility": true, "usedForOperationalTraining": false,
                "source": ["name": "UI test fixture", "label": "UI test fixture",
                           "url": "https://example.invalid", "termsUrl": "https://example.invalid",
                           "updateCadenceMinutes": 5]
            ]
        }
        payload["rides"] = selected.enumerated().map { index, point -> [String: Any] in
            var ride = base
            ride["id"] = point.rideId!; ride["name"] = point.name
            ride["land"] = park == .epcot ? (index == 1 ? "World Showcase" : "World Discovery") : "Test observations"
            ride["status"] = index == 2 ? "DOWN" : "OPEN"; ride["isOpen"] = index != 2
            if index == 0 && unchangedProviderWait {
                // lastUpdated is a value-change timestamp; vary the provider
                // fetch independently to exercise fresh versus expired data.
                ride["lastUpdated"] = now.timeIntervalSince1970 - 901
                ride["themeParksWikiStatus"] = ["entityId": point.id, "entityName": point.name,
                    "status": "OPERATING", "sourceUpdatedAt": now.timeIntervalSince1970 - 901,
                    "matchedBy": "ID", "sourceAgeSeconds": 901]
            }
            if index == 2 { ride["waitTime"] = NSNull() }
            else { ride["waitTime"] = index == 0 ? 45 : 30 }
            ride["location"] = ["latitude": point.latitude, "longitude": point.longitude]
            if radarScenario {
                ride["providerEntityId"] = point.id
                ride["lastUpdated"] = now.timeIntervalSince1970
                ride["statusObservedAt"] = payload["fetchedAt"]
                ride["waitTimeSource"] = "THEMEPARKS_WIKI"
                ride["themeParksWikiStatus"] = ["entityId": point.id, "entityName": point.name,
                    "status": index == 2 ? "DOWN" : "OPERATING", "sourceUpdatedAt": payload["fetchedAt"]!,
                    "matchedBy": "ENTITY_ID", "sourceAgeSeconds": 0, "waitTime": ride["waitTime"]!] as [String: Any]
            }
            ride["waitHistory"] = [["observedAt": now.timeIntervalSince1970, "waitTime": index == 0 ? 45 : 30]]
            if reviewTime != nil {
                let waits = [45, 15, 0, 105, 0]
                ride["land"] = ["World Discovery", "World Showcase", "World Celebration",
                                "World Discovery", "World Celebration"][index]
                if index == 4 { ride["status"] = "STALE"; ride["isOpen"] = false }
                if index == 2 || index == 4 { ride["waitTime"] = NSNull() }
                else { ride["waitTime"] = waits[index] }
                ride["waitHistory"] = [["observedAt": now.timeIntervalSince1970 - 300, "waitTime": waits[index] + 5]]
            }
            if ProcessInfo.processInfo.arguments.contains("--ride-history-ui-test") {
                ride["waitHistory"] = historySamples(at: now)
            }
            if ProcessInfo.processInfo.arguments.contains("--shared-wait-history"), index == 0 {
                let t = now.timeIntervalSince1970
                let forecastPoint: [String: Any] = ["start": t + 600, "end": t + 3600, "minutes": 10,
                    "lower": 5, "upper": 25, "days": 7, "sameWeekday": false, "crowdAdjusted": false,
                    "latestObservationAt": t - 86400, "correctionMinutes": 0, "scoredDays": 2]
                let model: [String: Any] = ["generatedAt": t - 7200, "observedDays": 10, "points": [forecastPoint]]
                ride["learning"] = ["parkId": park.id, "rideId": point.rideId!, "waitForecast": model] as [String: Any]
            }
            if park == .magicKingdom && point.rideId == 138 &&
                ProcessInfo.processInfo.arguments.contains("--ride-detail-review") {
                ride["land"] = "Tomorrowland"
                ride["details"] = [
                    "reviewedAt": "2026-11-01",
                    "facts": [
                        ["id": "minimumHeight", "label": "Minimum rider height", "value": "44 in", "sourceId": "test"],
                        ["id": "type", "label": "Ride type", "value": "Indoor twin-track coaster", "sourceId": "test"],
                        ["id": "height", "label": "Ride height", "value": "90 ft", "sourceId": "test"],
                        ["id": "speed", "label": "Top speed", "value": "27 mph", "sourceId": "test"],
                        ["id": "length", "label": "Track length", "value": "Alpha 3,196 ft · Omega 3,186 ft", "sourceId": "test"],
                        ["id": "inversions", "label": "Inversions", "value": "0", "sourceId": "test"],
                        ["id": "duration", "label": "Reported duration", "value": "2 min 35 sec", "sourceId": "test"]
                    ],
                    "riderNote": "Check posted restrictions and follow the ride attendant’s instructions. Height alone does not determine eligibility.",
                    "unverified": [String](),
                    "sources": [["id": "test", "label": "Fixture source", "url": "https://example.invalid"]]
                ] as [String: Any]
            }
            if index == 2 && radarScenario {
                ride["downSince"] = now.timeIntervalSince1970 - 2580
                if ProcessInfo.processInfo.arguments.contains("--reopening-long-test"), let id = point.rideId {
                    let earlier = now.timeIntervalSince1970 - 86_400
                    let entry: [String: Any] = ["reopenedAt": earlier, "confirmedAt": earlier + 300, "kind": "OPERATIONAL"]
                    ride["learning"] = ["parkId": park.id, "rideId": id, "reopeningCount": 1,
                                        "latestReopenings": [entry]] as [String: Any]
                    ride["waitHistory"] = [Any]()
                }
                if !ProcessInfo.processInfo.arguments.contains("--reopening-missing") {
                    var forecast = reopeningEstimate(at: now)
                    if ProcessInfo.processInfo.arguments.contains("--reopening-pooled"), let id = point.rideId {
                        ride["statusEpisodeAnchorAt"] = forecast["episodeAnchorAt"]
                        forecast["modelVersion"] = RideRecoveryProfile.model
                        forecast["closureSignal"] = "first-seen"
                        forecast["sameRideSampleSize"] = 0
                        forecast["windowEnd"] = now.timeIntervalSince1970 + 5400
                        forecast["recoveryProfile"] = [
                            "parkId": park.id, "rideId": id, "group": "Dark ride", "source": "PEERS",
                            "elapsedMinutes": 43, "lowerMinutes": 5, "estimateMinutes": 15, "upperMinutes": 90,
                            "completed": 0, "comparable": 0, "peerCount": 12, "peerRides": 4,
                            "distinctDays": 0, "trainedThrough": now.timeIntervalSince1970 - 20000
                        ] as [String: Any]
                        forecast["reliability"] = ["status": "PROFILE", "showRange": true, "showBestGuess": true,
                                                   "reason": "Based on Florida rides"] as [String: Any]
                    }
                    ride["estimate"] = forecast
                }
            }
            if park == .islandsOfAdventure, point.rideId == 5994,
               ProcessInfo.processInfo.arguments.contains("--scheduled-reopening-day") {
                ride["status"] = "SCHEDULED"
                ride["isOpen"] = false
                ride["waitTime"] = NSNull()
                ride["estimate"] = NSNull()
                ride["scheduledReason"] = "REFURBISHMENT"
                ride["scheduledClosure"] = [
                    "parkId": park.id, "rideId": 5994, "rideName": point.name,
                    "startsAt": 1_767_589_200, "expectedReopenAt": NSNull(),
                    "expectedReopenLocalDate": "2027-01-27", "reason": "REFURBISHMENT",
                    "source": ["name": "Universal Orlando", "url": "https://www.universalorlando.com"]
                ] as [String: Any]
            }
            return ride
        }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        var snapshot = try! decoder.decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: payload))
        if let time = reviewTime {
            snapshot.shows = reviewShows(at: time)
            snapshot.showsSourceUpdatedAt = time
            snapshot.showsSource = ShowScheduleSource(name: "Fixture", label: "Entertainment schedule",
                url: "https://example.invalid", fetchedAt: time, sourceUpdatedAt: time,
                scheduleDate: ParkHoursSnapshot.localDate(for: park, at: time),
                stale: ProcessInfo.processInfo.arguments.contains("--review-shows-stale"),
                warning: nil, updateCadenceMinutes: 5)
        }
        return snapshot
    }

    private static func historySamples(at now: Date) -> [[String: Any]] {
        func sample(_ age: TimeInterval, _ wait: Double) -> [String: Any] {
            ["observedAt": now.addingTimeInterval(-age).timeIntervalSince1970, "waitTime": wait]
        }
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ride-history-case=empty") { return [] }
        if arguments.contains("--ride-history-case=single") { return [sample(10, 12.5)] }
        if arguments.contains("--ride-history-case=sparse") {
            return [sample(5 * 3600, 0), sample(3 * 3600, 12.5), sample(10, 1440)]
        }
        if arguments.contains("--ride-history-case=invalid") {
            return [sample(10, -1), sample(20, 1441), sample(-3600, 15),
                    sample(6 * 3600 + 60, 20), sample(30, 10), sample(30, 20)]
        }
        let equalWaits = arguments.contains("--ride-history-case=equal")
        let waits: [Double] = [20, 20, 15, 15, 0, 15, 25, 20, 15, 10, 15, 15]
        return (0..<12).map { sample(Double(11 - $0) * 30 + 1, equalWaits ? 15 : waits[$0]) }
    }

    static func learningHistory(park: FloridaPark, openingTime: Date, at now: Date = Date()) -> WaitLearningHistory {
        var history = WaitLearningHistory()
        let calendar = WaitLearningHistory.calendar(for: park)
        let bestHour = (calendar.component(.hour, from: now) + 1) % 24
        for offset in 1...3 {
            // An overnight session still belongs to its opening day. Seed
            // three completed sessions, excluding the current operating day.
            let day = calendar.date(byAdding: .day, value: -offset, to: openingTime)!
            let key = WaitLearningHistory.dayKey(day, park: park)
            for hour in 0..<24 {
                let bin = WaitLearningBin(parkID: park.id, rideID: 10916, day: key,
                    weekday: calendar.component(.weekday, from: day), hour: hour,
                    quarters: [0: hour == bestHour ? 10 : 30], lastSeen: day)
                history.bins["\(key)-\(hour)"] = bin
            }
        }
        return history
    }

    private static func reopeningEstimate(at date: Date) -> [String: Any] {
        let now = date.timeIntervalSince1970
        let trained = ISO8601DateFormatter().string(from: date.addingTimeInterval(-86400))
        var result: [String: Any] = ["modelVersion": "UI fixture", "estimateKind": "OPERATIONAL",
            "windowStart": now + 300, "historicalMedianAt": now + 900, "windowEnd": now + 2100,
            "evidenceStrength": "Moderate", "sampleSize": 12, "effectiveSampleSize": 12,
            "distinctDayCount": 4, "recentSampleSize": 12, "distinctRideCount": 1, "distinctParkCount": 1,
            "censoredSampleSize": 0, "sameRideSampleSize": 12, "sameRideCensoredSampleSize": 0,
            "basis": "same-ride", "intervalCoverage": "historical", "method": "UI fixture", "priorVersion": "fixture",
            "startQuality": "observed", "closureSignal": "confirmed", "issuedAt": now,
            "anchorAt": now - 2580, "episodeAnchorAt": now - 2580, "forecastPhase": "UPCOMING",
            "lateMinutes": 0, "revision": 0, "revisionReason": "INITIAL", "lockedForOutage": true,
            "historyProvenance": ["trainedThrough": trained, "confirmedTransitionCount": 12,
                "forecastLifecycleCount": 12, "activeCensoredCount": 0, "legacyCount": 0]]
        if ProcessInfo.processInfo.arguments.contains("--reopening-long-test") {
            result["sampleSize"] = 0
            result["sameRideSampleSize"] = 0
            result["sameRideHistory"] = ["completed": 1, "recent": 0, "distinctDays": 0, "effectiveSampleSize": 0]
            return result
        }
        if !ProcessInfo.processInfo.arguments.contains("--reopening-unsupported") {
            result["calibration"] = ["version": "PIVOT-ONLINE-CALIBRATION-v4", "basis": "same-ride residuals",
                "sampleSize": 25, "effectiveSampleSize": 20, "distinctRideCount": 1, "distinctParkCount": 1,
                "historicalCoverage": 0.8, "medianAdjustmentMinutes": 0, "intervalPaddingMinutes": 0, "trainedThrough": trained]
        }
        if ProcessInfo.processInfo.arguments.contains("--reopening-v3") {
            var calibration = result["calibration"] as! [String: Any]
            calibration["version"] = "PIVOT-ONLINE-CALIBRATION-v3"
            result["calibration"] = calibration
        }
        if ProcessInfo.processInfo.arguments.contains("--reopening-range-only") {
            result["reliability"] = ["status": "HISTORICAL_RANGE", "showRange": true,
                "showBestGuess": false, "reason": "Range only"]
        }
        if ProcessInfo.processInfo.arguments.contains("--reopening-window-ended") {
            result["windowStart"] = now - 2100
            result["historicalMedianAt"] = now - 1500
            result["windowEnd"] = now - 300
            result["issuedAt"] = now - 2400
        } else if ProcessInfo.processInfo.arguments.contains("--reopening-point-passed") {
            result["windowStart"] = now - 600
            result["historicalMedianAt"] = now - 300
            result["issuedAt"] = now - 900
        }
        return result
    }
}
#endif
