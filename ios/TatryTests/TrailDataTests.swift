import Testing
import SwiftUI
import SwiftData
import CoreLocation
import UniformTypeIdentifiers
@testable import Tatry

struct TrailDataTests {
    private func seg(_ id: String, _ a: Int64, _ b: Int64, len: Double = 100, kind: TrailKind = .marked) -> TrailSegment {
        TrailSegment(id: id, kind: kind, colors: ["red"], sac: 0, visibility: 0, length: len, ascent: 10, descent: 0,
                     eleMin: nil, eleMax: nil, profile: [], fromNode: a, toNode: b, fromName: nil, toName: nil,
                     wayName: nil, routes: [], country: "SK",
                     coordinates: [CLLocationCoordinate2D(latitude: 49, longitude: 20), CLLocationCoordinate2D(latitude: 49.001, longitude: 20)])
    }

    @Test func shortestConnectionPicksShorterBranch() {
        // 1 -a- 2 -b- 3 -c- 4      and a long detour 2 -long- 4
        let data = TrailData(segments: [
            seg("a", 1, 2), seg("b", 2, 3), seg("c", 3, 4), seg("long", 2, 4, len: 1000), seg("target", 4, 5),
        ], pois: [], meta: nil)
        let path = data.connection(from: [1, 2], to: data.segmentByID["target"]!)
        #expect(path == ["b", "c"])
    }

    @Test func adjacentSegmentNeedsNoConnection() {
        let data = TrailData(segments: [seg("a", 1, 2), seg("b", 2, 3)], pois: [], meta: nil)
        #expect(data.connection(from: [1, 2], to: data.segmentByID["b"]!) == [])
    }

    @Test func disconnectedReturnsNil() {
        let data = TrailData(segments: [seg("a", 1, 2), seg("b", 7, 8)], pois: [], meta: nil)
        #expect(data.connection(from: [1, 2], to: data.segmentByID["b"]!) == nil)
    }

    // MARK: Route planner

    private func line(_ id: String, _ a: Int64, _ b: Int64, _ from: (Double, Double), _ to: (Double, Double),
                      kind: TrailKind, len: Double, up: Int = 0, down: Int = 0) -> TrailSegment {
        TrailSegment(id: id, kind: kind, colors: kind == .marked ? ["red"] : [], sac: 0, visibility: 0, length: len, ascent: up, descent: down,
                     eleMin: nil, eleMax: nil, profile: [], fromNode: a, toNode: b, fromName: nil, toName: nil,
                     wayName: nil, routes: [], country: "SK",
                     coordinates: [CLLocationCoordinate2D(latitude: from.0, longitude: from.1), CLLocationCoordinate2D(latitude: to.0, longitude: to.1)])
    }

    private func pt(_ lat: Double, _ lon: Double) -> RoutePoint { RoutePoint(lat: lat, lon: lon) }

    @Test func routeCountsClimbInWalkingDirection() {
        // a: 1→2 climbs 100 m; b is stored 3→2 (descends 200 m towards 2), walked 2→3 = climb 200 m
        let data = TrailData(segments: [
            line("a", 1, 2, (49.0, 20.0), (49.01, 20.0), kind: .marked, len: 1000, up: 100),
            line("b", 3, 2, (49.02, 20.0), (49.01, 20.0), kind: .marked, len: 1000, down: 200),
        ], pois: [], meta: nil)
        let r = Router(data: data).route([pt(49.0, 20.0), pt(49.02, 20.0)], allowUnmarked: false)
        #expect(r.unconnectedLegs.isEmpty)
        #expect(abs(r.stats.ascent - 300) < 0.5)
        #expect(r.stats.descent < 0.5)
        #expect(abs(r.stats.length - 2000) < 1)
        // DIN 33466: 2 km = 0.5 h, 300 m up = 1 h → 1 h + 0.25 h
        #expect(abs(r.stats.hours - 1.25) < 0.01)
    }

    /// Marked detour 1–4–3 vs. a shorter unmarked path 1–3.
    private func detourData() -> TrailData {
        TrailData(segments: [
            line("u", 1, 3, (49.0, 20.0), (49.0, 20.02), kind: .unmarked, len: 1460),
            line("m1", 1, 4, (49.0, 20.0), (49.01, 20.01), kind: .marked, len: 1300),
            line("m2", 4, 3, (49.01, 20.01), (49.0, 20.02), kind: .marked, len: 1300),
        ], pois: [], meta: nil)
    }

    @Test func plannerKeepsToMarkedTrails() {
        let router = Router(data: detourData())
        let marked = router.route([pt(49.0, 20.0), pt(49.0, 20.02)], allowUnmarked: false)
        #expect(Set(marked.segmentIDs) == ["m1", "m2"])
        #expect(marked.offMarkedMetres < 1)
        let any = router.route([pt(49.0, 20.0), pt(49.0, 20.02)], allowUnmarked: true)
        #expect(any.segmentIDs == ["u"])
    }

    @Test func outAndBackUsesTheSameWay() {
        let router = Router(data: detourData())
        let one = router.route([pt(49.0, 20.0), pt(49.0, 20.02)], allowUnmarked: false)
        let both = router.route([pt(49.0, 20.0), pt(49.0, 20.02)], allowUnmarked: false, outAndBack: true)
        #expect(abs(both.stats.length - 2 * one.stats.length) < 0.5)
        #expect(abs(both.stats.ascent - both.stats.descent) < 0.5)
        #expect(both.segmentIDs == one.segmentIDs)          // back on the very same trails
        #expect(both.legs.count == 2 && both.outboundLegs == 1)
        #expect(both.markerPoints == [0, 1, 0])
        #expect(abs((both.pointDistances.last ?? 0) - both.stats.length) < 0.5)
    }

    @MainActor @Test func pressNextToASummitDoesNotJumpOntoItWhenZoomedIn() async throws {
        let container = try ModelContainer(for: Hike.self, PlannedRoute.self, PeakVisit.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(context: container.mainContext)
        await model.load()
        let peak = try #require(model.data?.pois.first { $0.name == "Capie veže" && $0.type == .peak })
        let press = CLLocationCoordinate2D(latitude: peak.coordinate.latitude + 30 / 111_195, longitude: peak.coordinate.longitude)
        // zoomed in (~0.15 m per screen point): 30 m are ~2 cm on the screen → a point right there
        model.startPlan()
        model.handleLongPress(at: press, metresPerPoint: 0.15)
        let p1 = try #require(model.plan?.points.last)
        #expect(p1.poiID == nil)
        #expect(Router.metres(p1.coordinate, press) < 1)
        // zoomed out (~5 m per point): 30 m are a few points → it is the summit
        model.startPlan()
        model.handleLongPress(at: press, metresPerPoint: 5)
        #expect(model.plan?.points.last?.poiID == peak.id)
    }

    @Test func searchIgnoresCaseAccentsSpacesAndPunctuation() throws {
        let data = try TrailData.loadFromBundle()
        for q in ["krcmarovzlab", "Krčmárov žľab", "KRCMAROV-ZLAB", "krčmárov  žľab", "krcmarov.zlab"] {
            #expect(data.search(q).contains { $0.name == "Krčmárov žľab" && $0.type == .gully }, "\(q)")
        }
        #expect(data.search("mlynickadolina").first?.name == "Mlynická dolina")
        #expect(data.search("strbskepleso").contains { $0.name == "Štrbské pleso" && $0.type == .lake })
        #expect(data.search("swinica").contains { $0.type == .peak })      // Polish ś, without accents
        #expect(data.search("zabikon").contains { $0.type == .peak })      // Žabí kôň
        #expect(data.pois(of: .valley).count > 200)
        #expect(data.search("").isEmpty && data.search(" - ").isEmpty)
    }

    @MainActor @Test func placeBetweenTwoPointsAsksWhereItBelongs() async throws {
        let container = try ModelContainer(for: Hike.self, PlannedRoute.self, PeakVisit.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(context: container.mainContext)
        await model.load()
        let data = try #require(model.data)
        let a = try #require(data.pois.first { $0.name == "Štrbské pleso" && $0.type == .lake })
        let b = try #require(data.pois.first { $0.name == "Popradské pleso" && $0.type == .lake })
        model.startPlan()
        model.addPoint(poi: a)
        model.addPoint(poi: b)
        let r = try #require(model.routeResult)
        // a spot beside the middle of the route (not on its line)
        let mid = CLLocationCoordinate2D(latitude: (r.anchors[0].latitude + r.anchors[1].latitude) / 2 + 0.002,
                                         longitude: (r.anchors[0].longitude + r.anchors[1].longitude) / 2 - 0.004)
        let place = RoutePoint(lat: mid.latitude, lon: mid.longitude, poiID: "x-test", name: "Mezi")
        model.addPointForTest(place, near: mid)
        let pending = try #require(model.pendingPoint)
        #expect(pending.leg == 0 && pending.between == ("1", "2") && pending.endNumber == 3)
        model.resolvePending(between: true)
        #expect(model.plan?.points.count == 3 && model.plan?.points[1].name == "Mezi")
        // far beyond the end: simply the next point, no question
        let far = CLLocationCoordinate2D(latitude: b.coordinate.latitude + 0.03, longitude: b.coordinate.longitude + 0.03)
        model.addPointForTest(RoutePoint(lat: far.latitude, lon: far.longitude, name: "Dál"), near: far)
        #expect(model.pendingPoint == nil)
        #expect(model.plan?.points.last?.name == "Dál")
        // holding a finger on the trail already walked: a new point at the end (the way back), no question
        let line = try #require(model.routeResult?.legs.first?.coordinates)
        let onTrail = line[line.count / 2]
        let before = model.plan?.points.count ?? 0
        model.handleLongPress(at: onTrail, metresPerPoint: 1)
        #expect(model.pendingPoint == nil)
        #expect(model.plan?.points.count == before + 1)
        #expect(Router.metres(try #require(model.plan?.points.last).coordinate, onTrail) < 15)
    }

    @Test func placeOffTrailIsAStraightLineAndTheTurnOffIsProposed() {
        let base = detourData()
        let summit = POI(id: "peak", type: .peak, name: "Vrchol", names: [:], ele: 1900, eleEstimated: false,
                         coordinate: CLLocationCoordinate2D(latitude: 49.012, longitude: 20.01), trailDistance: 220, node: nil,
                         sources: [], wikidata: nil, wikipedia: nil, image: nil, country: "SK")
        let router = Router(data: TrailData(segments: base.segments, pois: [summit], meta: nil))
        // the router itself hides nothing: an off-trail place is joined by a straight line
        let peak = RoutePoint(lat: summit.coordinate.latitude, lon: summit.coordinate.longitude, poiID: summit.id, name: summit.name)
        let r = router.route([pt(49.0, 20.0), peak], allowUnmarked: false)
        #expect(r.segmentIDs.isEmpty && r.lines.contains { $0.free })
        #expect(r.anchors.last?.latitude == summit.coordinate.latitude)
        // where to leave the trail is proposed as a visible dot: at the trail spot below the summit
        let start = router.snap(CLLocationCoordinate2D(latitude: 49.0, longitude: 20.0), radius: 50)!
        let dots = router.approach(from: start, to: summit.coordinate, placeEle: 1900, allowUnmarked: false)
        #expect(dots.count == 1)
        #expect(Router.metres(dots[0].snap.coordinate, CLLocationCoordinate2D(latitude: 49.01, longitude: 20.01)) < 60)
    }

    @MainActor @Test func offTrailPlacesGetVisibleTurnOffs() async throws {
        let container = try ModelContainer(for: Hike.self, PlannedRoute.self, PeakVisit.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(context: container.mainContext)
        await model.load()
        let data = try #require(model.data)
        func poi(_ name: String, _ type: POIType) throws -> POI { try #require(data.pois.first { $0.name == name && $0.type == type }) }

        // Štrbské pleso → Zadná Bašta (no trail) → Capie veže (110 m further on the ridge)
        model.startPlan()
        model.addPoint(poi: try poi("Štrbské pleso", .lake))
        model.addPoint(poi: try poi("Zadná Bašta", .peak))
        model.addPoint(poi: try poi("Capie veže", .peak))
        let r = try #require(model.routeResult)
        #expect(r.unconnectedLegs.isEmpty)
        #expect((r.legs.last?.stats.length ?? 0) < 300)                       // straight along the ridge
        #expect(model.plan!.points.filter { $0.shape }.count >= 1)              // the turn-off is a visible dot

        // Ostrý štít: the path below it is not joined to the trail in the map data (45 m gap) –
        // the route joins it at its real end, follows it and goes straight from its top
        let pathEnd = CLLocationCoordinate2D(latitude: 49.186444, longitude: 20.178961)
        let router = try #require(model.router)
        let onMarked = try #require(router.snap(pathEnd, radius: 100, preferMain: 100))   // the marked trail next to it
        #expect(onMarked.distance > 20)
        model.startPlan()
        model.handleLongPress(at: onMarked.coordinate, metresPerPoint: 1)
        model.addPoint(poi: try poi("Ostrý štít", .peak))
        let r2 = try #require(model.routeResult)
        #expect(r2.unconnectedLegs.isEmpty)
        let detached = try #require(data.segments.first { $0.fromNode == 13340842975 })
        #expect(r2.segmentIDs.contains(detached.id), "\(r2.segmentIDs.compactMap { data.segmentByID[$0]?.title })")
    }

    @MainActor @Test func profileChartSpansTheWholeRoute() async throws {
        let data = try TrailData.loadFromBundle()
        let router = Router(data: data, dem: DEMGrid.loadFromBundle())
        func place(_ name: String) throws -> RoutePoint {
            let p = try #require(data.pois.first { $0.name == name })
            return RoutePoint(lat: p.coordinate.latitude, lon: p.coordinate.longitude, poiID: p.id, name: p.name)
        }
        let r = router.route([try place("Lomnická vyhliadka"), try place("Téryho chata"), try place("Ľadový štít")], allowUnmarked: false)
        #expect(abs((r.pointDistances.last ?? 0) - r.stats.length) < 1)
        #expect((r.profile.first?.distance ?? 1) < 1 && abs((r.profile.last?.distance ?? 0) - r.stats.length) < 30)
        // rendered for a visual check (tmp/chart.png in the test host's container)
        let view = RouteProfileChart(result: r).frame(width: 360, height: 170).padding().background(.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        if let png = renderer.uiImage?.pngData() {
            try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("chart.png"))   // tmp/chart.png
        }
    }

    @Test func profileViewportZoomsPansAndStretches() {
        var vp = ChartViewport(totalKm: 10, y: 1000...2000)
        // pinch ×4 around km 6: km 6 stays under the fingers
        vp.zoomX(scale: 4, anchor: 6, from: vp.x)
        #expect(abs((vp.x.upperBound - vp.x.lowerBound) - 2.5) < 1e-9)
        #expect(abs((6 - vp.x.lowerBound) / 2.5 - 0.6) < 1e-9)
        // dragging can't move past the end of the route
        vp.panX(by: 100, from: vp.x)
        #expect(vp.x.upperBound == 10 && abs(vp.x.lowerBound - 7.5) < 1e-9)
        vp.panX(by: -100, from: vp.x)
        #expect(vp.x.lowerBound == 0)
        // not more zoomed out than the whole route, not more in than 150 m
        vp.zoomX(scale: 0.01, anchor: 1, from: vp.x)
        #expect(vp.x == vp.totalX)
        vp.zoomX(scale: 1000, anchor: 5, from: vp.x)
        #expect(abs((vp.x.upperBound - vp.x.lowerBound) - ChartViewport.minSpanX) < 1e-9)
        // stretching the height turns the automatic height off
        vp.scaleY(by: 0.5, from: vp.y, limit: 1000...2000)
        #expect(vp.y == 1250...1750 && !vp.autoY)
    }

    @MainActor @Test func phoneNumbersAreSplitIntoNumberAndPurpose() async throws {
        let p = Contacts.Phone(dial: "+421910125756", label: "+421 910 125 756 – rezervace (14–20 h)")
        #expect(p.number == "+421 910 125 756")
        #expect(p.detail == String(localized: "rezervace") + " · 14–20 h")   // purpose in the app's language
        let plain = Contacts.Phone(dial: "+48182077609", label: "+48 18 20 77 609")
        #expect(plain.number == "+48 18 20 77 609" && plain.detail == nil)
        let hours = Contacts.Phone(dial: "+421911765069", label: "+421 911 765 069 (8–18 h)")
        #expect(hours.detail == "8–18 h")
        #expect(Contacts.shared.huts.allSatisfy { $0.phones.allSatisfy { $0.number.filter(\.isNumber).count >= 3 } })
        // rendered for a visual check (tmp/help.png)
        let container = try ModelContainer(for: Hike.self, PlannedRoute.self, PeakVisit.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(context: container.mainContext)
        await model.load()
        let hut = try #require(Contacts.shared.huts.first { $0.name.contains("Červenec") })
        let view = VStack(spacing: 20) {
            EmergencyCard(item: Contacts.shared.emergency[1])
            HutContactRow(hut: hut, distance: 12_400)
        }
        .padding(20).frame(width: 390).background(.white).environment(model)
        let r = ImageRenderer(content: view)
        r.scale = 3
        if let png = r.uiImage?.pngData() { try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("help.png")) }
    }

    @Test func appIsTranslatedToSlovakAndPolish() throws {
        func bundle(_ lang: String) throws -> Bundle {
            try #require(Bundle.main.path(forResource: lang, ofType: "lproj").flatMap(Bundle.init(path:)))
        }
        let sk = try bundle("sk"), pl = try bundle("pl")
        #expect(sk.localizedString(forKey: "Uložit", value: nil, table: nil) == "Uložiť")
        #expect(pl.localizedString(forKey: "Uložit", value: nil, table: nil) == "Zapisz")
        #expect(pl.localizedString(forKey: "Vrchol", value: nil, table: nil) == "Szczyt")
        #expect(sk.localizedString(forKey: "Tísňová volání", value: nil, table: nil) == "Tiesňové volania")
        // Polish plural forms: 1 punkt, 3 punkty, 5 punktów, 22 punkty
        let f = pl.localizedString(forKey: "%lld bodů", value: nil, table: nil)
        let polish = Locale(identifier: "pl")
        #expect(String(format: f, locale: polish, 1) == "1 punkt")
        #expect(String(format: f, locale: polish, 3) == "3 punkty")
        #expect(String(format: f, locale: polish, 5) == "5 punktów")
        #expect(String(format: f, locale: polish, 22) == "22 punkty")
    }

    @Test func placesHaveSlovakAndPolishNamesOnly() throws {
        let data = try TrailData.loadFromBundle()
        func peak(_ n: String) throws -> POI { try #require(data.pois.first { $0.name == n && $0.type == .peak }) }
        #expect(try peak("Lomnický štít").alternativeNames == ["Łomnica"])
        #expect(try peak("Kriváň").alternativeNames == ["Krywań"])
        #expect(try peak("Gerlachovský štít").alternativeNames == ["Gerlach"])
        // no Hungarian / German / English / Czech names anywhere
        #expect(data.pois.allSatisfy { Set($0.names.keys).isSubset(of: ["sk", "pl", "alt_name", "old_name", "loc_name"]) })
        #expect(!data.pois.contains { p in (p.alternativeNames + [p.name]).contains { $0.contains("csúcs") || $0.contains("Spitze") } })
        // a border summit carries both names equally, the app's language first
        let swinica = try #require(data.pois.first { $0.border && ($0.name == "Świnica" || $0.name == "Svinica") })
        #expect(swinica.displayName == "Svinica / Świnica" || swinica.displayName == "Świnica / Svinica")
        #expect(swinica.alternativeNames.isEmpty)
        // search still finds a place by its other name
        #expect(data.search("lomnica").contains { $0.name == "Lomnický štít" })
    }

    @Test func legCanBeAStraightShortcut() {
        let router = Router(data: detourData())
        var a = pt(49.0, 20.0)
        a.direct = true
        let r = router.route([a, pt(49.01, 20.01)], allowUnmarked: false)
        #expect(r.lines.contains { $0.free })
        #expect(r.segmentIDs.isEmpty)
        #expect(abs(r.stats.length - Router.metres(a.coordinate, CLLocationCoordinate2D(latitude: 49.01, longitude: 20.01))) < 1)
    }

    @Test func plannerStaysOnUnmarkedPathBetweenItsPoints() {
        let router = Router(data: detourData())
        // both points on the unmarked path → stay on it
        let r = router.route([pt(49.0, 20.005), pt(49.0, 20.015)], allowUnmarked: false)
        #expect(r.segmentIDs == ["u"])
        #expect(abs(r.stats.length - 730) < 15)
        // from the junction to a point on the unmarked path → straight along it, not around
        let r2 = router.route([pt(49.0, 20.0), pt(49.0, 20.008)], allowUnmarked: false)
        #expect(r2.segmentIDs == ["u"])
    }

    @Test func plannerRealRoutes() throws {
        let data = try TrailData.loadFromBundle()
        let router = Router(data: data)
        func place(_ name: String) throws -> RoutePoint {
            let p = try #require(data.pois.first { $0.name == name && $0.type != .guidepost })
            return RoutePoint(lat: p.coordinate.latitude, lon: p.coordinate.longitude, poiID: p.id, name: p.name)
        }
        // Popradské pleso (~1500 m) → Rysy (2503 m)
        let rysy = router.route([try place("Popradské pleso"), try place("Rysy")], allowUnmarked: false)
        #expect(rysy.unconnectedLegs.isEmpty)
        #expect(rysy.stats.length > 3000 && rysy.stats.length < 9000)
        #expect(rysy.stats.ascent > 800 && rysy.stats.ascent < 1400)
        #expect(rysy.offMarkedMetres < 300)
        #expect(rysy.stats.hours > 2.5 && rysy.stats.hours < 5.5)
        #expect(rysy.profile.count > 20)
        // Štrbské pleso (lake) → Popradské pleso on the magistrála: ~5 km, ~250 m up.
        // Signposts say 1:10–1:30; DIN 33466 is more conservative
        let mag = router.route([try place("Štrbské pleso"), try place("Popradské pleso")], allowUnmarked: false)
        #expect(mag.unconnectedLegs.isEmpty)
        #expect(mag.stats.hours > 0.9 && mag.stats.hours < 2.1, "\(Int(mag.stats.length)) m ↑\(Int(mag.stats.ascent)) ↓\(Int(mag.stats.descent)) \(mag.stats.hours) h ele \(Int(mag.eleMin ?? 0))–\(Int(mag.eleMax ?? 0)) \(mag.metresByKind.map { "\($0.key.rawValue)=\(Int($0.value))" }) \(mag.snaps.map { $0.map { data.segments[$0.segment].title } ?? "-" })")
        #expect(mag.offMarkedMetres < 300, "\(mag.metresByKind)")
    }

    @Test func seasonalClosureParsingAndActivity() throws {
        let c = try #require(SeasonalClosure("Nov 01-May 31"))
        let cal = Calendar(identifier: .gregorian)
        func d(_ m: Int, _ day: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: day))! }
        #expect(c.isActive(on: d(11, 11)))
        #expect(c.isActive(on: d(1, 15)))
        #expect(c.isActive(on: d(5, 31)))
        #expect(!c.isActive(on: d(6, 1)))
        #expect(!c.isActive(on: d(8, 20)))
        #expect(c.text == "1. 11. – 31. 5.")
        let short = try #require(SeasonalClosure("Dec 15-Apr 30"))
        #expect(!short.isActive(on: d(12, 1)))
        #expect(short.isActive(on: d(12, 20)))
        #expect(SeasonalClosure("snow") == nil)
    }

    @Test func bundledDataHasTrailAidsAndWater() throws {
        let data = try TrailData.loadFromBundle()
        #expect(data.segments.filter(\.aid).count > 50)
        #expect(data.segments.contains { $0.cairns })
        #expect(data.pois(of: .spring).count > 100)
        // in November the TANAP winter closure is active
        let nov = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 11))!
        #expect(data.activeClosures(on: nov).contains("Nov 01-May 31"))
    }

    @Test func segmentIDMigrationKeepsHikesValid() {
        let data = TrailData(segments: [seg("a", 1, 2), seg("b1", 2, 3), seg("b2", 3, 4)], pois: [], meta: nil,
                             idMap: ["b": ["b1", "b2"], "gone": []])
        #expect(data.migrate(["a", "b", "gone", "b1"]) == ["a", "b1", "b2"])
    }

    @Test func ladovyStitHasPathToSummit() throws {
        let data = try TrailData.loadFromBundle()
        let peak = try #require(data.pois.first { $0.name == "Ľadový štít" && $0.type == .peak })
        #expect((peak.trailDistance ?? 999) < 30)
    }

    @Test func bundledDataLoadsAndContainsKeyPeaks() throws {
        let data = try TrailData.loadFromBundle()
        #expect(data.segments.count > 4000)
        #expect(data.pois(of: .peak).count > 600)
        let gerlach = data.search("gerlach").first
        #expect(gerlach?.type == .peak)
        #expect((gerlach?.ele ?? 0) > 2600)
        #expect(data.search("rysy").contains { $0.type == .peak })
        // Polish name search without diacritics
        #expect(data.search("swinica").contains { $0.type == .peak })
    }

    @Test func mapShowsOnlyTheTatras() throws {
        let outline = TatryOutline.shared
        #expect(!outline.isEmpty)
        // mountains and trailheads at the edge are inside, the towns around are not
        for (lat, lon) in [(49.1795, 20.0881), (49.2093, 19.7432), (49.1194, 20.0617), (49.2710, 20.2620), (49.2700, 19.9800)] {
            #expect(outline.contains(CLLocationCoordinate2D(latitude: lat, longitude: lon)), "\(lat), \(lon)")
        }
        for (lat, lon) in [(49.2970, 19.9500), (49.0560, 20.2970), (49.0830, 19.6160)] {   // Zakopane, Poprad, Liptovský Hrádok
            #expect(!outline.contains(CLLocationCoordinate2D(latitude: lat, longitude: lon)), "\(lat), \(lon)")
        }
        // nothing in the data lies outside
        let data = try TrailData.loadFromBundle()
        #expect(data.pois.allSatisfy { outline.distance(to: $0.coordinate) < 50 })
        // camera: the centre stays in the bounding box of the Tatras (smooth gliding along its edges)
        let poprad = CLLocationCoordinate2D(latitude: 49.0560, longitude: 20.2970)
        let back = try #require(outline.clamp(poprad))
        let b = outline.bounds
        #expect(back.latitude == b.south && back.longitude == poprad.longitude)
        #expect(outline.clamp(CLLocationCoordinate2D(latitude: 49.1795, longitude: 20.0881)) == nil)   // Rysy: inside
    }

    // MARK: Off-trail lines, roads, GPX

    @Test func terrainModelLoadsWithRealisticHeights() throws {
        let dem = try #require(DEMGrid.loadFromBundle())
        let pp = try #require(dem.elevation(CLLocationCoordinate2D(latitude: 49.1537, longitude: 20.0800)))   // Popradské pleso 1494 m
        #expect(abs(pp - 1494) < 25)
        let kw = try #require(dem.elevation(CLLocationCoordinate2D(latitude: 49.2318, longitude: 19.9818)))   // Kasprowy Wierch 1987 m
        #expect(abs(kw - 1987) < 50)
    }

    @Test func offTrailPointsAreJoinedByStraightLines() throws {
        let data = try TrailData.loadFromBundle()
        let router = Router(data: data, dem: DEMGrid.loadFromBundle())
        // Popradské pleso → straight up the slope towards Ostrva (~1 km, a few hundred metres up)
        let a = RoutePoint(lat: 49.1537, lon: 20.0800, free: true)
        let b = RoutePoint(lat: 49.1490, lon: 20.0920, free: true)
        let r = router.route([a, b], allowUnmarked: false)
        #expect(r.legs.count == 1 && r.legs[0].connected)
        #expect(abs(r.stats.length - Router.metres(a.coordinate, b.coordinate)) < 1)
        #expect(r.stats.ascent > 150)
        #expect(r.lines.contains { $0.free })
        #expect(r.offTrailMetres > 900)
        #expect(r.profile.count > 20)
    }

    @Test func routeCanStartOnARoad() throws {
        let data = try TrailData.loadFromBundle()
        let router = Router(data: data, dem: DEMGrid.loadFromBundle())
        let streets = data.segments.filter { $0.kind == .street }
        #expect(streets.count > 500)
        // a road near Štrbské Pleso → Popradské pleso
        let station = CLLocationCoordinate2D(latitude: 49.1183, longitude: 20.0636)
        let road = try #require(streets.min { Router.metres($0.center, station) < Router.metres($1.center, station) })
        let pp = try #require(data.pois.first { $0.name == "Popradské pleso" && $0.type == .lake })
        let r = router.route([RoutePoint(lat: road.center.latitude, lon: road.center.longitude),
                              RoutePoint(lat: pp.coordinate.latitude, lon: pp.coordinate.longitude, poiID: pp.id, name: pp.name)],
                             allowUnmarked: false)
        #expect(r.unconnectedLegs.isEmpty)
        #expect((r.metresByKind[.street] ?? 0) > 0)
        #expect((r.metresByKind[.marked] ?? 0) > 2000)
    }

    @Test func gpxIsReadAndSimplified() throws {
        var pts = ""
        for i in 0...100 {   // a straight line with one corner in the middle
            let lat = 49.15 + Double(min(i, 50)) * 0.0002
            let lon = 20.05 + Double(max(i - 50, 0)) * 0.0003
            pts += "<trkpt lat=\"\(lat)\" lon=\"\(lon)\"><ele>1500</ele></trkpt>"
        }
        let gpx = "<?xml version=\"1.0\"?><gpx version=\"1.1\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><name>Test stezka</name><trkseg>\(pts)</trkseg></trk></gpx>"
        let t = try #require(GPXReader.read(Data(gpx.utf8)))
        #expect(t.name == "Test stezka")
        #expect(t.points.count == 101)
        let simple = GPXReader.simplify(t.points)
        #expect(simple.count == 3)
    }

    @Test func polishOrthophotoSheetsAreColourBalanced() throws {
        let balance = try #require(SheetBalance.loadFromBundle(Bundle(for: SatelliteImagery.self)))
        #expect(balance.cells.count == balance.cols * balance.rows)
        #expect(balance.transforms.count == balance.ramps.count)
        // a grey tile in the middle of a balanced sheet gets exactly that sheet's correction
        let (r, c) = try #require((0..<balance.rows).lazy.flatMap { r in (0..<balance.cols).map { (r, $0) } }
            .first { balance.cells[$0.0 * balance.cols + $0.1] >= 0 })
        let k = balance.cells[r * balance.cols + c]
        let lon = balance.lon0 + (Double(c) + 0.5) * balance.dlon, lat = balance.lat0 + (Double(r) + 0.5) * balance.dlat
        let R = 6_378_137.0
        let mx = lon * .pi / 180 * R, my = log(tan(.pi / 4 + lat * .pi / 360)) * R
        var img = RGBAImage(width: 8, height: 8, pixels: [UInt8](repeating: 100, count: 8 * 8 * 4), alpha: false)
        #expect(balance.apply(to: &img, minX: mx - 20, minY: my - 20, maxX: mx + 20, maxY: my + 20))
        let t = balance.transforms[k]
        for ch in 0..<3 {
            let expected = min(max((t[2 * ch] * 100 + t[2 * ch + 1]).rounded(), 0), 255)
            #expect(abs(Double(img.pixels[4 * 27 + ch]) - expected) <= 1)
        }
        // far outside the sheets (Slovakia) nothing changes
        let sx = 20.2 * .pi / 180 * R, sy = log(tan(.pi / 4 + 49.0 * .pi / 360)) * R
        var outside = RGBAImage(width: 4, height: 4, pixels: [UInt8](repeating: 100, count: 64), alpha: false)
        #expect(!balance.apply(to: &outside, minX: sx, minY: sy, maxX: sx + 50, maxY: sy + 50))
    }

    @Test func slovakOrthophotoEdgeFringeIsCut() throws {
        // 6×6 transparent tile with an opaque 4×4 block: only its inner 2×2 stays opaque
        var px = [UInt8](repeating: 0, count: 6 * 6 * 4)
        for y in 1...4 { for x in 1...4 { let o = (y * 6 + x) * 4; px[o] = 200; px[o + 1] = 200; px[o + 2] = 200; px[o + 3] = 255 } }
        let png = try #require(RGBAImage(width: 6, height: 6, pixels: px, alpha: true).encoded(as: .png))
        let trimmed = try #require(SatelliteImagery.trimEdge(png: png))
        let out = try #require(RGBAImage(data: trimmed, alpha: true))
        let opaque = (0..<36).filter { out.pixels[$0 * 4 + 3] == 255 }
        #expect(opaque == [2 * 6 + 2, 2 * 6 + 3, 3 * 6 + 2, 3 * 6 + 3])
    }

    /// only places with a marker and gullies open; valleys, streams, meadows, ridges, rocks and slopes are names only
    @Test func onlyMarkedPlacesAndGulliesAreSelectable() {
        #expect(POIType.allCases.filter { !$0.isSelectable } == [.valley, .meadow, .ridge, .rock, .stream, .slope])
        #expect(POIType.allCases.filter(\.isNamedTerrain).filter(\.isSelectable) == [.gully])
    }
}
