import SwiftUI
@preconcurrency import MapLibre

struct MapState: Equatable {
    var baseMap: BaseMap
    var selection: MapSelection?
    var filters: MapFilters
    var activeClosures: Set<String> = []
    var avalanche = AvalancheOverlay()
    var route = RouteOverlay()
}

/// Where you are when it is off the screen (outside the Tatras): an arrow at the screen edge.
struct UserIndicator: Equatable {
    let point: CGPoint          // at the screen edge
    let angle: Double           // radians, screen coordinates (0 = right, π/2 = down)
    let distance: Double        // metres from the map centre
}

struct TatryMapView: UIViewRepresentable {
    let state: MapState
    let focus: FocusRequest?
    let locate: UUID?
    var resetNorth: UUID? = nil
    var onHeading: ((Double) -> Void)? = nil
    let bottomInset: CGFloat
    let segmentLookup: (String) -> TrailSegment?
    let onTap: (MapSelection?) -> Void
    var onWaypointTap: (UUID) -> Void = { _ in }
    /// a route is being planned: a tap adds a place only when it hits the place's marker itself
    var planning = false
    var onLegTap: (Int) -> Void = { _ in }
    /// long press: coordinate + metres per screen point; returns true when it did something
    var onLongPress: (CLLocationCoordinate2D, Double) -> Bool = { _, _ in false }
    /// press-and-drag of a route point: id, coordinate, metres per point, finished
    var onDragPoint: (UUID, CLLocationCoordinate2D, Double, Bool) -> Void = { _, _, _, _ in }
    /// your position is off the screen → arrow at the edge (nil = on screen / unknown)
    var onUserIndicator: (UserIndicator?) -> Void = { _ in }
    /// "my location" while you are outside the Tatras – the map stays, distance in metres
    var onLocatedOutside: (Double) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MLNMapView {
        SatelliteImagery.install()               // colour balance of the orthophoto tiles
        let map = MLNMapView(frame: .zero, styleURL: MapStyle.baseStyleURL())
        map.delegate = context.coordinator
        map.setCenter(CLLocationCoordinate2D(latitude: 49.20, longitude: 19.98), zoomLevel: 9.6, animated: false)
        map.minimumZoomLevel = 8.2              // the whole Tatras fit the screen width, not more
        map.maximumZoomLevel = 20              // detailed planning off trails
        map.compassView.isHidden = true          // our own compass lives in the control stack
        // a flick glides further and a little longer (MapLibre: glide = velocity × rate / 4 over `rate` s;
        // the default 0.998 felt sluggish next to other map apps); also lengthens the pinch-zoom glide
        map.decelerationRate = 1.35
        map.logoViewPosition = .bottomLeft
        map.attributionButtonPosition = .bottomLeft
        map.attributionButtonMargins = CGPoint(x: 96, y: 8)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        for g in map.gestureRecognizers ?? [] where g is UITapGestureRecognizer {
            tap.require(toFail: g)
        }
        map.addGestureRecognizer(tap)
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        press.minimumPressDuration = 0.4
        press.allowableMovement = 12
        map.addGestureRecognizer(press)
        // touch a route point and drag it right away (no waiting); elsewhere the map pans as usual
        let drag = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePointDrag(_:)))
        drag.maximumNumberOfTouches = 1
        drag.delegate = context.coordinator
        for g in map.gestureRecognizers ?? [] where g is UIPanGestureRecognizer {
            g.require(toFail: drag)                // the map pans only when the touch is not on a point
        }
        map.addGestureRecognizer(drag)
        context.coordinator.pointDrag = drag

        context.coordinator.mapView = map
        context.coordinator.parent = self
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        let c = context.coordinator
        c.parent = self
        c.apply(state)
        if let focus { c.applyFocus(focus, bottomInset: bottomInset) }
        if let resetNorth, resetNorth != c.lastReset {
            c.lastReset = resetNorth
            map.resetNorth()
        }
        if let locate, locate != c.lastLocate {
            c.lastLocate = locate
            c.locate(map)
        }
    }

    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate, UIGestureRecognizerDelegate {
        weak var mapView: MLNMapView?
        var parent: TatryMapView?
        var lastLocate: UUID?
        var lastReset: UUID?
        private var lastHeading = 0.0

        func mapViewRegionIsChanging(_ mapView: MLNMapView) {
            if gestureStepping(mapView) { keepCentreInside(mapView, animated: false) }
            reportHeading(mapView)
            updateUserIndicator(mapView)
        }
        func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
            if !gestureStepping(mapView) { keepCentreInside(mapView, animated: true) }   // safety net only
            reportHeading(mapView)
            updateUserIndicator(mapView)
        }

        // MARK: Staying on the Tatras

        /// The map centre stays inside the Tatras' bounding box – without ever cancelling an animation:
        /// • while a finger moves (pan / pinch / rotate step) the centre is put back right after the
        ///   step, before the frame is drawn → the map glides along the edge;
        /// • a glide after lifting the fingers, a double-tap zoom etc. is checked *before* it starts
        ///   (shouldChangeFrom): a target inside runs as is; a target outside is replaced by our own
        ///   smooth glide to the nearest point on the edge. A straight move between two points inside
        ///   a rectangle stays inside, so nothing has to be corrected while it runs.
        private var clamping = false

        func gestureStepping(_ map: MLNMapView) -> Bool {
            (map.gestureRecognizers ?? []).contains { g in
                g !== pointDrag && (g is UIPanGestureRecognizer || g is UIPinchGestureRecognizer || g is UIRotationGestureRecognizer)
                    && (g.state == .began || g.state == .changed)
            }
        }

        func mapView(_ mapView: MLNMapView, shouldChangeFrom oldCamera: MLNMapCamera, to newCamera: MLNMapCamera) -> Bool {
            if gestureStepping(mapView) { return true }
            guard let c = TatryOutline.shared.clamp(newCamera.centerCoordinate),
                  let cam = newCamera.copy() as? MLNMapCamera else { return true }
            cam.centerCoordinate = c
            DispatchQueue.main.async { [weak mapView] in
                mapView?.setCamera(cam, withDuration: 0.45, animationTimingFunction: CAMediaTimingFunction(name: .easeOut))
            }
            return false
        }

        private func keepCentreInside(_ map: MLNMapView, animated: Bool) {
            guard !clamping, let target = TatryOutline.shared.clamp(map.centerCoordinate) else { return }
            clamping = true
            map.setCenter(target, animated: animated)
            clamping = false
        }

        // MARK: My location

        private var pendingLocate = false
        /// the arrow to your position shows for a few seconds after tapping "my location"
        private var indicatorUntil = Date.distantPast
        static let indicatorSeconds = 6.0

        func locate(_ map: MLNMapView) {
            map.showsUserLocation = true
            indicatorUntil = Date().addingTimeInterval(Self.indicatorSeconds)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.indicatorSeconds + 0.1) { [weak self, weak map] in
                if let self, let map { self.updateUserIndicator(map) }
            }
            if let loc = map.userLocation?.location, loc.horizontalAccuracy >= 0 {
                show(loc, on: map)
            } else {
                pendingLocate = true
            }
        }

        /// Inside the Tatras: follow you. Outside: the map stays, an arrow at the edge points to you.
        private func show(_ loc: CLLocation, on map: MLNMapView) {
            if TatryOutline.shared.clamp(loc.coordinate) == nil {
                map.setUserTrackingMode(.follow, animated: true, completionHandler: nil)
            } else {
                map.userTrackingMode = .none
                let c = map.centerCoordinate
                parent?.onLocatedOutside(loc.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude)))
            }
            updateUserIndicator(map)
        }

        func mapView(_ mapView: MLNMapView, didUpdate userLocation: MLNUserLocation?) {
            guard let loc = userLocation?.location else { return }
            if pendingLocate {
                pendingLocate = false
                show(loc, on: mapView)
            } else if mapView.userTrackingMode != .none, TatryOutline.shared.clamp(loc.coordinate) != nil {
                mapView.userTrackingMode = .none          // you left the Tatras – the map stays on them
            }
            updateUserIndicator(mapView)
        }

        private var lastIndicator: UserIndicator?
        private func updateUserIndicator(_ map: MLNMapView) {
            var ind: UserIndicator?
            if Date() < indicatorUntil, map.showsUserLocation, let loc = map.userLocation?.location, loc.horizontalAccuracy >= 0 {
                let p = map.convert(loc.coordinate, toPointTo: map)
                let bottom = max(130, (parent?.bottomInset ?? 110) + 24)
                let r = map.bounds.inset(by: UIEdgeInsets(top: 130, left: 36, bottom: bottom, right: 36))
                if r.width > 0, r.height > 0, !r.contains(p) {
                    let c = CGPoint(x: r.midX, y: r.midY)
                    let dx = p.x - c.x, dy = p.y - c.y
                    let t = min(dx == 0 ? .infinity : abs(r.width / 2 / dx), dy == 0 ? .infinity : abs(r.height / 2 / dy))
                    let mc = map.centerCoordinate
                    ind = UserIndicator(point: CGPoint(x: c.x + dx * t, y: c.y + dy * t), angle: atan2(Double(dy), Double(dx)),
                                        distance: loc.distance(from: CLLocation(latitude: mc.latitude, longitude: mc.longitude)))
                }
            }
            let changed: Bool
            switch (ind, lastIndicator) {
            case (nil, nil): changed = false
            case let (a?, b?): changed = hypot(a.point.x - b.point.x, a.point.y - b.point.y) > 1 || abs(a.distance - b.distance) > 50
            default: changed = true
            }
            if changed {
                lastIndicator = ind
                parent?.onUserIndicator(ind)
            }
        }

        private func reportHeading(_ mapView: MLNMapView) {
            let h = mapView.direction
            if abs(h - lastHeading) > 0.5 || (h == 0 && lastHeading != 0) {
                lastHeading = h
                parent?.onHeading?(h)
            }
        }
        private var style: MLNStyle?
        private var applied: MapState?
        private var lastFocus: UUID?
        private var pendingFocus: (FocusRequest, CGFloat)?

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            self.style = style
            MapIcons.register(in: style)
            MapStyle.installDataLayers(in: style)
            applied = nil
            if let s = parent?.state { apply(s) }
            if let (f, inset) = pendingFocus {
                pendingFocus = nil
                lastFocus = nil
                applyFocus(f, bottomInset: inset)
            }
            #if DEBUG
            MapBenchmark.startIfRequested(mapView)
            #endif
        }

        #if DEBUG
        func mapViewDidFinishRenderingFrame(_ mapView: MLNMapView, fullyRendered: Bool, frameEncodingTime: Double, frameRenderingTime: Double) {
            MapBenchmark.active?.frame(encode: frameEncodingTime, render: frameRenderingTime, fully: fullyRendered)
        }
        #endif

        func apply(_ s: MapState) {
            guard let style else { return }
            let old = applied
            if old?.baseMap != s.baseMap {
                MapStyle.setBaseMap(s.baseMap, in: style)
            }
            if old?.route != s.route {
                MapStyle.setRoute(s.route, in: style)
            }
            if old?.avalanche != s.avalanche {
                MapStyle.setAvalancheOverlay(s.avalanche, in: style)
            }
            if old?.selection != s.selection {
                MapStyle.setSelection(s.selection, in: style)
            }
            if old?.filters != s.filters {
                MapStyle.setFilters(s.filters, in: style)
            }
            if old?.activeClosures != s.activeClosures {
                MapStyle.setActiveClosures(s.activeClosures, in: style)
            }
            applied = s
        }

        func applyFocus(_ f: FocusRequest, bottomInset: CGFloat) {
            guard f.id != lastFocus, let map = mapView else { return }
            guard style != nil, map.bounds.width > 0 else {
                pendingFocus = (f, bottomInset)
                return
            }
            lastFocus = f.id
            guard !f.coordinates.isEmpty else { return }
            var minLat = 90.0, maxLat = -90.0, minLon = 180.0, maxLon = -180.0
            for c in f.coordinates {
                minLat = min(minLat, c.latitude); maxLat = max(maxLat, c.latitude)
                minLon = min(minLon, c.longitude); maxLon = max(maxLon, c.longitude)
            }
            let size = map.bounds.size
            let topPad: CGFloat = 120
            let bottomPad = min(bottomInset + 30, size.height * 0.55)
            let midLat = (minLat + maxLat) / 2, midLon = (minLon + maxLon) / 2

            // Zoom that fits the bounds into the visible area (MapLibre: 512 pt world at zoom 0)
            let availW = max(size.width - 80, 100), availH = max(size.height - topPad - bottomPad, 100)
            let latRad = midLat * .pi / 180
            let spanX = max(maxLon - minLon, 1e-6) / 360 * 512
            let mercY: (Double) -> Double = { lat in
                let r = lat * .pi / 180
                return log(tan(.pi / 4 + r / 2)) / (2 * .pi) * 512
            }
            let spanY = max(mercY(maxLat) - mercY(minLat), 1e-6)
            var zoom = min(log2(availW / spanX), log2(availH / spanY))
            zoom = min(zoom, f.zoom ?? 15.5)
            zoom = max(zoom, 9)

            // Shift the centre south so the target sits in the middle of the area above the sheet
            let shiftPts = (bottomPad - topPad) / 2
            let degPerPt = 360 / (512 * pow(2, zoom)) * cos(latRad)
            let center = CLLocationCoordinate2D(latitude: midLat - shiftPts * degPerPt, longitude: midLon)
            map.setCenter(center, zoomLevel: zoom, direction: map.direction, animated: true, completionHandler: nil)
        }

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard let map = mapView, let parent else { return }
            let p = g.location(in: map)
            let rect = CGRect(x: p.x - 22, y: p.y - 22, width: 44, height: 44)

            // route points first – the nearest one within ~a fingertip (selects it, never adds a point)
            let wpRect = CGRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48)
            var bestWP: (UUID, CGFloat)?
            for f in map.visibleFeatures(in: wpRect, styleLayerIdentifiers: ["route-wp"]) {
                guard let s = f.attribute(forKey: "id") as? String, let id = UUID(uuidString: s) else { continue }
                let q = map.convert(f.coordinate, toPointTo: map)
                let d = hypot(q.x - p.x, q.y - p.y)
                if d <= 24, bestWP == nil || d < bestWP!.1 { bestWP = (id, d) }
            }
            if let bestWP {
                parent.onWaypointTap(bestWP.0)
                return
            }

            // POIs first – they sit on top of trails
            var bestPOI: (String, CGFloat)?
            for f in map.visibleFeatures(in: rect, styleLayerIdentifiers: parent.planning ? MapStyle.poiLayerIDs : MapStyle.poiTapLayerIDs) {
                guard let id = f.attribute(forKey: "id") as? String,
                      (f.attribute(forKey: "type") as? String).flatMap(POIType.init(rawValue:))?.isSelectable ?? true else { continue }
                let q = map.convert(f.coordinate, toPointTo: map)
                let d = hypot(q.x - p.x, q.y - p.y)
                // while planning only the marker itself counts (labels are big – a tap next to a
                // route point must not add the summit once more)
                if parent.planning && d > 18 { continue }
                if bestPOI == nil || d < bestPOI!.1 { bestPOI = (id, d) }
            }
            if let bestPOI {
                parent.onTap(.poi(bestPOI.0))
                return
            }

            // a leg of the planned route (nearest one under the finger)
            var bestLeg: (Int, CGFloat)?
            for f in map.visibleFeatures(in: rect.insetBy(dx: 6, dy: 6), styleLayerIdentifiers: ["route-leg-hit"]) {
                guard let leg = (f.attribute(forKey: "leg") as? NSNumber)?.intValue, let line = f as? MLNPolylineFeature else { continue }
                let coords = Array(UnsafeBufferPointer(start: line.coordinates, count: Int(line.pointCount)))
                let d = distance(from: p, to: coords, in: map)
                if bestLeg == nil || d < bestLeg!.1 { bestLeg = (leg, d) }
            }
            if let bestLeg {
                parent.onLegTap(bestLeg.0)
                return
            }

            var bestSeg: (String, CGFloat)?
            let segRect = rect.insetBy(dx: 4, dy: 4)
            for f in map.visibleFeatures(in: segRect, styleLayerIdentifiers: MapStyle.segmentLayerIDs) {
                guard let id = f.attribute(forKey: "id") as? String, let seg = parent.segmentLookup(id) else { continue }
                let d = distance(from: p, to: seg.coordinates, in: map)
                if bestSeg == nil || d < bestSeg!.1 { bestSeg = (id, d) }
            }
            parent.onTap(bestSeg.map { .segment($0.0) })
        }

        private var dragging: UUID?

        // MARK: Dragging a route point straight away

        weak var pointDrag: UIPanGestureRecognizer?
        private var touchStart: CGPoint?
        private var dragOffset = CGPoint.zero

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if g === pointDrag, let map = mapView { touchStart = touch.location(in: map) }
            return true
        }

        /// Begins only when the finger went down on a route point.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === pointDrag else { return true }
            guard let map = mapView, let p = touchStart else { return false }
            let rect = CGRect(x: p.x - 20, y: p.y - 20, width: 40, height: 40)
            guard let f = map.visibleFeatures(in: rect, styleLayerIdentifiers: ["route-wp"]).first,
                  let s = f.attribute(forKey: "id") as? String, let id = UUID(uuidString: s) else { return false }
            let q = map.convert(f.coordinate, toPointTo: map)
            dragOffset = CGPoint(x: q.x - p.x, y: q.y - p.y)     // the point keeps its place under the finger
            dragging = id
            return true
        }

        @objc func handlePointDrag(_ g: UIPanGestureRecognizer) {
            guard let map = mapView, let parent, let id = dragging else { return }
            let f = g.location(in: map)
            let p = CGPoint(x: f.x + dragOffset.x, y: f.y + dragOffset.y)
            let c = map.convert(p, toCoordinateFrom: map)
            let mpp = map.metersPerPoint(atLatitude: c.latitude)
            switch g.state {
            case .began:
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                parent.onDragPoint(id, c, mpp, false)
            case .changed:
                parent.onDragPoint(id, c, mpp, false)
            case .ended, .cancelled, .failed:
                parent.onDragPoint(id, c, mpp, true)
                dragging = nil
            default:
                break
            }
        }

        /// Long press: on a route point → drag it; elsewhere → new route point.
        @objc func handleLongPress(_ g: UILongPressGestureRecognizer) {
            guard let map = mapView, let parent else { return }
            let p = g.location(in: map)
            let c = map.convert(p, toCoordinateFrom: map)
            let mpp = map.metersPerPoint(atLatitude: c.latitude)
            switch g.state {
            case .began:
                let rect = CGRect(x: p.x - 18, y: p.y - 18, width: 36, height: 36)
                if let f = map.visibleFeatures(in: rect, styleLayerIdentifiers: ["route-wp"]).first,
                   let s = f.attribute(forKey: "id") as? String, let id = UUID(uuidString: s) {
                    dragging = id
                    map.allowsScrolling = false
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    parent.onDragPoint(id, c, mpp, false)
                } else if parent.onLongPress(c, mpp) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
            case .changed:
                if let id = dragging { parent.onDragPoint(id, c, mpp, false) }
            case .ended, .cancelled, .failed:
                if let id = dragging {
                    parent.onDragPoint(id, c, mpp, true)
                    dragging = nil
                    map.allowsScrolling = true
                }
            default:
                break
            }
        }

        private func distance(from p: CGPoint, to coords: [CLLocationCoordinate2D], in map: MLNMapView) -> CGFloat {
            var best = CGFloat.greatestFiniteMagnitude
            var prev: CGPoint?
            for c in coords {
                let q = map.convert(c, toPointTo: map)
                if let a = prev {
                    best = min(best, segDist(p, a, q))
                }
                prev = q
            }
            return best
        }

        private func segDist(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            var t = len2 > 0 ? ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2 : 0
            t = max(0, min(1, t))
            return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
        }
    }
}
