import Foundation
import CoreLocation

// MARK: - Domain types

nonisolated enum TrailKind: String, Sendable, CaseIterable {
    case marked, unmarked, restricted, viaFerrata = "via_ferrata", track, road, climb, abandoned, street

    var title: String {
        switch self {
        case .marked: String(localized: "Značený chodník")
        case .unmarked: String(localized: "Neznačený chodník")
        case .restricted: String(localized: "Horolezecký / zakázaný terén")
        case .viaFerrata: String(localized: "Zajištěná cesta")
        case .track: String(localized: "Lesní / svážná cesta")
        case .road: String(localized: "Silnice")
        case .climb: String(localized: "Horolezecký výstup")
        case .abandoned: String(localized: "Zaniklý / starý chodník")
        case .street: String(localized: "Silnice / místní cesta")
        }
    }
}

nonisolated enum POIType: String, Sendable, CaseIterable, Identifiable {
    case peak, saddle, lake, hut, viewpoint, waterfall, cave, cablecar, station, guidepost, spring, rescue
    // named terrain from the state name registers – searchable, map labels only
    case valley, gully, meadow, ridge, rock, stream, slope

    var id: String { rawValue }

    var title: String {
        switch self {
        case .peak: String(localized: "Vrchol")
        case .saddle: String(localized: "Sedlo")
        case .lake: String(localized: "Pleso")
        case .hut: String(localized: "Chata")
        case .viewpoint: String(localized: "Vyhlídka")
        case .waterfall: String(localized: "Vodopád")
        case .cave: String(localized: "Jeskyně")
        case .cablecar: String(localized: "Lanovka")
        case .station: String(localized: "Zastávka")
        case .guidepost: String(localized: "Rozcestí")
        case .spring: String(localized: "Pramen")
        case .rescue: String(localized: "Horská služba")
        case .valley: String(localized: "Dolina")
        case .gully: String(localized: "Žlab")
        case .meadow: String(localized: "Louka")
        case .ridge: String(localized: "Hřeben")
        case .rock: String(localized: "Skála")
        case .stream: String(localized: "Potok")
        case .slope: String(localized: "Svah")
        }
    }

    /// Named terrain (valleys, gullies …): no marker on the map, just a label.
    var isNamedTerrain: Bool { [.valley, .gully, .meadow, .ridge, .rock, .stream, .slope].contains(self) }

    /// Can be tapped / opened: the places with a marker and gullies (their area is shown). A valley,
    /// stream, meadow, ridge, rock or slope is only its name on the map – the registers give a point,
    /// not its extent, and a dot somewhere inside would mislead; search just moves the map to the name.
    var isSelectable: Bool { ![.valley, .stream, .meadow, .ridge, .rock, .slope].contains(self) }

    var pluralTitle: String {
        switch self {
        case .peak: String(localized: "Vrcholy")
        case .saddle: String(localized: "Sedla")
        case .lake: String(localized: "Plesa")
        case .hut: String(localized: "Chaty")
        case .viewpoint: String(localized: "Vyhlídky")
        case .waterfall: String(localized: "Vodopády")
        case .cave: String(localized: "Jeskyně")
        case .cablecar: String(localized: "Lanovky")
        case .station: String(localized: "Zastávky")
        case .guidepost: String(localized: "Rozcestí")
        case .spring: String(localized: "Prameny")
        case .rescue: String(localized: "Horská služba")
        case .valley: String(localized: "Doliny")
        case .gully: String(localized: "Žlaby")
        case .meadow: String(localized: "Louky")
        case .ridge: String(localized: "Hřebeny")
        case .rock: String(localized: "Skály")
        case .stream: String(localized: "Potoky")
        case .slope: String(localized: "Svahy")
        }
    }

    var symbol: String {
        switch self {
        case .peak: "mountain.2.fill"
        case .saddle: "arrow.down.right.and.arrow.up.left"
        case .lake: "drop.fill"
        case .hut: "house.fill"
        case .viewpoint: "binoculars.fill"
        case .waterfall: "water.waves"
        case .cave: "circle.bottomhalf.filled"
        case .cablecar: "cablecar.fill"
        case .station: "tram.fill"
        case .guidepost: "signpost.right.fill"
        case .spring: "drop.fill"
        case .rescue: "cross.fill"
        case .valley: "chevron.compact.down"
        case .gully: "line.diagonal"
        case .meadow: "leaf.fill"
        case .ridge: "chevron.compact.up"
        case .rock: "square.stack.3d.down.right.fill"
        case .stream: "water.waves"
        case .slope: "triangle.bottomhalf.filled"
        }
    }

    /// "1 069 vrcholů" – with the right plural form (cs / sk / pl differ)
    func countText(_ n: Int) -> String {
        switch self {
        case .peak: String(localized: "\(n) vrcholů")
        case .saddle: String(localized: "\(n) sedel")
        case .lake: String(localized: "\(n) ples")
        case .hut: String(localized: "\(n) chat")
        case .waterfall: String(localized: "\(n) vodopádů")
        case .viewpoint: String(localized: "\(n) vyhlídek")
        default: "\(n) \(pluralTitle.lowercased())"
        }
    }

    /// Types you can browse as a list in the search (highest first).
    static let browsable: [POIType] = [.peak, .saddle, .lake, .hut, .waterfall, .viewpoint]
}

nonisolated struct TrailSegment: Identifiable, Sendable, Hashable {
    let id: String
    let kind: TrailKind
    let colors: [String]
    let sac: Int
    let visibility: Int
    let length: Double
    let ascent: Int
    let descent: Int
    let eleMin: Int?
    let eleMax: Int?
    let profile: [Int]
    let fromNode: Int64
    let toNode: Int64
    let fromName: String?
    let toName: String?
    let wayName: String?
    let routes: [String]
    let country: String
    let coordinates: [CLLocationCoordinate2D]
    var aid = false            // chains / ropes / handrails
    var cairns = false         // marked by stone cairns
    var hazard: String?        // rock_slide, avalanche, falling_rocks …
    var closed: String?        // seasonal closure, e.g. "Nov 01-May 31"
    var noDogs = false         // dogs not allowed (official TANAP data)
    var source: String?        // nil = OpenStreetMap, "zbgis" / "bdot" = added from SK / PL national maps
    var aidText: String?       // official description of the aids, e.g. "řetězy, kramle, žebřík" (TPN)
    var closedNow: String?     // currently closed according to the park administration
    var grade: String?         // climbing grade (UIAA …) for climbing routes
    var informal = false       // unofficial, trodden path
    var visibilityTitle: String? {
        switch visibility {
        case 4: String(localized: "Stopa špatně viditelná")
        case 5: String(localized: "Stopa téměř nepatrná")
        case 6: String(localized: "Bez viditelné stopy – jen terén")
        default: nil
        }
    }
    var isExtreme: Bool { sac >= 5 || kind == .climb }

    /// TPN aids (codes chains, clamps, ladder) in the app's language
    var aidDescription: String? {
        guard let aidText else { return nil }
        return aidText.split(separator: ",").map { code -> String in
            switch code.trimmingCharacters(in: .whitespaces) {
            case "chains": String(localized: "řetězy")
            case "clamps": String(localized: "kramle")
            case "ladder": String(localized: "žebřík")
            default: String(code)
            }
        }.joined(separator: ", ")
    }

    /// current closure by the Polish park, with its official reason (in Polish)
    var closedNowText: String? {
        guard let closedNow else { return nil }
        return closedNow == "-" ? String(localized: "Uzavřeno (TPN) bez udání důvodu") : String(localized: "Uzavřeno (TPN): \(closedNow)")
    }

    static func == (a: TrailSegment, b: TrailSegment) -> Bool { a.id == b.id }

    var hazardTitle: String? {
        switch hazard {
        case nil: nil
        case "avalanche": String(localized: "lavinové nebezpečí")
        case "rock_slide", "falling_rocks": String(localized: "padající kamení")
        default: hazard
        }
    }

    /// Seasonal closure as (start, end) month/day pairs, if given as dates.
    var closure: SeasonalClosure? { closed.flatMap(SeasonalClosure.init) }
    func hash(into h: inout Hasher) { h.combine(id) }

    var title: String {
        switch (fromName, toName) {
        case let (a?, b?) where a != b: return "\(a) – \(b)"
        case let (a?, _): return wayName ?? routes.first ?? "Od \(a)"
        case let (_, b?): return wayName ?? routes.first ?? "Do \(b)"
        default: return wayName ?? routes.first ?? kind.title
        }
    }

    var sacTitle: String? {
        switch sac {
        case 1: String(localized: "T1 – turistika")
        case 2: String(localized: "T2 – horská turistika")
        case 3: String(localized: "T3 – náročná horská turistika")
        case 4: String(localized: "T4 – vysokohorská turistika")
        case 5: String(localized: "T5 – náročná vysokohorská")
        case 6: String(localized: "T6 – obtížná vysokohorská")
        default: nil
        }
    }

    var center: CLLocationCoordinate2D { coordinates[coordinates.count / 2] }
}

nonisolated struct NormalRoute: Sendable, Hashable, Decodable {
    private let routeText: LocalizedText
    private let gradeText: LocalizedText
    private let accessText: LocalizedText
    let src: String
    var route: String { routeText.text }
    var grade: String { gradeText.text }
    var access: String { accessText.text }

    private enum CodingKeys: String, CodingKey { case routeText = "route", gradeText = "grade", accessText = "access", src }
}

nonisolated struct POI: Identifiable, Sendable, Hashable {
    let id: String
    let type: POIType
    let name: String
    let names: [String: String]
    let ele: Double?
    let eleEstimated: Bool
    let coordinate: CLLocationCoordinate2D
    let trailDistance: Int?
    let node: Int64?
    let sources: [String]
    let wikidata: String?
    let wikipedia: String?
    let image: String?
    let country: String
    var normalRoute: NormalRoute? = nil
    var imageAuthor: String? = nil
    var imageLicense: String? = nil
    /// the name in the other of the two languages (Polish for Slovak places and vice versa)
    var name2: String? = nil
    /// language of `name` ("sk" / "pl")
    var lang: String = "sk"
    /// on the state border: both names are equal – the app's language goes first
    var border = false

    static func == (a: POI, b: POI) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    /// The main name: the local name (Slovak on the Slovak side, Polish on the Polish side). Places on
    /// the border show both, the app's language first – "Svinica / Świnica" or "Świnica / Svinica".
    var displayName: String {
        if !name.isEmpty {
            guard border, let name2 else { return name }
            return lang == AppLanguage.placeNames ? "\(name) / \(name2)" : "\(name2) / \(name)"
        }
        if let ele { return "\(type.title) \(Int(ele.rounded())) m" }
        return type.title
    }

    var eleText: String? { ele.map { "\(Int($0.rounded())) m" } }

    /// Only the name in the other language (the Tatras are Slovak and Polish – no other names shown).
    var alternativeNames: [String] {
        guard !border, let name2, name2 != name else { return [] }
        return [name2]
    }

    var wikipediaURL: URL? {
        guard let wikipedia, let colon = wikipedia.firstIndex(of: ":") else { return nil }
        let lang = wikipedia[..<colon]
        let title = wikipedia[wikipedia.index(after: colon)...].replacingOccurrences(of: " ", with: "_")
        return URL(string: "https://\(lang).wikipedia.org/wiki/\(title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title)")
    }

    var imageURL: URL? { imageURL(width: 800) }

    /// Wikimedia Commons thumbnail of the photo in the given width (pixels).
    func imageURL(width: Int) -> URL? {
        guard let image else { return nil }
        let file = image.replacingOccurrences(of: " ", with: "_")
        return URL(string: "https://commons.wikimedia.org/wiki/Special:FilePath/\(file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file)?width=\(width)")
    }

    /// The photo's page on Commons (author, licence, original).
    var imagePageURL: URL? {
        guard let image else { return nil }
        let file = "File:" + image.replacingOccurrences(of: " ", with: "_")
        return URL(string: "https://commons.wikimedia.org/wiki/\(file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file)")
    }

    var imageCredit: String? {
        guard image != nil else { return nil }
        return [imageAuthor, imageLicense].compactMap { $0 }.joined(separator: " · ") + " · Wikimedia Commons"
    }

    /// every name of the place, folded for search (no case, accents, spaces or punctuation)
    var searchKey: String { ([name, name2 ?? ""] + Array(names.values)).filter { !$0.isEmpty }.map(\.searchCompact).joined(separator: "|") }
}

nonisolated struct DataMeta: Decodable, Sendable {
    struct Source: Decodable, Sendable, Hashable {
        private let nameText: LocalizedText
        private let licenseText: LocalizedText
        let attribution: String
        var name: String { nameText.text }
        var license: String { licenseText.text }

        private enum CodingKeys: String, CodingKey { case nameText = "name", licenseText = "license", attribution }
    }
    let version: String
    let segments: Int
    let km: Double
    let kindKm: [String: Double]
    let pois: [String: Int]
    let sources: [Source]
}

extension String {
    /// For search: no accents, no case, ł → l and only letters and digits – "Krčmárov žľab",
    /// "krcmarov-zlab" and "KRCMAROVZLAB" are all "krcmarovzlab".
    nonisolated var searchCompact: String {
        String(searchFolded.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    nonisolated var searchFolded: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "ł", with: "l")
    }
}

// MARK: - Store

nonisolated final class TrailData: Sendable {
    struct Edge: Sendable {
        let segment: Int
        let other: Int64
    }

    let segments: [TrailSegment]
    let segmentByID: [String: TrailSegment]
    let pois: [POI]
    let poiByID: [String: POI]
    let meta: DataMeta?
    /// Segment IDs from earlier data versions → current IDs (keeps saved hikes valid after updates).
    let idMap: [String: [String]]
    let adjacency: [Int64: [Edge]]
    let poisByNode: [Int64: [POI]]
    /// POI.searchKey of every place (same order as `pois`)
    let searchKeys: [String]
    /// Total length of walkable trails (excluding forestry tracks and roads).
    let trailLengthTotal: Double

    init(segments: [TrailSegment], pois: [POI], meta: DataMeta?, idMap: [String: [String]] = [:]) {
        self.segments = segments
        self.pois = pois
        self.meta = meta
        self.idMap = idMap
        segmentByID = Dictionary(segments.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        poiByID = Dictionary(pois.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var adj: [Int64: [Edge]] = [:]
        for (i, s) in segments.enumerated() {
            adj[s.fromNode, default: []].append(Edge(segment: i, other: s.toNode))
            if s.toNode != s.fromNode {
                adj[s.toNode, default: []].append(Edge(segment: i, other: s.fromNode))
            }
        }
        adjacency = adj
        var byNode: [Int64: [POI]] = [:]
        for p in pois { if let n = p.node { byNode[n, default: []].append(p) } }
        poisByNode = byNode
        searchKeys = pois.map(\.searchKey)
        trailLengthTotal = segments.filter { $0.kind != .track && $0.kind != .road && $0.kind != .street }.reduce(0) { $0 + $1.length }
    }

    func pois(of type: POIType) -> [POI] { pois.filter { $0.type == type } }

    /// A named place (peak, saddle, hut, lake, guidepost …) right next to a spot – used to name route points.
    func nearestPlace(to c: CLLocationCoordinate2D, within metres: Double) -> POI? {
        let dLat = metres / 111_195, dLon = metres / (111_195 * cos(c.latitude * .pi / 180))
        var best: (POI, Double)?
        for p in pois where !p.name.isEmpty && abs(p.coordinate.latitude - c.latitude) < dLat && abs(p.coordinate.longitude - c.longitude) < dLon {
            guard p.type != .spring && p.type != .cave else { continue }
            let d = Router.metres(p.coordinate, c)
            if d <= metres, best == nil || d < best!.1 { best = (p, d) }
        }
        return best?.0
    }

    func search(_ query: String, limit: Int = 60) -> [POI] {
        let q = query.searchCompact
        guard !q.isEmpty else { return [] }
        let order: [POIType: Int] = [.peak: 0, .saddle: 1, .lake: 2, .hut: 3, .valley: 4, .waterfall: 5, .viewpoint: 6, .ridge: 7,
                                     .gully: 8, .meadow: 9, .cablecar: 10, .station: 11, .cave: 12, .rock: 13, .stream: 14, .slope: 15,
                                     .guidepost: 16, .spring: 17, .rescue: 18]
        var hits: [(POI, Bool)] = []
        for (i, p) in pois.enumerated() where searchKeys[i].contains(q) {
            let prefix = searchKeys[i].hasPrefix(q) || searchKeys[i].contains("|" + q)
            hits.append((p, prefix))
        }
        return hits
            .sorted { a, b in
                if a.1 != b.1 { return a.1 }
                if a.0.type != b.0.type { return order[a.0.type, default: 20] < order[b.0.type, default: 20] }
                return (a.0.ele ?? 0) > (b.0.ele ?? 0)
            }
            .prefix(limit)
            .map(\.0)
    }

    /// Shortest connection (Dijkstra) from any of `sources` nodes to either end of `target`.
    /// Returns the IDs of the connecting segments (not including `target`), or nil if not found.
    func connection(from sources: Set<Int64>, to target: TrailSegment, maxDistance: Double = 25_000) -> [String]? {
        if sources.contains(target.fromNode) || sources.contains(target.toNode) { return [] }
        guard !sources.isEmpty else { return nil }
        let goals: Set<Int64> = [target.fromNode, target.toNode]
        var dist: [Int64: Double] = [:]
        var prev: [Int64: (node: Int64, segment: Int)] = [:]
        var heap = MinHeap()
        for s in sources {
            dist[s] = 0
            heap.push(0, s)
        }
        while let (d, node) = heap.pop() {
            if d > (dist[node] ?? .infinity) { continue }
            if d > maxDistance { return nil }
            if goals.contains(node) {
                var path: [String] = []
                var cur = node
                while let p = prev[cur] {
                    path.append(segments[p.segment].id)
                    cur = p.node
                }
                return path.reversed()
            }
            for e in adjacency[node] ?? [] {
                let seg = segments[e.segment]
                if seg.id == target.id { continue }
                let w = seg.length * (seg.kind == .road ? 1.5 : 1.0)
                let nd = d + w
                if nd < (dist[e.other] ?? .infinity) {
                    dist[e.other] = nd
                    prev[e.other] = (node, e.segment)
                    heap.push(nd, e.other)
                }
            }
        }
        return nil
    }

    // MARK: Loading

    static func loadFromBundle(_ bundle: Bundle = .main) throws -> TrailData {
        guard let segURL = bundle.url(forResource: "segments", withExtension: "geojson"),
              let poiURL = bundle.url(forResource: "pois", withExtension: "geojson") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let dec = JSONDecoder()
        let segFC = try dec.decode(FC<SegmentProps, LineGeom>.self, from: Data(contentsOf: segURL))
        let poiFC = try dec.decode(FC<POIProps, PointGeom>.self, from: Data(contentsOf: poiURL))
        let meta = bundle.url(forResource: "meta", withExtension: "json").flatMap { try? dec.decode(DataMeta.self, from: Data(contentsOf: $0)) }

        let segments: [TrailSegment] = segFC.features.compactMap { f in
            let p = f.properties
            let coords = f.geometry.coordinates.compactMap { c -> CLLocationCoordinate2D? in
                c.count >= 2 ? CLLocationCoordinate2D(latitude: c[1], longitude: c[0]) : nil
            }
            guard coords.count >= 2 else { return nil }
            var seg = TrailSegment(
                id: p.id, kind: TrailKind(rawValue: p.kind) ?? .unmarked, colors: p.colors ?? [],
                sac: p.sac ?? 0, visibility: p.vis ?? 0, length: p.len, ascent: p.up ?? 0, descent: p.down ?? 0,
                eleMin: p.eleMin, eleMax: p.eleMax, profile: p.profile ?? [],
                fromNode: p.from, toNode: p.to, fromName: p.fromName, toName: p.toName, wayName: p.wayName,
                routes: p.routes ?? [], country: p.country ?? "SK", coordinates: coords
            )
            seg.aid = (p.aid ?? 0) > 0
            seg.cairns = (p.cairns ?? 0) > 0
            seg.hazard = p.hazard
            seg.closed = p.closed
            seg.noDogs = (p.nodogs ?? 0) > 0
            seg.source = p.src
            seg.aidText = p.aidText
            seg.closedNow = p.closedNow
            seg.grade = p.grade
            seg.informal = (p.informal ?? 0) > 0
            return seg
        }
        let pois: [POI] = poiFC.features.compactMap { f in
            let p = f.properties
            guard let type = POIType(rawValue: p.type), f.geometry.coordinates.count >= 2 else { return nil }
            return POI(
                id: p.id, type: type, name: p.name ?? "", names: p.names ?? [:], ele: p.ele,
                eleEstimated: p.eleEst ?? false,
                coordinate: CLLocationCoordinate2D(latitude: f.geometry.coordinates[1], longitude: f.geometry.coordinates[0]),
                trailDistance: p.trail, node: p.node, sources: p.src ?? ["osm"], wikidata: p.wikidata,
                wikipedia: p.wikipedia, image: p.image, country: p.country ?? "SK", normalRoute: p.nr,
                imageAuthor: p.imgBy, imageLicense: p.imgLic, name2: p.name2, lang: p.lang ?? "sk", border: (p.border ?? 0) > 0
            )
        }
        let idMap = bundle.url(forResource: "id_map", withExtension: "json")
            .flatMap { try? dec.decode([String: [String]].self, from: Data(contentsOf: $0)) } ?? [:]
        return TrailData(segments: segments, pois: pois, meta: meta, idMap: idMap)
    }

    /// Rewrites segment IDs that no longer exist to their successors (order kept, duplicates dropped).
    func migrate(_ ids: [String]) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for id in ids {
            let resolved = segmentByID[id] != nil ? [id] : (idMap[id] ?? [])
            for r in resolved where seen.insert(r).inserted { out.append(r) }
        }
        return out
    }
}

// MARK: - GeoJSON decoding

private nonisolated struct FC<P: Decodable, G: Decodable>: Decodable {
    struct Feature: Decodable {
        let geometry: G
        let properties: P
    }
    let features: [Feature]
}

private nonisolated struct LineGeom: Decodable { let coordinates: [[Double]] }
private nonisolated struct PointGeom: Decodable { let coordinates: [Double] }

private nonisolated struct SegmentProps: Decodable {
    let id: String
    let kind: String
    let colors: [String]?
    let sac: Int?
    let vis: Int?
    let len: Double
    let from: Int64
    let to: Int64
    let fromName: String?
    let toName: String?
    let wayName: String?
    let routes: [String]?
    let country: String?
    let up: Int?
    let down: Int?
    let eleMin: Int?
    let eleMax: Int?
    let profile: [Int]?
    let aid: Int?
    let cairns: Int?
    let hazard: String?
    let closed: String?
    let nodogs: Int?
    let src: String?
    let aidText: String?
    let closedNow: String?
    let grade: String?
    let informal: Int?
}

private nonisolated struct POIProps: Decodable {
    let id: String
    let type: String
    let name: String?
    let names: [String: String]?
    let ele: Double?
    let eleEst: Bool?
    let src: [String]?
    let wikidata: String?
    let wikipedia: String?
    let image: String?
    let imgBy: String?
    let imgLic: String?
    let name2: String?
    let lang: String?
    let border: Int?
    let trail: Int?
    let node: Int64?
    let country: String?
    let nr: NormalRoute?
}

// MARK: - Seasonal closures ("Nov 01-May 31")

nonisolated struct SeasonalClosure: Sendable, Hashable {
    let start: (month: Int, day: Int)
    let end: (month: Int, day: Int)

    static func == (a: SeasonalClosure, b: SeasonalClosure) -> Bool {
        a.start == b.start && a.end == b.end
    }
    func hash(into h: inout Hasher) { h.combine(start.month); h.combine(start.day); h.combine(end.month); h.combine(end.day) }

    init?(_ text: String) {
        let months = ["jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12]
        let parts = text.lowercased().split(separator: "-").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return nil }
        func md(_ s: String) -> (Int, Int)? {
            let p = s.split(separator: " ")
            guard p.count == 2, let m = months[String(p[0].prefix(3))], let d = Int(p[1]) else { return nil }
            return (m, d)
        }
        guard let a = md(parts[0]), let b = md(parts[1]) else { return nil }
        start = (a.0, a.1)
        end = (b.0, b.1)
    }

    func isActive(on date: Date = Date()) -> Bool {
        let c = Calendar.current.dateComponents([.month, .day], from: date)
        let today = (c.month ?? 1) * 100 + (c.day ?? 1)
        let s = start.month * 100 + start.day, e = end.month * 100 + end.day
        return s <= e ? (today >= s && today <= e) : (today >= s || today <= e)
    }

    var text: String { "\(start.day). \(start.month). – \(end.day). \(end.month)." }
}

extension TrailData {
    /// Raw closure strings that apply today (used to show the winter-closure icons only when relevant).
    nonisolated func activeClosures(on date: Date = Date()) -> Set<String> {
        var out = Set<String>()
        for raw in Set(segments.compactMap(\.closed)) where SeasonalClosure(raw)?.isActive(on: date) == true {
            out.insert(raw)
        }
        return out
    }
}

// MARK: - Min-heap for Dijkstra

nonisolated struct MinHeap {
    private var items: [(Double, Int64)] = []

    mutating func push(_ priority: Double, _ value: Int64) {
        items.append((priority, value))
        var i = items.count - 1
        while i > 0 {
            let parent = (i - 1) / 2
            if items[parent].0 <= items[i].0 { break }
            items.swapAt(parent, i)
            i = parent
        }
    }

    mutating func pop() -> (Double, Int64)? {
        guard !items.isEmpty else { return nil }
        items.swapAt(0, items.count - 1)
        let top = items.removeLast()
        var i = 0
        while true {
            let l = 2 * i + 1, r = l + 1
            var m = i
            if l < items.count, items[l].0 < items[m].0 { m = l }
            if r < items.count, items[r].0 < items[m].0 { m = r }
            if m == i { break }
            items.swapAt(i, m)
            i = m
        }
        return top
    }
}
