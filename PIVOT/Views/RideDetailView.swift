import SwiftUI

/// The same published facts can describe the ride or set limits for its riders.
/// Never treat a minimum rider height as the height of the attraction.
struct RideFactGroups {
    static let symbols = ["speed": "speedometer", "height": "arrow.up.to.line",
                          "drop": "arrow.down.to.line", "length": "point.topleft.down.to.point.bottomright.curvepath",
                          "inversions": "arrow.counterclockwise", "duration": "clock"]
    private static let rules: Set<String> = ["minimumHeight", "maximumHeight", "companionHeight",
                                             "companion", "weightLimit", "ages", "driveAlone", "singleSwing", "infants"]
    private(set) var metrics: [RideDetailFact] = []
    private(set) var specifications: [RideDetailFact] = []
    private(set) var requirements: [RideDetailFact] = []

    init(_ facts: [RideDetailFact]) {
        for fact in facts {
            if Self.rules.contains(fact.id) {
                requirements.append(fact)
            } else if Self.symbols[fact.id] != nil && fact.value.count <= 18 {
                metrics.append(fact)
            } else {
                specifications.append(fact)
            }
        }
    }
}

private struct RideFavoriteAction: View {
    @Environment(\.pivotAccent) private var accent
    @EnvironmentObject private var day: NativeDayExperienceStore
    let ride: LiveRide
    let park: FloridaPark

    var body: some View {
        let favorite = day.favorites(for: park).contains(ride.id)
        let title = favorite ? "Remove from favorites" : "Add to favorites"
        Button { day.setFavorite(!favorite, rideID: ride.id, park: park) } label: {
            Label(title, systemImage: favorite ? "star.fill" : "star")
                .foregroundStyle(favorite ? accent : Color.primary)
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier("ride-favorite")
    }
}

private struct RideShareAction: View {
    let ride: LiveRide
    let park: FloridaPark

    var body: some View {
        if let link = URL(string: "https://pivot-reopen-radar.akpotato.chatgpt.site/ride/\(park.id)/\(ride.id)") {
            ShareLink(item: link, subject: Text(ride.name)) {
                Label("Share ride", systemImage: "square.and.arrow.up")
            }.accessibilityLabel("Share ride")
        }
    }
}

struct RideActionMenu: View {
    let ride: LiveRide
    let park: FloridaPark

    var body: some View {
        Menu {
            RideFavoriteAction(ride: ride, park: park)
            RideShareAction(ride: ride, park: park)
        } label: {
            Label("Ride actions", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .semibold)).pivotTouchTarget()
        }
        .accessibilityLabel("Ride actions")
    }
}

struct RideDetailScreenView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pivotAccent) private var accent
    @Environment(\.dynamicTypeSize) private var type
    @EnvironmentObject private var store: DashboardStore
    let initialRide: LiveRide
    let timeZone: TimeZone

    var body: some View {
        NavigationStack {
            RideDetailContent(initialRide: initialRide, timeZone: timeZone)
                .navigationTitle("Ride information")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        if let park = store.selectedPark {
                            if type.isAccessibilitySize {
                                RideActionMenu(ride: initialRide, park: park)
                            } else {
                                RideFavoriteAction(ride: initialRide, park: park).labelStyle(.iconOnly)
                                RideShareAction(ride: initialRide, park: park).labelStyle(.iconOnly)
                            }
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
        .tint(accent)
    }
}

private struct RideFactRows: View {
    @Environment(\.dynamicTypeSize) private var type
    let facts: [RideDetailFact]

    var body: some View {
        ForEach(facts) { fact in
            ViewThatFits(in: .horizontal) {
                if !type.isAccessibilitySize {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(fact.label).foregroundStyle(Color.pivotMuted).fixedSize()
                        Spacer(minLength: 16)
                        Text(fact.value).fontWeight(.semibold).fixedSize()
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(fact.label).foregroundStyle(Color.pivotMuted)
                    Text(fact.value).fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ride-spec-\(fact.id)")
        }
    }
}

private struct RideInformationView: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.pivotAccent) private var accent
    let details: RideDetails

    var body: some View {
        let groups = RideFactGroups(details.facts)
        if !groups.metrics.isEmpty || !groups.specifications.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                PivotSectionTitle("About this ride")
                if !groups.metrics.isEmpty {
                    let columns = type >= .xxLarge || groups.metrics.count == 1 ? 1 : 2
                    Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 16) {
                        ForEach(Array(stride(from: 0, to: groups.metrics.count, by: columns)), id: \.self) { first in
                            GridRow {
                                ForEach(0..<columns, id: \.self) { offset in
                                    if first + offset < groups.metrics.count {
                                        metric(groups.metrics[first + offset])
                                    } else {
                                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                                    }
                                }
                            }
                        }
                    }
                }
                if !groups.specifications.isEmpty && !groups.metrics.isEmpty { Divider() }
                RideFactRows(facts: groups.specifications)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pivotCard()
        }
        if !groups.requirements.isEmpty || !details.riderNote.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if type.isAccessibilitySize {
                    PivotSectionTitle("Who can ride")
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "ruler").foregroundStyle(accent).accessibilityHidden(true)
                        PivotSectionTitle("Rider requirements")
                    }
                }
                RideFactRows(facts: groups.requirements)
                if !details.riderNote.isEmpty {
                    Text(details.riderNote).font(.footnote).foregroundStyle(Color.pivotMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pivotCard()
        }
    }

    private func metric(_ fact: RideDetailFact) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: RideFactGroups.symbols[fact.id] ?? "info.circle")
                    .foregroundStyle(accent).accessibilityHidden(true)
                Text(fact.label).foregroundStyle(Color.pivotMuted)
            }.font(.footnote)
            Text(fact.value).font(.title3.bold()).monospacedDigit()
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ride-metric-\(fact.id)")
    }
}

private struct RideArtworkView: View {
    let illustration: RideIllustration?
    let artwork: ParkArtwork?
    let photo: RidePhoto?
    let fit: Bool

    var body: some View {
        let mode: ContentMode = fit ? .fit : .fill
        if let illustration {
            RideIllustrationImage(artwork: illustration, detail: true, contentMode: mode)
                .accessibilityIdentifier("ride-illustration-\(illustration.id)")
        } else if let artwork {
            Image(artwork.assetName).resizable().aspectRatio(contentMode: mode).accessibilityLabel(artwork.alt)
        } else if let photo {
            AsyncImage(url: photo.url) { phase in
                if let image = phase.image {
                    image.resizable().aspectRatio(contentMode: mode).accessibilityLabel(photo.alt)
                } else if phase.error != nil {
                    Label("Photo unavailable", systemImage: "photo").font(.subheadline)
                } else {
                    ProgressView("Loading photo")
                }
            }
        }
    }
}

private struct RideArtworkViewer: View {
    @Environment(\.dismiss) private var dismiss
    @State private var zoomed = false
    let title: String
    let image: RideArtworkView

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    image.frame(width: geometry.size.width * (zoomed ? 2 : 1),
                                height: geometry.size.height * (zoomed ? 2 : 1))
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { zoomed.toggle() }
                }
                .defaultScrollAnchor(.center)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { zoomed.toggle() } label: {
                        Image(systemName: zoomed ? "minus.magnifyingglass" : "plus.magnifyingglass")
                    }.accessibilityLabel(zoomed ? "Zoom out" : "Zoom in")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityLabel("Close artwork")
                }
            }
        }
        .tint(.white).preferredColorScheme(.dark)
    }
}

/// Presented by Waits and inside Map. The shorter map sheet puts the status first.
struct RideDetailContent: View {
    @EnvironmentObject private var store: DashboardStore
    @Environment(\.dynamicTypeSize) private var type
    @ObservedObject private var downloads = RideArtworkDownloads.shared
    @State private var fullImage = false
    let initialRide: LiveRide
    let timeZone: TimeZone
    var mapPoint: ParkMapPoint? = nil
    private var ride: LiveRide { store.snapshot?.rides.first(where: { $0.id == initialRide.id }) ?? initialRide }
    private var artwork: ParkArtwork? { ParkArtworkCatalog.ride(parkID: store.selectedPark?.id, rideID: ride.id) }
    private var acceptedIllustration: RideIllustration? { RideIllustrationCatalog.ride(parkID: store.selectedPark?.id, rideID: ride.id) }
    private var downloadAsset: RideArtworkAsset? { acceptedIllustration?.downloadAsset(detail: true) }
    private var illustration: RideIllustration? {
        guard let acceptedIllustration, let downloadAsset,
              downloads.localURL(for: downloadAsset) != nil else { return nil }
        return acceptedIllustration
    }
    private var photo: RidePhoto? { artwork?.photo ?? ride.details?.photo }
    private var hasImage: Bool { illustration != nil || photo != nil }
    private var location: String {
        [store.selectedPark?.name, ride.land].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        GeometryReader { geometry in
            let width = min(680, max(0, geometry.size.width - 2 * PivotLayout.gutter))
            ScrollView {
                VStack(alignment: .leading, spacing: PivotLayout.sectionSpacing) {
                    VStack(spacing: 0) {
                        RetainedSnapshotNotice()
                        header(width: width)
                    }
                    if let acceptedIllustration, illustration == nil {
                        RideArtworkDownloadStatus(artwork: acceptedIllustration)
                            .frame(maxWidth: .infinity, alignment: .leading).pivotCard()
                    } else if !hasImage {
                        Text("A verified ride photo isn’t available yet.").font(.footnote).foregroundStyle(Color.pivotMuted)
                    }
                    if ride.status == .down || ride.status == .stale || ride.status == .scheduled || ride.hasWeatherHold {
                        ActiveScreenTimeline { date in guidance(at: date) }
                    }
                    if let details = ride.details { RideInformationView(details: details) }
                    NativeWaitHistoryView(ride: ride, timeZone: timeZone, initiallyExpanded: true)
                        .pivotCard(padding: PivotLayout.gutter)
                    if let learning = ride.learning, let park = store.selectedPark,
                       learning.parkId == park.id, learning.rideId == ride.id {
                        RecordedRideHistory(learning: learning, park: park, ride: ride.id)
                    }
                    credits
                }
                .frame(width: width, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.vertical, PivotLayout.gutter)
            }
            .accessibilityIdentifier("ride-information-content")
        }
        .background(Color.pivotBackground)
        .task(id: downloadAsset?.sha256) {
            if let downloadAsset { await downloads.request(downloadAsset) }
        }
        .fullScreenCover(isPresented: $fullImage) {
            RideArtworkViewer(title: ride.name, image: image(fit: true))
        }
    }

    private func image(fit: Bool) -> RideArtworkView {
        RideArtworkView(illustration: illustration, artwork: artwork, photo: photo, fit: fit)
    }

    private func artworkBanner(width: CGFloat) -> some View {
        let height = min(width * 0.61, 310)
        return image(fit: false)
            .frame(width: width, height: height)
            .clipped()
            .overlay {
                LinearGradient(colors: [.clear, Color.pivotSurface],
                               startPoint: UnitPoint(x: 0.5, y: 0.66), endPoint: .bottom)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture { fullImage = true }
            .overlay(alignment: .topTrailing) {
                Button { fullImage = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36).background(.black.opacity(0.66), in: Circle())
                        .pivotTouchTarget()
                }
                .buttonStyle(.plain).padding(8)
                .accessibilityLabel("View full artwork")
            }
    }

    private func header(width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: PivotLayout.cornerRadius, style: .continuous)
        let imageFirst = mapPoint == nil && !type.isAccessibilitySize && hasImage
        return VStack(alignment: .leading, spacing: 0) {
            if imageFirst { artworkBanner(width: width) }
            VStack(alignment: .leading, spacing: 9) {
                if !type.isAccessibilitySize && !location.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "mappin").foregroundStyle(.tint).accessibilityHidden(true)
                        Text(location).foregroundStyle(Color.pivotMuted)
                    }.font(.footnote.weight(.medium))
                }
                Text(ride.name)
                    .font(mapPoint == nil ? .title.bold() : .title2.bold())
                    .accessibilityAddTraits(.isHeader)
                ActiveScreenTimeline(every: 15) { date in status(at: date) }
                if type.isAccessibilitySize && !location.isEmpty {
                    Text(location).font(.caption).foregroundStyle(Color.pivotMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, imageFirst ? 0 : 16)
            .padding(.bottom, 16)
            if !imageFirst && hasImage { artworkBanner(width: width) }
        }
        .background(Color.pivotSurface)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.pivotBorder, lineWidth: 0.5).allowsHitTesting(false) }
    }

    @ViewBuilder
    private func status(at date: Date) -> some View {
        if let mapPoint {
            let status = ParkMapRidePresentation.resolve(point: mapPoint, parkID: store.selectedPark?.id,
                snapshot: store.snapshot, refreshFailed: store.errorMessage != nil, at: date)
            VStack(alignment: .leading, spacing: 6) {
                let layout = type.isAccessibilitySize || status.waitMinutes == nil
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                layout {
                    Text(status.waitMinutes == nil ? "Ride status" : "Current wait")
                        .font(.subheadline).foregroundStyle(Color.pivotMuted)
                    Text(status.title).font(.title3.weight(.semibold)).monospacedDigit()
                        .accessibilityIdentifier("map-ride-detail-status")
                }
                Text(status.detail).font(.caption).foregroundStyle(Color.pivotMuted)
                    .accessibilityIdentifier("map-ride-detail-timestamp")
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let current = RideWaitPresentation.resolve(rideID: ride.id, parkID: store.selectedPark?.id,
                snapshot: store.snapshot, refreshFailed: store.errorMessage != nil, at: date)
            let layout = type.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                if current.isCurrent && current.waitMinutes != nil {
                    HStack(spacing: 6) {
                        Circle().frame(width: 7, height: 7).accessibilityHidden(true)
                        Text("Open")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pivotMint)
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .background(Color.pivotMint.opacity(0.1), in: Capsule())
                }
                Text(current.title).font(.title3.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(current.isCurrent ? Color.primary : Color.pivotMuted)
                    .accessibilityIdentifier("ride-live-status")
            }
        }
    }

    private func guidance(at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let snapshot = store.snapshot, snapshot.parkActive, store.feedHealth(at: date).isLive,
               let downtime = RadarObservation.currentRide(ride, in: snapshot)?.downTimePresentation(referenceDate: date) {
                Text(downtime.text).accessibilityLabel(downtime.accessibilityLabel)
            }
            if ride.hasWeatherHold, let clearance = ride.delayEvidence?.rideWeatherClearanceDescription {
                Label(clearance, systemImage: "bolt.shield.fill").foregroundStyle(Color.pivotWeather)
            }
            if ride.status == .down || ride.status == .stale {
                let guidance = ReopeningGuidance.presentation(ride: ride, snapshot: store.snapshot,
                    feedHealth: store.feedHealth(at: date), at: date, timeZone: timeZone)
                Text(guidance.headline).font(.headline)
                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reopening-headline-\(ride.id)")
                if let range = guidance.range {
                    Text(range).font(.headline)
                        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("reopening-window-\(ride.id)")
                }
                Text(guidance.bestPredictionLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reopening-best-prediction-\(ride.id)")
                if let history = guidance.recordedHistory {
                    Text(history).font(.subheadline).foregroundStyle(Color.pivotMuted)
                        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("reopening-history-\(ride.id)")
                }
                Text(guidance.detail).foregroundStyle(Color.pivotMuted)
                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reopening-detail-\(ride.id)")
            }
            if ride.status == .scheduled {
                if let closure = ride.scheduledClosure {
                    Text(ParkTimeFormatter.scheduledReopenLabel(closure, timeZone: timeZone))
                        .accessibilityIdentifier("scheduled-reopen-\(ride.id)")
                    Text("Reviewed operator schedule · \(closure.source.name)")
                }
                if let window = ride.operatingWindow { Text(window.label) }
            }
            if let advice = ClosedRideAdvice.presentation(ride: ride, parkID: store.selectedPark?.id,
                snapshot: store.snapshot, feedHealth: store.feedHealth(at: date),
                refreshFailed: store.errorMessage != nil, at: date, timeZone: timeZone) {
                if let verified = advice.lastVerified {
                    Text(verified).font(.subheadline).foregroundStyle(Color.pivotMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("reopening-status-\(ride.id)")
                }
                Text("Should I wait?").font(.headline)
                Text(advice.decision).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("closed-ride-decision-\(ride.id)")
                if let alternative = advice.alternative {
                    Text(alternative).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("closed-ride-alternative-\(ride.id)")
                }
            }
        }
        .font(.subheadline).foregroundStyle(.primary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading).pivotCard()
    }

    private var credits: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                Text("Waits & status from ThemeParks.wiki")
                if let details = ride.details {
                    if !details.unverified.isEmpty {
                        Text("Not yet verified: \(details.unverified.joined(separator: ", ").lowercased()).")
                    }
                    Text("Ride facts reviewed \(details.reviewedAt). Operating information updates separately.")
                    ForEach(details.sources) { source in
                        Link(destination: source.url) {
                            Label(source.label, systemImage: "arrow.up.right").pivotTouchTarget()
                        }
                    }
                }
                if let illustration {
                    Divider()
                    RideIllustrationCredit(artwork: illustration)
                } else if let photo {
                    Divider()
                    Link("Photo: \(photo.credit)", destination: photo.sourceURL).pivotTouchTarget()
                    Link(photo.license, destination: photo.licenseURL).pivotTouchTarget()
                }
            }
            .font(.footnote)
            .foregroundStyle(Color.pivotMuted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
        } label: {
            Label("Sources & credits", systemImage: "info.circle")
                .font(.subheadline.weight(.medium)).foregroundStyle(Color.pivotMuted)
        }
        .disclosureGroupStyle(PivotDisclosureStyle(identifier: "ride-credits-toggle"))
    }
}

private struct RecordedRideHistory: View {
    let learning: SharedRideLearning
    let park: FloridaPark
    let ride: Int

    var body: some View {
        let now = Date()
        let reopenings = learning.confirmed(park: park.id, ride: ride, at: now)
        let low = learning.lastLow.flatMap { value in
            value.at < now && value.samples > 0 && (0...1440).contains(value.minutes) ? value : nil
        }
        let profile = learning.recoveryProfile.flatMap {
            $0.elapsedMinutes == 0 && $0.valid(park: park.id, ride: ride, at: now) ? $0 : nil
        }
        if low != nil || !reopenings.isEmpty || profile != nil {
            VStack(alignment: .leading, spacing: 10) {
                PivotSectionTitle("Recorded by PIVOT")
                if let profile {
                    RideRecoverySummary(profile: profile)
                    if low != nil || !reopenings.isEmpty { Divider() }
                }
                if let low {
                    Text("Lowest posted wait on the last sampled day")
                        .font(.subheadline.weight(.semibold))
                    Text("\(low.minutes) min · \(ParkTimeFormatter.dateTime(low.at, timeZone: park.timeZone))")
                    Text("From \(low.samples) \(low.samples == 1 ? "reading" : "readings"). Waits between checks can differ.")
                        .font(.caption).foregroundStyle(Color.pivotMuted)
                }
                if let count = learning.reopeningCount, !reopenings.isEmpty {
                    if low != nil { Divider() }
                    Text("\(count) confirmed \(count == 1 ? "reopening" : "reopenings")")
                        .font(.subheadline.weight(.semibold))
                    ForEach(reopenings) { event in
                        Text(ParkTimeFormatter.dateTime(event.reopenedAt, timeZone: park.timeZone))
                            .monospacedDigit()
                    }
                    Text("Most recent returns to service in park time. A second open check confirms each recorded time.")
                        .font(.caption).foregroundStyle(Color.pivotMuted)
                }
            }
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("shared-ride-history-\(ride)")
            .pivotCard(padding: PivotLayout.gutter)
        }
    }
}
