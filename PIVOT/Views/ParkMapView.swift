import SwiftUI
import MapKit
import UIKit

// A bundled, source-attributed catalog keeps locations independent of live-feed failures.
struct ParkMapCatalog: Decodable {
    let generatedAt: String
    let parks: [String: ParkMapPark]

    static func load() throws -> ParkMapCatalog {
        guard let url = Bundle.main.url(forResource: "park-map-catalog", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}
struct ParkMapPark: Decodable {
    let name: String
    let points: [ParkMapPoint]
    let missing: [ParkMapMissingPoint]

    func activePoints(for park: FloridaPark) -> [ParkMapPoint] {
        points.filter {
            !NativeRetiredAttractions.excludes(parkID: park.id, rideID: $0.rideId ?? -1, name: $0.name, entityID: $0.id)
        }
    }
}
struct ParkMapMissingPoint: Decodable {
    let name: String
}
enum ParkMapCategory: String, Decodable, CaseIterable, Identifiable {
    case ride = "RIDE", restaurant = "RESTAURANT", show = "SHOW"
    var id: String { rawValue }
    var title: String {
        switch self { case .ride: "Rides"; case .restaurant: "Food"; case .show: "Shows" }
    }
    var symbol: String {
        switch self { case .ride: "tram.fill"; case .restaurant: "fork.knife"; case .show: "sparkles" }
    }
    var color: Color {
        switch self { case .ride: .pivotMint; case .restaurant: .orange; case .show: .purple }
    }
}
struct ParkMapPoint: Decodable, Identifiable {
    let id: String
    let name: String
    let category: ParkMapCategory
    let latitude: Double
    let longitude: Double
    let rideId: Int?
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

/// Keep current waits separate from saved values and from operating status.
struct ParkMapRidePresentation: Equatable {
    let title: String
    let detail: String
    let waitMinutes: Int?

    static func resolve(point: ParkMapPoint, parkID: Int?, snapshot: LiveParkSnapshot?,
                        refreshFailed: Bool, at now: Date) -> Self {
        func unavailable(_ detail: String) -> Self {
            Self(title: "Wait unavailable", detail: detail, waitMinutes: nil)
        }
        guard point.category == .ride, let rideID = point.rideId,
              let snapshot, snapshot.parkId == parkID else {
            return unavailable("No current ride update")
        }
        guard !refreshFailed else { return unavailable("Refresh failed · waiting for a current update") }
        let health = DashboardFeedHealth.presentation(parkSelected: true, snapshot: snapshot,
            isLoading: false, refreshFailed: false, at: now)
        guard health.isLive else { return unavailable("Saved or unavailable feed · waiting for a current update") }
        guard let ride = snapshot.rides.first(where: { $0.id == rideID }) else {
            return unavailable("No current update for this ride")
        }
        guard snapshot.parkActive else {
            return Self(title: "Park inactive", detail: "No current wait available", waitMinutes: nil)
        }
        switch ride.status {
        case .open:
            guard let observed = ride.themeParksWikiStatus?.sourceUpdatedAt ?? ride.lastUpdated else {
                return Self(title: "Open · wait unavailable", detail: "Wait update time unavailable", waitMinutes: nil)
            }
            // Use the same confirmed-provider policy as Waits. A ride's
            // sourceUpdatedAt records its last value change, not the last fetch.
            let current = RideWaitPresentation.resolve(rideID: rideID, parkID: parkID,
                snapshot: snapshot, refreshFailed: refreshFailed, at: now)
            guard current.isCurrent else {
                return Self(title: "Open · wait unavailable", detail: "Wait update is unavailable or too old to call current", waitMinutes: nil)
            }
            guard let wait = ride.waitTime, wait >= 0 else {
                return Self(title: "Open · wait not posted", detail: "No current wait published for this ride", waitMinutes: nil)
            }
            let checked = min(snapshot.fetchedAt, snapshot.themeParksWiki?.fetchedAt ?? snapshot.fetchedAt)
            return Self(title: wait == 0 ? "0 min · walk-on" : "\(wait) min",
                detail: "Open · checked \(ParkTimeFormatter.age(checked, relativeTo: now)) · value changed \(ParkTimeFormatter.age(observed, relativeTo: now))", waitMinutes: wait)
        case .down: return Self(title: RideWaitPresentation.downTitle, detail: "No current wait while this ride is down", waitMinutes: nil)
        case .scheduled: return Self(title: "Not operating now", detail: "No current wait outside operation", waitMinutes: nil)
        case .parkInactive: return Self(title: "Park inactive", detail: "No current wait available", waitMinutes: nil)
        case .stale: return unavailable("Ride update is stale")
        case .unknown: return unavailable("Current ride status is unknown")
        }
    }
}

// MapKit owns user-driven camera changes. SwiftUI refreshes only issue a camera
// update when an explicit command ID changes; freshness ticks never reset zoom.
@MainActor
final class ParkMapSession: ObservableObject {
    var camera: MKMapCamera?
    // Preserve a camera the visitor deliberately changed across map presentations.
    // An automatic fit in the compact tab does not own the fullscreen viewport.
    var cameraWasUserAdjusted = false
#if DEBUG
    @Published var telemetry = ""
    @Published var gestureRect: CGRect?
    @Published var gestureDiagnostic = "Native gesture target has not been evaluated"
    @Published var eventTrace = ""
    private var events: [String] = []
    func record(_ event: String) {
        let line = String(format: "%.2f", Date.timeIntervalSinceReferenceDate) + " " + event
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.events.append(line)
            self.events = Array(self.events.suffix(16))
            self.eventTrace = self.events.joined(separator: " | ")
        }
    }
#endif
}
struct ParkMapCameraCommand {
    enum Action { case fit, zoom, focus(CLLocationCoordinate2D) }
    let id = UUID()
    let action: Action
    private let zoomEpoch: UUID
    private let zoomSteps: Int
    init(action: Action) {
        self.action = action
        zoomEpoch = UUID()
        zoomSteps = 0
    }
    private init(zoomEpoch: UUID, zoomSteps: Int) {
        action = .zoom
        self.zoomEpoch = zoomEpoch
        self.zoomSteps = zoomSteps
    }
    func zoomed(by steps: Int) -> Self {
        Self(zoomEpoch: zoomEpoch, zoomSteps: zoomSteps + steps)
    }
    func zoomFactor(since previous: Self?) -> Double {
        let consumed = previous?.zoomEpoch == zoomEpoch ? previous?.zoomSteps ?? 0 : 0
        return pow(2, Double(zoomSteps - consumed))
    }
}
private final class ParkPlaceAnnotation: NSObject, MKAnnotation {
    let point: ParkMapPoint
    var coordinate: CLLocationCoordinate2D { point.coordinate }
    var title: String? { point.name }
    init(_ point: ParkMapPoint) { self.point = point }
}
private final class ParkMarkerView: MKMarkerAnnotationView {
    private func minimumTarget(_ rect: CGRect) -> CGRect {
        rect.insetBy(dx: min(0, (rect.width - 44) / 2), dy: min(0, (rect.height - 44) / 2))
    }
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { minimumTarget(bounds).contains(point) }
    override var accessibilityFrame: CGRect {
        get { isHidden || alpha == 0 ? super.accessibilityFrame : minimumTarget(super.accessibilityFrame) }
        set { super.accessibilityFrame = newValue }
    }
}
/// Own the native map without subclassing MKMapView. Camera commands run after
/// the container and child have the final SwiftUI viewport, outside layout itself.
private final class ParkMapContainer: UIView {
    let map = MKMapView()
    var expectedSize = CGSize.zero
    var pendingCameraChange: (() -> Void)?
    private var cameraChangeScheduled = false
    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(map)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func enqueueCameraChange(_ operation: @escaping () -> Void) {
        pendingCameraChange = operation
        setNeedsLayout()
    }
    private var viewportIsReady: Bool {
        guard window != nil, expectedSize.width > 0, expectedSize.height > 0,
              abs(bounds.width - expectedSize.width) < 1,
              abs(bounds.height - expectedSize.height) < 1 else { return false }
        var ancestor: UIView? = self
        while let view = ancestor {
            if view.isHidden { return false }
            ancestor = view.superview
        }
        return true
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        map.frame = bounds
        guard !cameraChangeScheduled, pendingCameraChange != nil, viewportIsReady else { return }
        cameraChangeScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.cameraChangeScheduled = false
            guard self.viewportIsReady, self.map.bounds.size == self.bounds.size,
                  let operation = self.pendingCameraChange else { return }
            self.pendingCameraChange = nil
            operation()
        }
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { setNeedsLayout() }
    }
}

private struct NativeParkMapCanvas: UIViewRepresentable {
    let points: [ParkMapPoint]
    let allPoints: [ParkMapPoint]
    let park: FloridaPark
    @Binding var selectedID: String?
    let session: ParkMapSession
    let command: ParkMapCameraCommand
    let refitForFirstFullScreen: Bool
    let margins: UIEdgeInsets
    let viewportSize: CGSize
    let accent: Color
    let onCluster: ([ParkMapPoint]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> ParkMapContainer {
        let container = ParkMapContainer()
        container.expectedSize = viewportSize
        let map = container.map
        map.delegate = context.coordinator
        // The canvas already measures the entire distance from each screen
        // edge, including the safe area. Applying UIKit's automatic insets too
        // pushes selected markers under Search on short screens.
        map.insetsLayoutMarginsFromSafeArea = false
        map.accessibilityIdentifier = "Park map"
        map.isZoomEnabled = true
        map.isScrollEnabled = true
        map.isRotateEnabled = true
        map.isPitchEnabled = true
        map.showsCompass = true
        map.showsScale = true
        map.pointOfInterestFilter = .excludingAll
        map.register(ParkMarkerView.self, forAnnotationViewWithReuseIdentifier: "place")
        map.register(ParkMarkerView.self, forAnnotationViewWithReuseIdentifier: "cluster")
        // A compact tab may fit into only a narrow strip between its header and
        // bottom panel. Fit again for the first fullscreen viewport; otherwise
        // restore the camera so a visitor's pan or zoom survives presentation.
        if let camera = session.camera, !refitForFirstFullScreen {
            container.enqueueCameraChange { [weak map, weak coordinator = context.coordinator] in
                coordinator?.cameraInitialized = true
                map?.setCamera(camera, animated: false)
            }
            context.coordinator.lastCommand = command.id
            context.coordinator.lastZoomCommand = command
        }
        return container
    }
    func updateUIView(_ container: ParkMapContainer, context: Context) {
        let map = container.map
        container.expectedSize = viewportSize
        container.setNeedsLayout()
        let coordinator = context.coordinator
        coordinator.parent = self
        if coordinator.lastRequestedMargins != margins {
            coordinator.lastRequestedMargins = margins
#if DEBUG
            session.record("margins requested=\(margins) native=\(map.layoutMargins)")
#endif
            let retained = map.camera.copy() as! MKMapCamera
            let alreadyPending = container.pendingCameraChange
            map.layoutMargins = margins
            // An initial restore or explicit command has priority over inset preservation.
            container.enqueueCameraChange(alreadyPending ?? { [weak map] in map?.setCamera(retained, animated: false) })
        }
        coordinator.updatingSelection = true
        defer { coordinator.updatingSelection = false }
        let desired = Set(points.map(\.id))
        let existing = map.annotations.compactMap { $0 as? ParkPlaceAnnotation }
        map.removeAnnotations(existing.filter { !desired.contains($0.point.id) })
        let present = Set(existing.map { $0.point.id })
        map.addAnnotations(points.filter { !present.contains($0.id) }.map(ParkPlaceAnnotation.init))
        if coordinator.lastCommand != command.id {
            coordinator.lastCommand = command.id
            let action = command.action
            // Accumulate rapid presses against the requested destination, not an
            // intermediate animation frame. Coalescing layout work must not drop zoom.
            let zoomAltitude: Double?
            if case .zoom = action {
                let factor = command.zoomFactor(since: coordinator.lastZoomCommand)
                let base = coordinator.zoomTargetAltitude ?? map.camera.altitude
                zoomAltitude = min(100_000, max(35, base * factor))
                coordinator.zoomTargetAltitude = zoomAltitude
#if DEBUG
                session.record("zoom id=\(command.id) current=\(map.camera.altitude) base=\(base) factor=\(factor) target=\(zoomAltitude!)")
#endif
            } else {
                zoomAltitude = nil
                coordinator.zoomTargetAltitude = nil
            }
            coordinator.lastZoomCommand = command
            container.enqueueCameraChange { [weak map, weak coordinator] in
                guard let map, let coordinator else { return }
                coordinator.cameraInitialized = true
                coordinator.applyingCameraCommand = true
                defer { coordinator.applyingCameraCommand = false }
                switch action {
                case .fit:
                    coordinator.fit(coordinator.parent.allPoints.map(\.coordinate), on: map, animated: false)
                case .focus(let coordinate):
                    map.setRegion(MKCoordinateRegion(center: coordinate, latitudinalMeters: 500, longitudinalMeters: 500), animated: true)
                case .zoom:
                    guard let zoomAltitude else { return }
                    let camera = map.camera.copy() as! MKMapCamera
                    camera.altitude = zoomAltitude
                    map.setCamera(camera, animated: true)
                }
            }
        }
        if let selectedID,
           let annotation = map.annotations.compactMap({ $0 as? ParkPlaceAnnotation }).first(where: { $0.point.id == selectedID }),
           !map.selectedAnnotations.contains(where: { ($0 as? ParkPlaceAnnotation)?.point.id == selectedID }) {
            map.selectAnnotation(annotation, animated: false)
        } else if selectedID == nil {
            map.selectedAnnotations.forEach { map.deselectAnnotation($0, animated: false) }
        }
    }
    static func dismantleUIView(_ container: ParkMapContainer, coordinator: Coordinator) {
        container.map.delegate = nil
        container.pendingCameraChange = nil
    }
    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: NativeParkMapCanvas
        var lastCommand: UUID?
        var lastZoomCommand: ParkMapCameraCommand?
        var lastRequestedMargins: UIEdgeInsets?
        var updatingSelection = false
        var cameraInitialized = false
        var zoomTargetAltitude: Double?
        var applyingCameraCommand = false
#if DEBUG
        private var lastGestureGeometry = ""
#endif
        init(_ parent: NativeParkMapCanvas) { self.parent = parent }
        func fit(_ coordinates: [CLLocationCoordinate2D], on map: MKMapView, animated: Bool, paddingMeters: Double = 250) {
            zoomTargetAltitude = nil
            guard let first = coordinates.first ?? ParkLocationDetector.coordinates[parent.park] else { return }
            var rect = MKMapRect.null
            for coordinate in coordinates.isEmpty ? [first] : coordinates {
                let point = MKMapPoint(coordinate)
                rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
            }
            let minimum = MKMapPointsPerMeterAtLatitude(first.latitude) * paddingMeters
            rect = rect.insetBy(dx: -max(minimum, rect.width * 0.08), dy: -max(minimum, rect.height * 0.08))
#if DEBUG
            print("Map fit viewport=\(map.bounds.size) margins=\(map.layoutMargins) rect=\(rect)")
#endif
            // Overlay space is already represented by the map's layout margins.
            map.setVisibleMapRect(rect, animated: animated)
        }
        func mapView(_ mapView: MKMapView, didDeselect view: MKAnnotationView) {
#if DEBUG
            parent.session.record("deselect id=\((view.annotation as? ParkPlaceAnnotation)?.point.id ?? "cluster") updating=\(updatingSelection)")
#endif
            guard !updatingSelection, let annotation = view.annotation as? ParkPlaceAnnotation,
                  parent.selectedID == annotation.point.id else { return }
            parent.selectedID = nil
        }
        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            // An animated programmatic callback can arrive after setCamera returns.
            // Only a real active UIKit gesture takes ownership from its destination.
            let userGesture = hasActiveGesture(in: mapView)
            if !applyingCameraCommand && userGesture {
                zoomTargetAltitude = nil
                parent.session.cameraWasUserAdjusted = true
            }
#if DEBUG
            parent.session.record("regionWill animated=\(animated) gesture=\(userGesture) applying=\(applyingCameraCommand) current=\(mapView.camera.altitude)")
#endif
        }
        private func hasActiveGesture(in view: UIView) -> Bool {
            (view.gestureRecognizers ?? []).contains { $0.state == .began || $0.state == .changed }
                || view.subviews.contains { hasActiveGesture(in: $0) }
        }
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            guard cameraInitialized else { return }
            if let target = zoomTargetAltitude, abs(mapView.camera.altitude - target) < max(1, target * 0.01) {
                zoomTargetAltitude = nil
            }
            parent.session.camera = mapView.camera.copy() as? MKMapCamera
#if DEBUG
            parent.session.record("regionDid animated=\(animated) current=\(mapView.camera.altitude) target=\(zoomTargetAltitude.map { String($0) } ?? "nil")")
            updateGestureTarget(on: mapView)
            let c = mapView.centerCoordinate
            let value = "\(c.latitude),\(c.longitude),\(mapView.camera.altitude)"
            DispatchQueue.main.async { [weak self, weak mapView] in
                guard let self, let mapView, mapView.delegate === self,
                      self.parent.session.telemetry != value else { return }
                self.parent.session.telemetry = value
            }
#endif
        }
#if DEBUG
        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            updateGestureTarget(on: mapView)
        }
        private func updateGestureTarget(on map: MKMapView) {
            guard ProcessInfo.processInfo.arguments.contains("--map-gesture-test") else { return }
            // XCTest needs an element rectangle for a two-finger gesture. Choose
            // real empty map pixels, rather than centering touches among clusters.
            // No production gesture recognizer or annotation is altered.
            DispatchQueue.main.async { [weak self, weak map] in
                guard let self, let map, map.delegate === self else { return }
                let occupied = map.annotations.compactMap { map.view(for: $0) }.filter { !$0.isHidden && $0.alpha > 0 }
                    .map { $0.convert($0.bounds, to: map).insetBy(dx: -24, dy: -24) }
                let safe = map.bounds.inset(by: UIEdgeInsets(top: map.layoutMargins.top + 12, left: 20,
                    bottom: map.layoutMargins.bottom + 12, right: 84))
                var target: CGRect?
                var examined = 0
                var blocked: [String] = []
                var xs: [CGFloat] = []
                var ys: [CGFloat] = []
                if safe.width >= 140 && safe.height >= 140 {
                    // A fixed grid can miss a valid strip at the bottom/right edge.
                    // Test exact safe boundaries and annotation edges instead.
                    let maxX: CGFloat = safe.maxX - 140
                    let maxY: CGFloat = safe.maxY - 140
                    var xOrigins: Set<CGFloat> = [safe.minX, maxX]
                    var yOrigins: Set<CGFloat> = [safe.minY, maxY]
                    for obstacle in occupied {
                        xOrigins.insert(obstacle.minX - 141)
                        xOrigins.insert(obstacle.maxX + 1)
                        yOrigins.insert(obstacle.minY - 141)
                        yOrigins.insert(obstacle.maxY + 1)
                    }
                    for x in xOrigins where x.isFinite && x >= safe.minX && x <= maxX { xs.append(x) }
                    for y in yOrigins where y.isFinite && y >= safe.minY && y <= maxY { ys.append(y) }
                    xs.sort()
                    ys.sort()
                    search: for y in ys {
                        for x in xs {
                            let candidate = CGRect(x: x, y: y, width: 140, height: 140)
                            examined += 1
                            if let obstacle = occupied.first(where: { $0.intersects(candidate) }) {
                                if blocked.count < 6 { blocked.append("\(candidate) blockedBy=\(obstacle)") }
                            } else { target = candidate; break search }
                        }
                    }
                }
                let geometry = "bounds=\(map.bounds) margins=\(map.layoutMargins) safe=\(safe) occupied=\(occupied.count) axes=\(xs.count)x\(ys.count) examined=\(examined) blockers=\(blocked) selected=\(String(describing: target))"
                if self.lastGestureGeometry != geometry {
                    self.lastGestureGeometry = geometry
                    self.parent.session.gestureDiagnostic = geometry
                    self.parent.session.record(geometry)
                }
                if self.parent.session.gestureRect != target { self.parent.session.gestureRect = target }
            }
        }
#endif
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let cluster = annotation as? MKClusterAnnotation {
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: "cluster", for: cluster) as! MKMarkerAnnotationView
                view.markerTintColor = UIColor(parent.accent)
                view.glyphText = "\(cluster.memberAnnotations.count)"
                view.glyphTintColor = UIColor { $0.userInterfaceStyle == .dark ? .black : .white }
                view.titleVisibility = .hidden
                view.subtitleVisibility = .hidden
                view.isAccessibilityElement = true
                view.accessibilityTraits = .button
                view.accessibilityLabel = "\(cluster.memberAnnotations.count) places. Zoom in"
                view.accessibilityIdentifier = "Map place cluster"
                return view
            }
            guard let annotation = annotation as? ParkPlaceAnnotation else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: "place", for: annotation) as! MKMarkerAnnotationView
            view.markerTintColor = UIColor(annotation.point.category.color)
            view.glyphImage = UIImage(systemName: annotation.point.category.symbol)
            view.glyphTintColor = annotation.point.category == .ride
                ? UIColor { $0.userInterfaceStyle == .dark ? .black : .white } : .black
            view.clusteringIdentifier = "park-places"
            view.canShowCallout = false
            view.titleVisibility = .adaptive
            view.isAccessibilityElement = true
            view.accessibilityTraits = .button
            view.accessibilityLabel = annotation.point.name
            view.accessibilityIdentifier = "map-pin-\(annotation.point.id)"
            return view
        }
        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
#if DEBUG
            parent.session.record("select id=\((view.annotation as? ParkPlaceAnnotation)?.point.id ?? "cluster") updating=\(updatingSelection)")
#endif
            if let cluster = view.annotation as? MKClusterAnnotation {
                mapView.deselectAnnotation(cluster, animated: false)
                let members = cluster.memberAnnotations.compactMap { ($0 as? ParkPlaceAnnotation)?.point }
                let coordinates = members.map(\.coordinate)
                if let first = coordinates.first,
                   coordinates.allSatisfy({ MKMapPoint(first).distance(to: MKMapPoint($0)) < 20 }) {
                    parent.onCluster(members)
                } else {
                    parent.session.cameraWasUserAdjusted = true
                    fit(coordinates, on: mapView, animated: true, paddingMeters: 20)
                }
                return
            }
            guard let annotation = view.annotation as? ParkPlaceAnnotation else { return }
            parent.selectedID = annotation.point.id
        }
    }
}
private struct MapBottomHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct MapTopHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct MapSheetHeaderHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct ParkMapView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AccessibilityFocusState(for: .voiceOver) private var sheetFocus: SheetPage?
    @Environment(\.pivotAccent) private var accent
    let park: FloridaPark?
    let snapshot: LiveParkSnapshot?
    let onChoosePark: () -> Void
    var refreshFailed = false
    var isRefreshing = false
    var onRefresh: (() async -> Void)? = nil
    var parkControls: AnyView? = nil
    var catalogOverride: ParkMapCatalog? = nil
    @State private var catalog: ParkMapCatalog?
    @State private var loadFailed = false
    @State private var category: ParkMapCategory?
    @State private var query = ""
    @State private var openOnly = false
    @State private var selectedID: String?
    @StateObject private var session = ParkMapSession()
    @State private var command = ParkMapCameraCommand(action: .fit)
    @State private var clusterPoints: [ParkMapPoint]?
    @State private var page: SheetPage = .peek
    @State private var isFullScreen = false
    @State private var now = Date()
    @State private var bottomHeight: CGFloat = 60
    @State private var topHeight: CGFloat = 0
    @State private var sheetHeaderHeight: CGFloat = 62
    @FocusState private var searchFocused: Bool

    private var parkData: ParkMapPark? { park.flatMap { catalog?.parks[String($0.id)] } }
    private var freshSnapshot: LiveParkSnapshot? {
        guard let snapshot, snapshot.parkId == park?.id,
              DashboardFeedHealth.presentation(parkSelected: park != nil, snapshot: snapshot,
                isLoading: false, refreshFailed: refreshFailed, at: now).isLive else { return nil }
        return snapshot
    }
    private var rides: [LiveRide] { freshSnapshot?.rides ?? [] }
    private var allPoints: [ParkMapPoint] {
        guard let park else { return [] }
        return parkData?.activePoints(for: park) ?? []
    }
    private var points: [ParkMapPoint] {
        allPoints.filter { point in
            (category == nil || point.category == category)
                && (query.isEmpty || point.name.localizedCaseInsensitiveContains(query.trimmingCharacters(in: .whitespaces)))
                && (!openOnly || rides.contains { $0.id == point.rideId && $0.status == .open })
        }
    }
    private var selected: ParkMapPoint? { allPoints.first { $0.id == selectedID } }

    var body: some View {
        ZStack {
            if isFullScreen { Color.clear } else { mapScreen }
        }
        .task(id: park?.id) { loadCatalog() }
        .fullScreenCover(isPresented: $isFullScreen) {
#if DEBUG
            mapScreen.modifier(PivotUITestTypeSize(probeIdentifier: "Map body size"))
#else
            mapScreen
#endif
        }
    }
    private var mapScreen: some View {
        GeometryReader { geometry in
            ZStack {
                if let park, parkData != nil {
                    GeometryReader { canvas in
                        // The native canvas extends under the tab bar but stops at
                        // the keyboard. Reserve only the space it actually covers.
                        let coveredBottom = max(0, canvas.size.height - geometry.size.height - geometry.safeAreaInsets.top)
                        NativeParkMapCanvas(points: points, allPoints: allPoints, park: park, selectedID: $selectedID,
                            session: session, command: command,
                            refitForFirstFullScreen: isFullScreen && !session.cameraWasUserAdjusted,
                            margins: UIEdgeInsets(top: geometry.safeAreaInsets.top + max(topHeight, 64), left: 12,
                                                  bottom: coveredBottom + bottomHeight + 32, right: 12),
                            viewportSize: canvas.size,
                            accent: accent,
                            onCluster: { clusterPoints = $0; show(.places) })
                    }
                    .ignoresSafeArea(.container)
#if DEBUG
                    if !ProcessInfo.processInfo.arguments.contains("--dashboard-audit"),
                       ProcessInfo.processInfo.arguments.contains("--park-map-ui-test") || ProcessInfo.processInfo.arguments.contains("--apple-ui-test") {
                        if ProcessInfo.processInfo.arguments.contains("--map-gesture-test"), let rect = session.gestureRect {
                            // XCTest's whole-window pinch begins over the floating controls.
                            // This transparent, noninteractive target only supplies an empty
                            // rectangle; synthesized touches still reach the real MKMapView.
                            Rectangle().fill(Color.black.opacity(0.001))
                                .frame(width: rect.width, height: rect.height)
                                .position(x: rect.midX, y: rect.midY - geometry.safeAreaInsets.top)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Map gesture area")
                                .accessibilityIdentifier("Map gesture area")
                                .allowsHitTesting(false)
                        }
                        Text(session.telemetry).font(.system(size: 1)).opacity(0.02)
                            .accessibilityIdentifier("Map camera state")
                            .frame(width: 1, height: 1).allowsHitTesting(false)
                        Text(session.eventTrace).font(.system(size: 1)).opacity(0.02)
                            .accessibilityIdentifier("Map event trace")
                            .frame(width: 1, height: 1).allowsHitTesting(false)
                        if ProcessInfo.processInfo.arguments.contains("--map-gesture-test") {
                            Text(session.gestureDiagnostic).font(.system(size: 1)).opacity(0.02)
                                .accessibilityIdentifier("Map gesture geometry")
                                .frame(width: 1, height: 1).allowsHitTesting(false)
                        }
                    }
#endif
                } else if park == nil {
                    ContentUnavailableView {
                        Label("Explore the park", systemImage: "map")
                    } description: { Text("Choose a park to see rides, food, and shows.")
                    } actions: { Button("Choose park", action: onChoosePark).buttonStyle(.borderedProminent) }
                } else if loadFailed {
                    ContentUnavailableView {
                        Label("Locations unavailable", systemImage: "map")
                    } description: { Text("The park catalog could not load.")
                    } actions: { Button("Try again", action: loadCatalog) }
                } else { ProgressView("Loading park locations…") }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .overlay(alignment: .top) {
                VStack(spacing: 6) {
                    if !isFullScreen, let parkControls {
                        HStack(spacing: 8) {
                            parkControls
                            Spacer(minLength: 0)
                            if park != nil, parkData != nil { fullScreenControl }
                        }
                    }
                    if park != nil, parkData != nil { mapToolbar }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: MapTopHeightKey.self, value: proxy.size.height)
                })
            }
            .onPreferenceChange(MapTopHeightKey.self) { height in
                if height > 0 { topHeight = height }
            }
            .overlay(alignment: .topTrailing) {
                if park != nil, parkData != nil, !searchFocused {
                    let available = geometry.size.height - topHeight - bottomHeight - 32
                    let horizontal = available < 156
                    let height = horizontal ? Self.zoomTarget : 3 * Self.zoomTarget + 2
                    zoomControls(horizontal: horizontal)
                        .padding(.trailing, 10)
                        .padding(.top, topHeight + max(0, (available - height) / 2))
                }
            }
            .overlay(alignment: .bottom) {
                if park != nil, parkData != nil {
                    mapSheet(height: geometry.size.height)
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: MapBottomHeightKey.self, value: proxy.size.height)
                        })
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                }
            }
            .onPreferenceChange(MapBottomHeightKey.self) { height in
                // Only a settled surface reserves space. Never erase the last
                // inset while the same session switches to the full-screen cover.
                if height > 0 { bottomHeight = height }
            }
            .onPreferenceChange(MapSheetHeaderHeightKey.self) { height in
                if height > 0 { sheetHeaderHeight = height }
            }
        }
        .background(Color.pivotBackground)
        .task {
            while !Task.isCancelled {
                now = Date()
                do { try await Task.sleep(for: .seconds(15)) } catch { break }
            }
        }
        .onChange(of: searchFocused) { _, focused in
            if focused { show(.peek) }
        }
        .onChange(of: query) { _, _ in
            clusterPoints = nil
            clearExcludedSelection()
        }
        .onChange(of: selectedID) { _, id in
            if id != nil {
                show(.selection)
            } else if page == .selection || page == .details {
                show(.peek)
            }
        }
        .onChange(of: page) { _, next in
            sheetFocus = next
        }
    }

    private var mapToolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17)).foregroundStyle(Color.pivotMuted).accessibilityHidden(true)
                TextField("Search park places", text: $query, prompt: Text("Search").foregroundColor(.primary))
                    .font(.body)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($searchFocused).submitLabel(.search).onSubmit { searchFocused = false }
                    .frame(minHeight: 44)
                    .accessibilityLabel("Search park places")
                    .accessibilityIdentifier("Search park places")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 18))
                            .foregroundStyle(Color.pivotMuted)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Clear place search")
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, query.isEmpty ? 12 : 0)
            .background {
                Color.clear.contentShape(Rectangle()).onTapGesture { searchFocused = true }
                    .accessibilityHidden(true)
            }
            .pivotFloatingControl(in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("map-search-control")
            if isFullScreen || parkControls == nil {
                fullScreenControl
            }
        }
        .tint(accent)
    }

    private var fullScreenControl: some View {
        mapControl(isFullScreen ? "Close full screen map" : "Full screen map",
                   symbol: isFullScreen ? "xmark" : "arrow.up.left.and.arrow.down.right") {
            searchFocused = false
            isFullScreen.toggle()
        }
        .pivotFloatingControl(in: Circle())
    }

    // The floating stack can land on a subpixel after safe-area insets.
    // Keep every button above 44pt even after screen pixel rounding.
    private static let zoomTarget: CGFloat = 46

    private func zoomControls(horizontal: Bool) -> some View {
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return layout {
            mapControl("Zoom in", symbol: "plus", target: Self.zoomTarget) {
                session.cameraWasUserAdjusted = true
                command = command.zoomed(by: -1)
            }
            if horizontal { Divider().frame(height: 26) } else { Divider().frame(width: 26) }
            mapControl("Zoom out", symbol: "minus", target: Self.zoomTarget) {
                session.cameraWasUserAdjusted = true
                command = command.zoomed(by: 1)
            }
            if horizontal { Divider().frame(height: 26) } else { Divider().frame(width: 26) }
            mapControl("Show whole park", symbol: "location", target: Self.zoomTarget) {
                session.cameraWasUserAdjusted = true
                command = .init(action: .fit)
            }
            .accessibilityHint("Centers the map on the selected park")
        }
        .pivotFloatingControl(in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private func mapControl(_ title: String, symbol: String, id: String? = nil, target: CGFloat = 44, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                .frame(width: target, height: target).contentShape(Rectangle())
        }
        .accessibilityLabel(title).accessibilityIdentifier(id ?? title).tint(accent)
    }

    private var showListings: [ShowLineup.Listing] {
        guard let snapshot, let park else { return [] }
        return ShowLineup(snapshot: snapshot, park: park, refreshFailed: refreshFailed, at: now).listings
    }

    private func status(_ point: ParkMapPoint, shows: [ShowLineup.Listing]) -> String {
        if point.category == .restaurant { return "Dining location · hours unavailable" }
        if point.category == .show {
            if let listing = shows.first(where: { $0.id == point.id }), listing.verified {
                if let start = listing.listedStart, listing.countdownMinutes != nil {
                    return "Next at \(ParkTimeFormatter.time(start, timeZone: park?.timeZone))"
                }
                if let status = listing.status { return status }
            }
            return "Check Shows for today’s schedule"
        }
        let value = ridePresentation(point)
        return "\(value.title) · \(value.detail)"
    }

    private func ridePresentation(_ point: ParkMapPoint) -> ParkMapRidePresentation {
        ParkMapRidePresentation.resolve(point: point, parkID: park?.id, snapshot: snapshot,
                                        refreshFailed: refreshFailed, at: now)
    }

    private func loadCatalog() {
        do { catalog = try catalogOverride ?? ParkMapCatalog.load(); loadFailed = false }
        catch { loadFailed = true }
    }
}

// A single in-tab sheet keeps the tab bar, map gestures and MapKit Legal link
// reachable. The header owns the drag gesture, never the map or an inner scroll view.
private extension ParkMapView {
    enum SheetPage: Hashable { case peek, filters, places, selection, details }

    func show(_ destination: SheetPage) {
        if destination != .peek { searchFocused = false }
        if destination != .places { clusterPoints = nil }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            page = destination
        }
    }

    func clearExcludedSelection() {
        if let selectedID, !points.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
    }

    func mapSheet(height: CGFloat) -> some View {
        // Keep enough map above a selection for the marker, which extends
        // upward from its coordinate. On short screens the sheet body scrolls.
        let clearance: CGFloat = page == .selection || page == .details ? 198 : 120
        let available = max(60, height - topHeight - sheetHeaderHeight - clearance)
        let sheetShape = RoundedRectangle(cornerRadius: 21, style: .continuous)
        return VStack(spacing: 0) {
            sheetHeader.background(GeometryReader { proxy in
                Color.clear.preference(key: MapSheetHeaderHeightKey.self, value: proxy.size.height)
            })
            if page != .peek { Divider() }
            switch page {
            case .peek:
                if points.isEmpty {
                    Text(query.isEmpty ? "No locations match these filters." : "No matching places.")
                        .font(.callout).foregroundStyle(Color.pivotMuted)
                        .padding(.horizontal, 12).padding(.bottom, 12)
                }
            case .filters:
                ScrollView { filters }
                    .frame(maxHeight: available)
                    .fixedSize(horizontal: false, vertical: true)
            case .places:
                ScrollView { places }
                    .frame(height: min(available, height * 0.56))
            case .selection:
                if let selected {
                    ScrollView { selectedPlace(selected) }
                        .frame(maxHeight: min(available, typeSize.isAccessibilitySize ? 320 : 210))
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .details:
                if let point = selected, let ride = snapshot?.rides.first(where: { $0.id == point.rideId }) {
                    RideDetailContent(initialRide: ride, timeZone: park?.timeZone ?? .current, mapPoint: point)
                        .frame(height: available)
                } else {
                    Text("Ride information unavailable").padding()
                }
            }
        }
        .tint(accent)
        .frame(maxWidth: .infinity)
        .background(page == .peek ? Color.clear : Color.pivotSurface, in: sheetShape)
        .clipShape(sheetShape)
        .pivotFloatingControl(in: sheetShape)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Map bottom sheet")
        .accessibilityAction(.escape) { show(.peek) }
    }

    var sheetHeader: some View {
        VStack(spacing: 2) {
            Capsule().fill(Color.secondary.opacity(0.45)).frame(width: 36, height: 5)
                .accessibilityHidden(true)
            HStack(spacing: 4) {
                switch page {
                case .filters:
                    sheetTitle("Place categories", compact: "Filters", page: .filters)
                    mapControl("Close filters", symbol: "xmark", id: "Cancel map categories") { show(.peek) }
                case .places:
                    sheetTitle(clusterPoints == nil ? "Park places" : "Places here", compact: "Places", page: .places)
                    if typeSize.isAccessibilitySize {
                        mapControl("Done", symbol: "xmark") { show(.peek) }
                    } else {
                        Button { show(.peek) } label: { Text("Done").pivotTouchTarget() }
                            .padding(.trailing, 6)
                    }
                case .details:
                    mapControl("Back to selected place", symbol: "chevron.left") { show(.selection) }
                    sheetTitle("Ride information", compact: "Ride", page: .details)
                    if let park, let selectedRide {
                        RideActionMenu(ride: selectedRide, park: park)
                    }
                    collapseControl
                case .peek, .selection:
                    mapControl("Filter map places", symbol: category == nil
                               ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill") {
                        show(.filters)
                    }
                    .accessibilityValue(openOnly ? "Open rides only" : category?.title ?? "All places")
                    browseControl
                    if let onRefresh {
                        Button { Task { await onRefresh() } } label: {
                            Group {
                                if isRefreshing { ProgressView() }
                                else { Image(systemName: "arrow.clockwise").font(.system(size: 17, weight: .medium)) }
                            }
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Refresh map waits").accessibilityIdentifier("Refresh map waits")
                        .disabled(isRefreshing)
                    }
                    if page == .selection { collapseControl }
                }
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 8)
        }
        .padding(.top, 7)
        .padding(.bottom, 4)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { drag in
            let delta = drag.translation
            guard abs(delta.height) > abs(delta.width) else { return }
            if delta.height > 22 { show(.peek) }
            else if delta.height < -22 {
                if page == .peek { show(selected == nil ? .places : .selection) }
                else if page == .selection, selected?.rideId != nil, selectedRide != nil { show(.details) }
            }
        })
    }

    func sheetTitle(_ title: String, compact: String, page: SheetPage) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(title).fixedSize()
            Text(compact).fixedSize(horizontal: false, vertical: true)
        }
            .font(.headline).foregroundStyle(.primary)
            .padding(.leading, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($sheetFocus, equals: page)
    }

    var collapseControl: some View {
        mapControl("Collapse map sheet", symbol: "chevron.down") { show(.peek) }
            .accessibilityHint("Keeps this place selected")
    }

    var browseControl: some View {
        let count = points.count
        let result: String = switch category {
        case .ride: "\(count) \(openOnly ? "open " : "")\(count == 1 ? "ride" : "rides")"
        case .restaurant: "\(count) dining \(count == 1 ? "location" : "locations")"
        case .show: "\(count) \(count == 1 ? "show" : "shows")"
        case nil: "\(count) \(count == 1 ? "place" : "places")"
        }
        let browsing = "Browse \(result)"
        let retained = page == .peek && !searchFocused ? selected : nil
        return Button {
            if retained != nil { show(.selection) }
            else { clusterPoints = nil; show(.places) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: retained == nil ? "list.bullet" : "mappin.circle")
                    .font(.system(size: 16, weight: .semibold))
                if let retained {
                    ViewThatFits(in: .horizontal) {
                        Text(retained.name).fixedSize()
                        Text("Selected place").fixedSize()
                        Text("Selected").fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    // Wrap the same localized count as text grows. The native
                    // keyboard and the selection page need a shorter header.
                    Text(typeSize.isAccessibilitySize && (searchFocused || page == .selection) ? "Browse" : browsing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("Browse map places")
        .accessibilityLabel(retained.map { "Show selected place, \($0.name)" } ?? browsing)
        .accessibilityHint("Expands the map sheet")
        .accessibilityFocused($sheetFocus, equals: .peek)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: show(retained == nil ? .places : .selection)
            case .decrement: show(.peek)
            @unknown default: break
            }
        }
    }

    var filters: some View {
        VStack(spacing: 2) {
            categoryRow(nil)
            ForEach(ParkMapCategory.allCases) { categoryRow($0) }
            Divider()
            Toggle(isOn: Binding(get: { openOnly }, set: { enabled in
                openOnly = enabled
                if enabled { category = .ride }
                clearExcludedSelection()
            })) {
                Text("Open rides only").fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: PivotLayout.target)
            }
            .contentShape(Rectangle())
            .accessibilityHint("Limits results to rides with a current open status")
        }
        .padding(.horizontal, PivotLayout.gutter).padding(.vertical, 6)
    }

    func categoryRow(_ value: ParkMapCategory?) -> some View {
        let title = value?.title ?? "All places"
        let chosen = category == value
        return Button {
            if category != value { openOnly = false }
            category = value
            clearExcludedSelection()
            show(.peek)
        } label: {
            HStack(spacing: 12) {
                // Decorative symbols stay within their columns when a category
                // name wraps at accessibility sizes.
                Image(systemName: value?.symbol ?? "map")
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 26).foregroundStyle(accent)
                    .accessibilityHidden(true)
                Text(title).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if chosen {
                    Image(systemName: "checkmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(accent).accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(chosen ? "Selected" : "")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    var selectedRide: LiveRide? {
        guard let rideID = selected?.rideId else { return nil }
        return rides.first { $0.id == rideID }
    }

    @ViewBuilder
    func selectedWait(_ value: ParkMapRidePresentation) -> some View {
        let caption = Text(value.waitMinutes == nil ? "Ride status" : "Current wait")
            .font(.caption).foregroundStyle(Color.pivotMuted)
        let reading = Text(value.title).font(.title2.bold()).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("Selected ride wait")
        let stacked = VStack(alignment: .leading, spacing: 2) {
            caption
            reading
        }
        if typeSize.isAccessibilitySize, value.waitMinutes != nil {
            // The details button already moves below the wait at large sizes.
            // Use that width for the minutes when both labels fit, leaving
            // more room for a wrapped ride name on a compact screen.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    caption.fixedSize()
                    Spacer(minLength: 0)
                    reading.fixedSize()
                }
                .padding(.vertical, 6)
                stacked
            }
        } else {
            stacked
        }
    }

    func selectedPlace(_ point: ParkMapPoint) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                Text(point.name).font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("Selected place name")
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($sheetFocus, equals: .selection)
                mapControl("Close place details", symbol: "xmark.circle.fill") {
                    selectedID = nil
                    show(.peek)
                }
            }
            if point.category == .ride {
                let value = ridePresentation(point)
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout())
                layout {
                    selectedWait(value)
                    if !typeSize.isAccessibilitySize { Spacer() }
                    if selectedRide != nil {
                        Button { show(.details) } label: {
                            Label("Ride details", systemImage: "info.circle")
                                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                    }
                }
                if value.waitMinutes == nil || onRefresh == nil {
                    Text(value.detail).font(.caption).foregroundStyle(Color.pivotMuted)
                }
            } else {
                Text(status(point, shows: point.category == .show ? showListings : []))
                    .font(.subheadline).foregroundStyle(Color.pivotMuted)
            }
            if onRefresh != nil { feedStatus }
        }
        .padding(.horizontal, PivotLayout.gutter).padding(.bottom, 12)
    }

    var feedStatus: some View {
        let health = DashboardFeedHealth.presentation(parkSelected: park != nil, snapshot: snapshot,
            isLoading: isRefreshing, refreshFailed: refreshFailed, at: now)
        return Text(health.status)
            .font(.caption).foregroundStyle(Color.pivotMuted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("Map feed status")
    }

    var places: some View {
        let shows = showListings
        return LazyVStack(alignment: .leading, spacing: 0) {
            if onRefresh != nil { feedStatus.padding(.vertical, 6) }
            ForEach(clusterPoints ?? points) { point in
                let detail = status(point, shows: shows)
                Button {
                    selectedID = point.id
                    session.cameraWasUserAdjusted = true
                    command = .init(action: .focus(point.coordinate))
                    show(.selection)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(point.name).foregroundStyle(.primary)
                            Text(detail).font(.caption).foregroundStyle(Color.pivotMuted)
                        }
                    } icon: { Image(systemName: point.category.symbol).foregroundStyle(point.category.color) }
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("map-place-row-\(point.id)")
                .accessibilityLabel("\(point.name). \(detail)")
                Divider()
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Map coverage & sources").font(.headline).accessibilityAddTraits(.isHeader)
                Link(destination: URL(string: "https://www.themeparks.wiki/")!) {
                    Text("Locations by ThemeParks.wiki").pivotTouchTarget()
                }
                Text("Catalog checked \(String(catalog?.generatedAt.prefix(10) ?? "Unknown")). \(parkData?.missing.count ?? 0) places omitted because coordinates are unavailable or outside the park area.")
                Text("Provider listings may be incomplete, seasonal, or closed. A pin does not confirm operation. Restaurant hours and menus are unavailable. Check Shows for today’s performances. Follow posted paths. This map is for orientation.")
            }
            .font(.caption).foregroundStyle(Color.pivotMuted)
            .padding(.vertical, 12)
        }
        .padding(.horizontal, PivotLayout.gutter)
    }
}

#if DEBUG
/// Local simulator fixtures only; never compiled into the device Release archive.
struct NativeParkMapUITestScreen: View {
    @StateObject private var day = NativeDayExperienceStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    private let catalog: ParkMapCatalog
    private let snapshot: LiveParkSnapshot
    private let refreshFailed = ProcessInfo.processInfo.arguments.contains("--map-refresh-failed")

    init(at date: Date = Date()) {
        let now = date.timeIntervalSince1970
        let cases: [(String, String, Int?, Double)] = [
            ("Current wait ride", "OPEN", 35, 0), ("Walk-on ride", "OPEN", 0, 0),
            ("Unposted wait ride", "OPEN", nil, 0), ("Delayed ride", "DOWN", 99, -3600),
            ("Scheduled ride", "SCHEDULED", 99, 0), ("Inactive ride", "PARK_INACTIVE", 99, 0),
            ("Old wait ride", "OPEN", 80, -901), ("Stale ride", "STALE", 99, 0),
            ("Unknown ride", "NEW_STATUS", 99, 0), ("Unmapped ride", "OPEN", 10, 0)
        ]
        var points = cases.enumerated().map { index, value in
            ParkMapPoint(id: "fixture-\(index + 1)", name: value.0, category: .ride,
                latitude: 28.4177 + Double(index / 4) * 0.001,
                longitude: -81.5812 + Double(index % 4) * 0.001, rideId: index + 1)
        }
        points += [
            ParkMapPoint(id: "fixture-food-a", name: "North counter", category: .restaurant, latitude: 28.4177, longitude: -81.5812, rideId: nil),
            ParkMapPoint(id: "fixture-food-b", name: "South counter", category: .restaurant, latitude: 28.4177, longitude: -81.5812, rideId: nil)
        ]
        catalog = ParkMapCatalog(generatedAt: "2026-10-30", parks: ["6": ParkMapPark(name: "Magic Kingdom Park", points: points, missing: [])])
        let rides: [[String: Any]] = cases.dropLast().enumerated().map { index, value in
            let expiring = index == 0 && ProcessInfo.processInfo.arguments.contains("--map-wait-expiring")
            let offset = expiring ? 20 - DashboardFeedHealth.maximumAge : value.3
            var ride: [String: Any] = ["id": index + 1, "name": value.0, "land": "Fixture land",
                "status": value.1, "isOpen": value.1 == "OPEN", "lastUpdated": now + offset,
                "weatherExposure": "INDOOR", "radarEligible": true, "radarCategory": "RIDE",
                "reopenPending": false, "trend": [99]]
            if let wait = value.2 { ride["waitTime"] = wait }
            return ride
        }
        let payload: [String: Any] = ["parkId": 6,
            "park": ["name": "Magic Kingdom Park", "destination": "Walt Disney World", "operator": "Disney", "country": "United States", "timezone": "America/New_York"],
            "parkActive": true, "feedHealthy": true, "fetchedAt": now, "sourceUpdatedAt": now,
            "cacheAgeSeconds": 0, "rides": rides,
            "metrics": ["openCount": 3, "downCount": 1, "scheduledCount": 1, "reportingCount": rides.count],
            "source": ["name": "UI test fixture", "url": "https://example.invalid", "updateCadenceMinutes": 5],
            "weather": ["location": ["parkId": 6, "parkName": "Magic Kingdom Park", "latitude": 28.4177, "longitude": -81.5812],
                "fetchedAt": now, "activeAlerts": [],
                "nws": ["status": "UNAVAILABLE", "observationStatus": "UNAVAILABLE", "forecastStatus": "UNAVAILABLE", "alertsStatus": "UNAVAILABLE", "url": "https://example.invalid"],
                "lightning": ["status": "UNAVAILABLE", "densityDetectedAt": [], "parkCoordinateDensityDetectedAt": [], "sampleRadiusMiles": 5,
                    "periodsDetected30Minutes": 0, "coverageMinutes": 0, "url": "https://example.invalid"]]]
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        snapshot = try! decoder.decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: payload))
    }

    static func rootSnapshot(at date: Date = Date()) -> LiveParkSnapshot {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
        let base = NativeParkMapUITestScreen(at: date).snapshot
        var payload = try! JSONSerialization.jsonObject(with: encoder.encode(base)) as! [String: Any]
        let points = try! ParkMapCatalog.load().parks["6"]!.points.filter { $0.rideId != nil }
        let selected = points.filter { [138, 137, 131].contains($0.rideId!) }
        let original = (payload["rides"] as! [[String: Any]])[0]
        payload["rides"] = selected.enumerated().map { index, point -> [String: Any] in
            var ride = original
            ride["id"] = point.rideId!; ride["name"] = point.name; ride["waitTime"] = 35 + index * 5
            ride["location"] = ["latitude": point.latitude, "longitude": point.longitude]
            return ride
        }
        // Keep the synthetic performance on the same park day as the Shows
        // clock, even when a UI test starts in the last two hours of the day.
        let showDate = ReferenceParkUITestFixture.reviewTime ?? date
        let showTime = showDate.timeIntervalSince1970
        payload["shows"] = [["id": "apple-ui-show", "name": "Castle afternoon performance", "sourceUpdatedAt": showTime,
            "nextShowAt": showTime + 7200, "showtimes": [["startTime": showTime + 7200, "endTime": showTime + 9000]]]]
        payload["showsSourceUpdatedAt"] = showTime
        payload["showsSource"] = ["name": "Fixture", "label": "Entertainment schedule",
            "url": "https://example.invalid", "fetchedAt": showTime, "sourceUpdatedAt": showTime,
            "scheduleDate": ParkHoursSnapshot.localDate(for: .magicKingdom, at: showDate),
            "stale": false, "updateCadenceMinutes": 5] as [String: Any]
        let now = date.timeIntervalSince1970
        payload["parkHours"] = ["parkId": 6, "parkName": "Magic Kingdom Park", "timezone": "America/New_York",
            "date": ParkHoursSnapshot.localDate(for: .magicKingdom, at: date), "fetchedAt": now,
            "cacheAgeSeconds": 0, "cacheHit": false, "stale": false,
            "regular": ["openingTime": now - 3600, "closingTime": now + 28800, "label": "Park open", "type": "OPERATING"],
            "earlyEntry": ["openingTime": now - 5400, "closingTime": now - 3600, "label": "Early entry", "type": "EXTRA_HOURS"],
            "source": ["name": "UI fixture", "label": "UI fixture", "url": "https://example.invalid", "termsUrl": "https://example.invalid", "updateCadenceMinutes": 5]]
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        return try! decoder.decode(LiveParkSnapshot.self, from: JSONSerialization.data(withJSONObject: payload))
    }

    var body: some View {
        NavigationStack {
            ParkMapView(park: .magicKingdom, snapshot: snapshot, onChoosePark: {},
                        refreshFailed: refreshFailed, catalogOverride: catalog)
                .environmentObject(day)
                .background(Color.pivotBackground)
                .navigationTitle("Map test park").navigationBarTitleDisplayMode(.inline)
        }
    }
}
#endif
