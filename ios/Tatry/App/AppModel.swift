import SwiftUI
import SwiftData
import CoreLocation

enum AppTab: Hashable { case map, routes, help }

enum MapSelection: Hashable, Identifiable {
    case segment(String)
    case poi(String)

    var id: String {
        switch self {
        case .segment(let s): "s:" + s
        case .poi(let p): "p:" + p
        }
    }
}

struct FocusRequest: Equatable {
    let id = UUID()
    let coordinates: [CLLocationCoordinate2D]
    let zoom: Double?

    static func == (a: FocusRequest, b: FocusRequest) -> Bool { a.id == b.id }
}

struct MapFilters: Equatable, Codable {
    var unmarked = true
    var restricted = true
    var tracks = true
    var slope = false
    var abandoned = true
    var climbing = true
    /// T1–T6 badges on the trails (off unless switched on in the layers menu)
    var difficulty = false
    /// steep slopes where today's avalanche bulletin has a problem (elevation + aspect)
    var avalanche = false

    init() {}

    /// filters saved by an older version lack the newer switches – they get their defaults
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MapFilters()
        unmarked = try c.decodeIfPresent(Bool.self, forKey: .unmarked) ?? d.unmarked
        restricted = try c.decodeIfPresent(Bool.self, forKey: .restricted) ?? d.restricted
        tracks = try c.decodeIfPresent(Bool.self, forKey: .tracks) ?? d.tracks
        slope = try c.decodeIfPresent(Bool.self, forKey: .slope) ?? d.slope
        abandoned = try c.decodeIfPresent(Bool.self, forKey: .abandoned) ?? d.abandoned
        climbing = try c.decodeIfPresent(Bool.self, forKey: .climbing) ?? d.climbing
        difficulty = try c.decodeIfPresent(Bool.self, forKey: .difficulty) ?? d.difficulty
        avalanche = try c.decodeIfPresent(Bool.self, forKey: .avalanche) ?? d.avalanche
    }
}

/// The avalanche layer's picture for the map (compared by version only).
struct AvalancheOverlay: Equatable {
    var version = 0
    var image: UIImage?
    var bounds: (north: Double, south: Double, west: Double, east: Double) = (0, 0, 0, 0)
    /// danger levels that appear in it (for the legend)
    var levels: [Int] = []

    static func == (a: AvalancheOverlay, b: AvalancheOverlay) -> Bool { a.version == b.version }
}

/// The route being planned on the map: numbered points, the path between them is computed.
struct RoutePlan {
    var routeID: UUID?                 // saved route being edited
    var name = ""
    var points: [RoutePoint] = []
    var allowUnmarked = false
    /// back to the start the same way
    var outAndBack = false
    var selected: UUID?
    /// tapped leg (from point k to k + 1) – po cestách / přímou čarou
    var selectedLeg: Int?
    var history: [[RoutePoint]] = []
    var dirty = false
}

/// What the map draws for the plan. Compared by version only (cheap SwiftUI diffing).
struct RouteOverlay: Equatable {
    struct Point {
        let id: UUID
        let coordinate: CLLocationCoordinate2D
        let number: Int                  // 0 for shape points
        let selected: Bool
        let shape: Bool
    }

    var version = 0
    var lines: [RouteLine] = []
    var points: [Point] = []
    var preview: [RouteLine] = []        // while dragging a point
    var legs: [[CLLocationCoordinate2D]] = []   // tappable legs of the way there
    var selectedLeg: Int?

    static func == (a: RouteOverlay, b: RouteOverlay) -> Bool { a.version == b.version }
}

@Observable
final class AppModel {
    private(set) var data: TrailData?
    private(set) var router: Router?
    private(set) var activeClosures: Set<String> = []
    /// steep terrain × aspect × avalanche region (aval_terrain.bin)
    private var avalancheTerrain: AvalancheTerrain?
    /// extent of gullies (tapping one shows all of it)
    private var terrainAreas: TerrainAreas?
    private(set) var avalancheOverlay = AvalancheOverlay()
    /// live avalanche bulletins (TOPR + HZS)
    let avalanche = AvalancheStore()
    /// downloaded map tiles for use without internet
    let offline = OfflineMaps()
    /// optional account: backup + sync of saved routes
    let account: AccountStore
    #if DEBUG
    /// screenshot tour (DebugLaunch `-demoShots`)
    var debugScreen: DebugScreen?
    #endif
    var loadError: String?

    var selectedTab: AppTab = .map
    var selection: MapSelection?
    var focus: FocusRequest?
    /// Short message over the map ("Bod 3 přidán", "Tady není cestička" …)
    private(set) var toast: String?
    private var toastTask: Task<Void, Never>?

    var plan: RoutePlan? {
        didSet {
            if plan?.points != oldValue?.points || plan?.allowUnmarked != oldValue?.allowUnmarked
                || plan?.outAndBack != oldValue?.outAndBack {
                recomputeRoute()
            } else if plan?.selected != oldValue?.selected || plan?.selectedLeg != oldValue?.selectedLeg {
                refreshOverlay()
            }
        }
    }
    private(set) var routeResult: RouteResult?
    private(set) var routeOverlay = RouteOverlay()
    /// A place put down between two points of the route (not on its line): ask where it belongs.
    struct PendingPoint: Identifiable {
        let id = UUID()
        let point: RoutePoint
        let leg: Int                     // between point `leg` and `leg + 1`
        let between: (String, String)    // their numbers as shown
        let endNumber: Int               // its number when added at the end
        let note: String?
    }
    var pendingPoint: PendingPoint?

    /// point being dragged on the map (live preview, the route is recomputed on release)
    private var dragPreview: (id: UUID, coordinate: CLLocationCoordinate2D)?

    var filters: MapFilters {
        didSet {
            if let d = try? JSONEncoder().encode(filters) { UserDefaults.standard.set(d, forKey: "filters") }
        }
    }

    var baseMap: BaseMap {
        didSet { UserDefaults.standard.set(baseMap.rawValue, forKey: "baseMap") }
    }

    private(set) var routes: [PlannedRoute] = []
    /// length / climb / time of every saved route (computed with the current data)
    private(set) var routeStats: [UUID: RouteStats] = [:]

    let context: ModelContext

    init(context: ModelContext) {
        self.context = context
        account = AccountStore(context: context)
        baseMap = BaseMap(rawValue: UserDefaults.standard.string(forKey: "baseMap") ?? "") ?? .tatry
        if let d = UserDefaults.standard.data(forKey: "filters"), let f = try? JSONDecoder().decode(MapFilters.self, from: d) {
            filters = f
        } else {
            filters = MapFilters()
        }
        // the badges were on by default during testing – once off for everyone, then the user's choice
        if !UserDefaults.standard.bool(forKey: "filters.difficultyOff") {
            filters.difficulty = false
            // (didSet does not run inside init – save it here)
            if let d = try? JSONEncoder().encode(filters) { UserDefaults.standard.set(d, forKey: "filters") }
            UserDefaults.standard.set(true, forKey: "filters.difficultyOff")
        }
        account.onRoutesChanged = { [weak self] in self?.refresh() }
    }

    // MARK: Loading

    func load() async {
        guard data == nil else { return }
        do {
            let (loaded, router, terrain, areas) = try await Task.detached(priority: .userInitiated) { () throws -> (TrailData, Router, AvalancheTerrain?, TerrainAreas?) in
                let d = try TrailData.loadFromBundle()
                return (d, Router(data: d, dem: DEMGrid.loadFromBundle()), AvalancheTerrain.loadFromBundle(), TerrainAreas.loadFromBundle())
            }.value
            data = loaded
            self.router = router
            avalancheTerrain = terrain
            terrainAreas = areas
            activeClosures = loaded.activeClosures()
            refresh()
            #if DEBUG
            DebugLaunch.apply(to: self)
            #endif
        } catch {
            loadError = error.localizedDescription
        }
    }

    func refresh() {
        routes = (try? context.fetch(FetchDescriptor<PlannedRoute>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
        if let router {
            routeStats = Dictionary(routes.map { ($0.uuid, router.route($0.points, allowUnmarked: $0.allowUnmarked, outAndBack: $0.outAndBack).stats) },
                                    uniquingKeysWith: { a, _ in a })
        }
    }

    // MARK: Avalanche layer

    #if DEBUG
    /// screenshot tour: the layer for made-up bulletins (to see it out of season)
    func debugAvalancheOverlay(_ byRegion: [String: AvalancheBulletin]) {
        guard let terrain = avalancheTerrain else { return }
        let lv = terrain.levels(for: byRegion)
        avalancheOverlay = AvalancheOverlay(version: avalancheOverlay.version + 1, image: terrain.image(for: byRegion), bounds: terrain.bounds,
                                            levels: Array(Set(lv.filter { $0 > 0 }.map(Int.init))).sorted())
    }
    #endif

    /// Recomputes the avalanche layer from the bulletins valid now (off the main thread – ~3 million cells).
    func updateAvalancheOverlay() async {
        guard filters.avalanche, let terrain = avalancheTerrain else {
            if avalancheOverlay.image != nil { avalancheOverlay = AvalancheOverlay(version: avalancheOverlay.version + 1) }
            return
        }
        var byRegion: [String: AvalancheBulletin] = [:]
        for p in AvalancheProvider.allCases {
            for b in avalanche.current(p) {
                for r in b.regions where byRegion[r.id] == nil || (byRegion[r.id]?.published ?? .distantPast) < (b.published ?? .distantPast) {
                    byRegion[r.id] = b
                }
            }
        }
        let (image, levels) = await Task.detached(priority: .userInitiated) { () -> (UIImage?, [Int]) in
            let lv = terrain.levels(for: byRegion)
            return (terrain.image(for: byRegion), Array(Set(lv.filter { $0 > 0 }.map(Int.init))).sorted())
        }.value
        avalancheOverlay = AvalancheOverlay(version: avalancheOverlay.version + 1, image: image, bounds: terrain.bounds, levels: levels)
    }

    // MARK: Map interaction

    func handleMapTap(_ hit: MapSelection?) {
        if plan != nil {
            // while planning a tap on a place adds it to the route; trails are not selectable
            if case .poi(let id)? = hit, let poi = data?.poiByID[id] {
                addPoint(poi: poi)
            } else if plan?.selected != nil || plan?.selectedLeg != nil {
                plan?.selected = nil
                plan?.selectedLeg = nil
            }
            return
        }
        selection = hit
    }

    func handleWaypointTap(_ id: UUID) {
        guard plan != nil else { return }
        plan?.selectedLeg = nil
        plan?.selected = plan?.selected == id ? nil : id
    }

    /// Tap on the route line between two points: choose "po cestách" / "přímou čarou" for that leg.
    func handleLegTap(_ leg: Int) {
        guard let p = plan, leg >= 0, leg < p.points.count - 1 else { return }
        plan?.selected = nil
        plan?.selectedLeg = p.selectedLeg == leg ? nil : leg
    }

    /// Long press anywhere on the map. Next to a trail the point sits on the trail (the route then
    /// follows trails); away from trails it is an off-trail point joined by straight lines. Off-trail
    /// points without a name are small shape dots – just draw the line point by point.
    /// Returns true when a point was added (for haptic feedback).
    @discardableResult
    func handleLongPress(at c: CLLocationCoordinate2D, metresPerPoint: Double) -> Bool {
        guard let router, let data else { return false }
        selection = nil
        // reach of a fingertip on the screen – when zoomed in it is only a few metres
        let radius = min(max(Self.trailReach * metresPerPoint, 1), 300)
        if let snap = router.snap(c, radius: radius, preferMain: radius * 0.6) {
            let place = data.nearestPlace(to: snap.coordinate, within: max(Self.placeReach * metresPerPoint, 1))
            let point = RoutePoint(lat: snap.coordinate.latitude, lon: snap.coordinate.longitude, poiID: place?.id, name: place?.displayName)
            insert(point, near: snap.coordinate, metresPerPoint: metresPerPoint)
        } else if let place = data.nearestPlace(to: c, within: max(Self.placeReach * metresPerPoint, 1)),
                  router.snap(place.coordinate, radius: Router.approachRadius) != nil {
            // a summit (saddle …) off the trails: an off-trail point – where to leave the trail is a visible dot
            let point = RoutePoint(lat: place.coordinate.latitude, lon: place.coordinate.longitude, poiID: place.id, name: place.displayName, free: true)
            insert(point, near: c, metresPerPoint: metresPerPoint)
        } else {
            let point = RoutePoint(lat: c.latitude, lon: c.longitude, free: true, shape: true)
            insert(point, near: c, metresPerPoint: metresPerPoint)
        }
        return true
    }

    /// How far from the finger (screen points) a new / moved point still jumps onto a trail or a place.
    /// Measured on the screen only, so zooming in makes placing precise.
    static let trailReach = 22.0
    static let placeReach = 12.0

    // MARK: Dragging a point

    func dragPoint(_ id: UUID, to c: CLLocationCoordinate2D, metresPerPoint: Double, finished: Bool) {
        guard var p = plan, let i = p.points.firstIndex(where: { $0.id == id }) else { return }
        guard finished else {
            dragPreview = (id, c)
            refreshOverlay()
            return
        }
        dragPreview = nil
        var pt = p.points[i]
        let place = data?.nearestPlace(to: c, within: max(Self.placeReach * metresPerPoint, 1))
        if !pt.free, let router, let snap = router.snap(c, radius: min(max(Self.trailReach * metresPerPoint, 1), 400), preferMain: 10) {
            pt.lat = snap.coordinate.latitude
            pt.lon = snap.coordinate.longitude
        } else {
            pt.lat = place?.coordinate.latitude ?? c.latitude
            pt.lon = place?.coordinate.longitude ?? c.longitude
            pt.free = true
        }
        pt.poiID = place?.id
        pt.name = place?.displayName
        p.history.append(p.points)
        p.points[i] = pt
        p.selected = id
        p.dirty = true
        plan = p
    }

    func selectPoint(_ id: UUID) { plan?.selected = id }

    func focus(on poi: POI, select: Bool = true) {
        selectedTab = .map
        guard poi.type.isSelectable else {
            // only a name (valley, stream, meadow …): the map shows where the name is, nothing gets selected
            focus = FocusRequest(coordinates: [poi.coordinate], zoom: poi.type == .valley ? 13 : 15)
            if select && plan == nil { selection = nil }
            return
        }
        if let b = terrainAreas?.bounds[poi.id] {
            // a gully: the whole of it in view
            focus = FocusRequest(coordinates: [b.sw, b.ne, poi.coordinate], zoom: nil)
        } else {
            focus = FocusRequest(coordinates: [poi.coordinate], zoom: poi.type == .peak ? 14.2 : 15)
        }
        if select && plan == nil { selection = .poi(poi.id) }
    }

    func focus(on segment: TrailSegment, select: Bool = true) {
        selectedTab = .map
        focus = FocusRequest(coordinates: segment.coordinates, zoom: nil)
        if select && plan == nil { selection = .segment(segment.id) }
    }

    func show(toast text: String, seconds: Double = 2.6) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    // MARK: Route planning

    func startPlan() {
        selection = nil
        plan = RoutePlan()
        selectedTab = .map
    }

    /// Is there a trail close enough to plan a route to this place?
    func canRoute(to poi: POI) -> Bool { router?.snap(poi.coordinate, radius: Router.approachRadius) != nil }

    /// Adds a place (peak, saddle, hut …) as the next point of the route.
    func addPoint(poi: POI) {
        guard let router else { return }
        let near = router.snap(poi.coordinate, radius: Router.approachRadius)
        let onTrail = near != nil
        let offPath = (near?.distance ?? 0) > Router.reach(for: poi.type)
        selection = nil
        if selectedTab != .map {
            selectedTab = .map
            focus = FocusRequest(coordinates: [poi.coordinate], zoom: 13.5)
        }
        // the same place as the last point: just select it (a double tap must not add it twice)
        if let last = plan?.points.last, last.poiID == poi.id {
            plan?.selectedLeg = nil
            plan?.selected = last.id
            return
        }
        let point = RoutePoint(lat: poi.coordinate.latitude, lon: poi.coordinate.longitude, poiID: poi.id, name: poi.displayName,
                               free: !onTrail || offPath)       // lakes, huts … are reached by the trail
        place(point, near: poi.coordinate, metresPerPoint: nil, note: !onTrail || offPath ? String(localized: "mimo cesty, rovnou čarou") : nil)
    }

    /// New point – always the next one at the end (you build the way back yourself, also along the
    /// trail you already walked). Only a named place lying between two points of the route, but not
    /// on its line, asks whether it belongs between them or at the end.
    private func insert(_ point: RoutePoint, near c: CLLocationCoordinate2D, metresPerPoint: Double, note: String? = nil) {
        place(point, near: c, metresPerPoint: metresPerPoint, note: note)
    }

    private func place(_ point: RoutePoint, near c: CLLocationCoordinate2D, metresPerPoint: Double?, note: String?) {
        let p = plan ?? RoutePlan()
        if p.points.count >= 2, let r = routeResult, point.poiID != nil, !point.shape {
            let onLine = router?.nearestLeg(c, in: r).map { $0.distance < max(22 * (metresPerPoint ?? 0), 30) } ?? false
            if !onLine, let k = legBetween(c, in: r, points: p.points) {
                pendingPoint = PendingPoint(point: point, leg: k, between: (label(around: k, forward: false), label(around: k + 1, forward: true)),
                                            endNumber: numberedCount(p.points + [point]), note: note)
                return
            }
        }
        commit(point, at: p.points.count, note: note)
    }

    #if DEBUG
    func addPointForTest(_ point: RoutePoint, near c: CLLocationCoordinate2D) { place(point, near: c, metresPerPoint: nil, note: nil) }
    #endif

    /// Going from a trail to a place off the trails (or back): where to leave / rejoin the trail, as small
    /// dots you can see, drag or delete – nothing hidden. A dot right at your own last point is not
    /// added: the route turns off there (`direct` is then set on your point).
    private func trailDots(after prev: RoutePoint, before next: RoutePoint) -> (dots: [RoutePoint], prevDirect: Bool?) {
        guard let router, let data, let r = routeResult, let last = r.snaps.indices.last else { return ([], nil) }
        let allow = plan?.allowUnmarked ?? false
        func ele(_ p: RoutePoint) -> Double? { p.poiID.flatMap { data.poiByID[$0]?.ele } }
        var dots: [Router.Dot] = []
        if next.free, next.poiID != nil, !prev.free, let a = r.snaps[last] {
            dots = router.approach(from: a, to: next.coordinate, placeEle: ele(next), allowUnmarked: allow)
            var prevDirect: Bool?
            if let first = dots.first, Router.metres(first.snap.coordinate, a.coordinate) < 30 {
                prevDirect = first.direct          // turn off right at your point
                dots.removeFirst()
            }
            return (dots.map(dot), prevDirect)
        } else if prev.free, prev.poiID != nil, !next.free, let b = router.snap(next.coordinate, radius: 60) {
            dots = router.departure(from: prev.coordinate, placeEle: ele(prev), to: b, allowUnmarked: allow)
            if let lastDot = dots.last, Router.metres(lastDot.snap.coordinate, b.coordinate) < 30 { dots.removeLast() }
            return (dots.map(dot), nil)
        }
        return ([], nil)
    }

    private func dot(_ d: Router.Dot) -> RoutePoint {
        RoutePoint(lat: d.snap.coordinate.latitude, lon: d.snap.coordinate.longitude, shape: true, direct: d.direct)
    }

    /// Answer to "between or at the end?"
    func resolvePending(between: Bool) {
        guard let pending = pendingPoint else { return }
        pendingPoint = nil
        commit(pending.point, at: between ? pending.leg + 1 : (plan?.points.count ?? 0), note: pending.note)
    }

    private func commit(_ point: RoutePoint, at index: Int, note: String?) {
        var p = plan ?? RoutePlan()
        let i = min(max(index, 0), p.points.count)
        var adding = [point]
        var note = note
        p.history.append(p.points)
        if i == p.points.count, let prev = p.points.last {
            let t = trailDots(after: prev, before: point)
            if let d = t.prevDirect { p.points[p.points.count - 1].direct = d }
            if !t.dots.isEmpty {
                adding = t.dots + [point]               // the turn-off is a point you can see and move
                note = point.free ? String(localized: "odbočka z cesty je tečka – přetáhni ji, kam chceš") : String(localized: "návrat na cestu je tečka – přetáhni ji, kam chceš")
            }
        }
        p.points.insert(contentsOf: adding, at: i)
        p.dirty = true
        plan = p
        if point.shape { return }                       // drawing: no message for every dot
        let name = point.name.map { ": \($0)" } ?? ""
        let at = i + adding.count - 1
        let num = mainNumber(at) ?? at + 1
        var text = at < p.points.count - 1 ? String(localized: "Bod \(num) vložen mezi body\(name)") : String(localized: "Bod \(num) přidán\(name)")
        if let note { text += " – " + note }
        show(toast: text)
    }

    /// Leg k whose stretch the spot lies beside: it projects inside the straight line between the
    /// two points and is not further from the route than a third of that distance.
    private func legBetween(_ c: CLLocationCoordinate2D, in r: RouteResult, points: [RoutePoint]) -> Int? {
        let ky = 111_195.0, kx = 111_195.0 * cos(49.2 * .pi / 180)
        func xy(_ q: CLLocationCoordinate2D) -> (Double, Double) { (q.longitude * kx, q.latitude * ky) }
        var best: (Int, Double)?
        for k in 0..<min(r.outboundLegs, points.count - 1, r.anchors.count - 1) {
            let a = xy(r.anchors[k]), b = xy(r.anchors[k + 1]), p = xy(c)
            let dx = b.0 - a.0, dy = b.1 - a.1, len2 = dx * dx + dy * dy
            guard len2 > 900 else { continue }                                  // points < 30 m apart
            let t = ((p.0 - a.0) * dx + (p.1 - a.1) * dy) / len2
            guard t > 0.05, t < 0.95 else { continue }
            var d = abs((p.0 - a.0) * dy - (p.1 - a.1) * dx) / len2.squareRoot()   // to the straight line
            let line = r.legs[k].coordinates
            for j in 1..<max(line.count, 1) { d = min(d, Router.distance(c, line[j - 1], line[j])) }
            guard d <= 0.35 * len2.squareRoot() else { continue }
            // just past the last point: clearly the next point, no question
            if k == points.count - 2, Router.metres(c, r.anchors[k + 1]) < 0.3 * len2.squareRoot() { continue }
            if best == nil || d < best!.1 { best = (k, d) }
        }
        return best?.0
    }

    /// Number shown for point i – or of the nearest numbered point before / after it.
    private func label(around i: Int, forward: Bool) -> String {
        guard let pts = plan?.points else { return "\(i + 1)" }
        var j = i
        while pts.indices.contains(j) {
            if let n = mainNumber(j) { return "\(n)" }
            j += forward ? 1 : -1
        }
        return "\(i + 1)"
    }

    private func numberedCount(_ pts: [RoutePoint]) -> Int {
        pts.indices.filter { !pts[$0].shape || $0 == 0 || $0 == pts.count - 1 }.count
    }

    /// Number of a main point. Shape dots are not numbered – except the start and the end,
    /// which are always shown as numbered points.
    func mainNumber(_ index: Int) -> Int? {
        guard let pts = plan?.points, pts.indices.contains(index) else { return nil }
        func numbered(_ i: Int) -> Bool { !pts[i].shape || i == 0 || i == pts.count - 1 }
        guard numbered(index) else { return nil }
        return (0...index).filter(numbered).count
    }

    private func edit(_ change: (inout RoutePlan) -> Void) {
        guard var p = plan else { return }
        p.history.append(p.points)
        if p.history.count > 100 { p.history.removeFirst() }
        change(&p)
        p.dirty = true
        plan = p
    }

    func removePoint(_ id: UUID) {
        edit { p in
            p.points.removeAll { $0.id == id }
            if p.selected == id { p.selected = nil }
        }
    }

    func movePoints(from: IndexSet, to: Int) { edit { $0.points.move(fromOffsets: from, toOffset: to) } }

    /// Reorder in the list of numbered points: the point goes right before `before` (nil = to the end);
    /// the small dots stay where they are.
    func moveStop(_ id: UUID, before: UUID?) {
        guard id != before else { return }
        edit { p in
            guard let from = p.points.firstIndex(where: { $0.id == id }) else { return }
            let point = p.points.remove(at: from)
            let to = before.flatMap { b in p.points.firstIndex { $0.id == b } } ?? p.points.count
            p.points.insert(point, at: to)
        }
    }

    /// Trim the route: drop every point before / after the given one.
    func trim(before id: UUID) { edit { p in if let i = p.points.firstIndex(where: { $0.id == id }) { p.points.removeFirst(i) } } }
    func trim(after id: UUID) { edit { p in if let i = p.points.firstIndex(where: { $0.id == id }) { p.points.removeLast(p.points.count - i - 1) } } }

    /// Shape point (small dot) ⇄ main numbered point.
    func toggleShape(_ id: UUID) {
        edit { p in
            if let i = p.points.firstIndex(where: { $0.id == id }) {
                p.points[i].shape.toggle()
                if p.points[i].shape { p.points[i].free = true }
            }
        }
    }

    func setOutAndBack(_ on: Bool) {
        guard var p = plan else { return }
        p.outAndBack = on
        p.dirty = true
        plan = p
        show(toast: on ? String(localized: "Tam i zpět stejnou cestou") : String(localized: "Jen tam"))
    }

    /// Leg k (point k → k + 1): straight line instead of following trails, or back on trails.
    func setDirect(leg k: Int, _ on: Bool) {
        edit { p in if p.points.indices.contains(k) { p.points[k].direct = on } }
    }

    /// The selected point once more at the end (e.g. back to the car the way you want).
    func addCopyAtEnd(_ id: UUID) {
        guard let src = plan?.points.first(where: { $0.id == id }) else { return }
        edit { p in
            var copy = src
            copy.id = UUID()
            copy.shape = false
            copy.direct = false
            p.points.append(copy)
            p.selected = nil
        }
        show(toast: String(localized: "Bod \(mainNumber((plan?.points.count ?? 1) - 1) ?? 0): zpět sem"))
    }

    /// Point on a trail ⇄ off-trail point.
    func setFree(_ id: UUID, _ free: Bool) {
        guard let router, let i = plan?.points.firstIndex(where: { $0.id == id }), let pt = plan?.points[i] else { return }
        if free {
            edit { p in p.points[i].free = true }
        } else if let snap = router.snap(pt.coordinate, radius: 300, preferMain: 100) {
            edit { p in
                p.points[i].free = false
                p.points[i].shape = false
                p.points[i].lat = snap.coordinate.latitude
                p.points[i].lon = snap.coordinate.longitude
            }
        } else {
            show(toast: String(localized: "V okolí 300 m není žádná cestička."))
        }
    }

    func reversePlan() { edit { $0.points.reverse() } }

    /// Back to the start: the first point once more at the end.
    func returnToStart() {
        edit { p in
            guard let first = p.points.first, p.points.count >= 2 else { return }
            var copy = first
            copy.id = UUID()
            p.points.append(copy)
        }
    }

    func setAllowUnmarked(_ on: Bool) {
        guard var p = plan else { return }
        p.allowUnmarked = on
        p.dirty = true
        plan = p
    }

    func undoPlan() {
        guard var p = plan, let last = p.history.popLast() else { return }
        p.points = last
        p.selected = nil
        plan = p
    }

    func closePlan() {
        plan = nil
    }

    func savePlan(name: String) {
        guard var p = plan else { return }
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? defaultName(p.points) : name
        if let id = p.routeID, let route = routes.first(where: { $0.uuid == id }) {
            route.name = title
            route.points = p.points
            route.allowUnmarked = p.allowUnmarked
            route.outAndBack = p.outAndBack
            route.updatedAt = Date()
            route.needsUpload = true
        } else {
            let route = PlannedRoute(name: title, points: p.points, allowUnmarked: p.allowUnmarked)
            route.outAndBack = p.outAndBack
            context.insert(route)
            p.routeID = route.uuid
        }
        try? context.save()
        account.scheduleSync()
        p.name = title
        p.dirty = false
        plan = p
        refresh()
        show(toast: String(localized: "Trasa uložena"))
    }

    func defaultName(_ points: [RoutePoint]) -> String {
        let names = points.compactMap(\.name)
        guard let first = names.first else { return String(localized: "Trasa") }
        if let last = names.last, last != first { return "\(first) – \(last)" }
        if names.count > 1, let top = names.dropFirst().first(where: { $0 != first }) { return "\(first) – \(top)" }
        return first
    }

    func open(_ route: PlannedRoute) {
        selection = nil
        plan = RoutePlan(routeID: route.uuid, name: route.name, points: route.points, allowUnmarked: route.allowUnmarked,
                         outAndBack: route.outAndBack)
        selectedTab = .map
        focusOnPlan()
    }

    func focusOnPlan() {
        guard let r = routeResult else { return }
        let coords = r.lines.flatMap(\.coordinates) + r.snaps.compactMap { $0?.coordinate }
        if !coords.isEmpty { focus = FocusRequest(coordinates: coords, zoom: nil) }
    }

    func delete(_ route: PlannedRoute) {
        if plan?.routeID == route.uuid { plan?.routeID = nil }
        account.noteDeleted(route.uuid)
        context.delete(route)
        try? context.save()
        account.scheduleSync()
        refresh()
    }

    func result(for route: PlannedRoute) -> RouteResult? {
        router?.route(route.points, allowUnmarked: route.allowUnmarked, outAndBack: route.outAndBack)
    }

    private func recomputeRoute() {
        if let plan, let router, !plan.points.isEmpty {
            routeResult = router.route(plan.points, allowUnmarked: plan.allowUnmarked, outAndBack: plan.outAndBack)
        } else {
            routeResult = nil
        }
        refreshOverlay()
    }

    private func refreshOverlay() {
        var o = RouteOverlay(version: routeOverlay.version + 1)
        if let plan {
            o.lines = routeResult?.lines ?? []
            o.points = plan.points.enumerated().map { i, p in
                let anchor = (routeResult?.anchors.indices.contains(i) ?? false) ? routeResult?.anchors[i] : nil
                var c = anchor ?? p.coordinate
                if let d = dragPreview, d.id == p.id { c = d.coordinate }
                let n = mainNumber(i)
                return RouteOverlay.Point(id: p.id, coordinate: c, number: n ?? 0, selected: plan.selected == p.id, shape: n == nil)
            }
            if let r = routeResult { o.legs = r.legs.prefix(r.outboundLegs).map(\.coordinates) }
            o.selectedLeg = plan.selectedLeg
            if let d = dragPreview, let i = plan.points.firstIndex(where: { $0.id == d.id }) {
                for j in [i - 1, i + 1] where o.points.indices.contains(j) {
                    o.preview.append(RouteLine(coordinates: [o.points[j].coordinate, d.coordinate], marked: false, gap: true))
                }
            }
        }
        routeOverlay = o
    }
}

// MARK: - Formatting

extension Double {
    /// "1 240 m" – grouped like the rest of the app's numbers (a plain "\(Int) m" in a String is not)
    var metresText: String { "\(Int(rounded()).formatted()) m" }

    var distanceText: String {
        if self < 1000 { return "\(Int(self.rounded())) m" }
        let km = self / 1000
        return km.formatted(.number.precision(.fractionLength(km < 100 ? 1 : 0))) + " km"
    }
}

extension Int {
    var metersText: String { "\(self.formatted(.number.grouping(.automatic))) m" }
}
