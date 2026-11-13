import Foundation
import CoreLocation

// MARK: - Route planning (points on the map → best route over the trail network)

/// A point the user put on the map (a place or any spot on a trail). Stored as plain coordinates
/// (+ the place ID), so saved routes survive data updates – they are snapped to trails again.
nonisolated struct RoutePoint: Codable, Hashable, Sendable, Identifiable {
    var id = UUID()
    var lat: Double
    var lon: Double
    var poiID: String?
    var name: String?
    /// off-trail point: connected to its neighbours by straight lines (no trail needed)
    var free = false
    /// shape point (small dot, not numbered) – only shapes a hand-drawn line / imported track
    var shape = false
    /// the leg from this point to the next one is a straight line even if both lie on trails
    var direct = false

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }

    init(id: UUID = UUID(), lat: Double, lon: Double, poiID: String? = nil, name: String? = nil, free: Bool = false, shape: Bool = false, direct: Bool = false) {
        self.id = id; self.lat = lat; self.lon = lon; self.poiID = poiID; self.name = name; self.free = free; self.shape = shape; self.direct = direct
    }

    private enum CodingKeys: String, CodingKey { case id, lat, lon, poiID, name, free, shape, direct }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        lat = try c.decode(Double.self, forKey: .lat)
        lon = try c.decode(Double.self, forKey: .lon)
        poiID = try c.decodeIfPresent(String.self, forKey: .poiID)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        free = try c.decodeIfPresent(Bool.self, forKey: .free) ?? false
        shape = try c.decodeIfPresent(Bool.self, forKey: .shape) ?? false
        direct = try c.decodeIfPresent(Bool.self, forKey: .direct) ?? false
    }
}

/// Where a point lies on the trail network.
nonisolated struct Snap: Sendable {
    let segment: Int
    let offset: Double                       // metres along the segment geometry
    let coordinate: CLLocationCoordinate2D
    let distance: Double                     // metres from the requested spot
}

nonisolated struct RouteStats: Sendable, Equatable {
    var length = 0.0
    var ascent = 0.0
    var descent = 0.0
    var hours = 0.0

    mutating func add(_ o: RouteStats) {
        length += o.length; ascent += o.ascent; descent += o.descent; hours += o.hours
    }

    /// Walking time without breaks after DIN 33466 (German/Austrian Alpine clubs):
    /// 4 km/h on the flat, 300 m/h up, 500 m/h down; the larger part + half of the smaller one.
    static func walkingHours(length: Double, up: Double, down: Double) -> Double {
        let h = length / 4000, v = up / 300 + down / 500
        return max(h, v) + min(h, v) / 2
    }
}

nonisolated struct RoutePiece: Sendable {
    let segment: Int
    let from: Double                         // geometry offsets; from > to = walked backwards
    let to: Double
}

nonisolated struct RouteLeg: Sendable {
    var pieces: [RoutePiece] = []
    var stats = RouteStats()
    var connected = true
    var coordinates: [CLLocationCoordinate2D] = []
}

nonisolated struct ProfilePoint: Sendable, Hashable {
    let distance: Double                     // metres from the start
    let elevation: Double
}

nonisolated struct RouteLine: Sendable {
    let coordinates: [CLLocationCoordinate2D]
    let marked: Bool
    let gap: Bool                            // two points that could not be connected
    var free = false                         // straight off-trail line
}

nonisolated struct RouteResult: Sendable {
    var snaps: [Snap?] = []
    var legs: [RouteLeg] = []
    var stats = RouteStats()
    var profile: [ProfilePoint] = []
    var pointDistances: [Double] = []        // distance from the start at every point
    var lines: [RouteLine] = []
    var metresByKind: [TrailKind: Double] = [:]
    var offTrailMetres = 0.0                 // straight lines between off-trail points
    var outboundLegs = 0                     // legs of the way there (out-and-back adds the way back)
    var markerPoints: [Int] = []             // point index of every entry in pointDistances
    var anchors: [CLLocationCoordinate2D] = []   // where each point really is (summit, or its spot on the trail)
    var segmentIDs: [String] = []            // in walking order, without repeats
    var eleMin: Double?
    var eleMax: Double?

    var unconnectedLegs: [Int] { legs.indices.filter { $0 < outboundLegs && !legs[$0].connected } }
}

nonisolated final class Router: Sendable {
    let data: TrailData
    let dem: DEMGrid?

    private struct Adj: Sendable { let segment: Int32; let forward: Bool; let other: Int32 }

    private let cum: [[Double]]              // cumulative metres along each segment's geometry
    private let nodeA: [Int32], nodeB: [Int32]
    private let adj: [[Adj]]
    private let markedNode: [Bool]           // node touches a marked trail
    private let full: [(fwd: RouteStats, bwd: RouteStats)]
    private let grid: [Int: [Int32]]
    /// segment belongs to the main (largest) connected trail network – small detached pieces
    /// (station platforms, data fragments) can't be routed to, so points prefer the main network
    private let inMain: [Bool]
    /// connected component of every segment (paths not joined to the main network have their own)
    private let component: [Int32]

    // local metric (equirectangular, fine for the Tatras)
    private static let lat0 = 49.2
    private static let ky = 111_195.0
    private static let kx = 111_195.0 * cos(lat0 * .pi / 180)
    private static let cellLat = 0.01, cellLon = 0.015

    private static func key(_ lat: Double, _ lon: Double) -> Int {
        Int((lat / cellLat).rounded(.down)) * 100_000 + Int((lon / cellLon).rounded(.down))
    }

    init(data: TrailData, dem: DEMGrid? = nil) {
        self.data = data
        self.dem = dem
        let segs = data.segments
        var cum: [[Double]] = []
        cum.reserveCapacity(segs.count)
        var nodeIndex: [Int64: Int32] = [:]
        var nodeA: [Int32] = [], nodeB: [Int32] = []
        var grid: [Int: [Int32]] = [:]
        func node(_ id: Int64) -> Int32 {
            if let n = nodeIndex[id] { return n }
            let n = Int32(nodeIndex.count)
            nodeIndex[id] = n
            return n
        }
        for (i, s) in segs.enumerated() {
            var c: [Double] = [0]
            var total = 0.0
            for k in 1..<s.coordinates.count {
                total += Router.metres(s.coordinates[k - 1], s.coordinates[k])
                c.append(total)
            }
            cum.append(c)
            nodeA.append(node(s.fromNode))
            nodeB.append(node(s.toNode))
            var keys = Set<Int>()
            for p in s.coordinates { keys.insert(Router.key(p.latitude, p.longitude)) }
            for k in keys { grid[k, default: []].append(Int32(i)) }
        }
        var adj = [[Adj]](repeating: [], count: nodeIndex.count)
        var marked = [Bool](repeating: false, count: nodeIndex.count)
        for (i, s) in segs.enumerated() {
            adj[Int(nodeA[i])].append(Adj(segment: Int32(i), forward: true, other: nodeB[i]))
            adj[Int(nodeB[i])].append(Adj(segment: Int32(i), forward: false, other: nodeA[i]))
            if Router.isMarked(s.kind) {
                marked[Int(nodeA[i])] = true
                marked[Int(nodeB[i])] = true
            }
        }
        // connected components (union–find over nodes)
        var parent = Array(0..<Int32(nodeIndex.count))
        func find(_ x: Int32) -> Int32 {
            var x = x
            while parent[Int(x)] != x {
                parent[Int(x)] = parent[Int(parent[Int(x)])]
                x = parent[Int(x)]
            }
            return x
        }
        for i in segs.indices {
            let a = find(nodeA[i]), b = find(nodeB[i])
            if a != b { parent[Int(a)] = b }
        }
        var compLen: [Int32: Double] = [:]
        for (i, s) in segs.enumerated() { compLen[find(nodeA[i]), default: 0] += s.length }
        let main = compLen.max { $0.value < $1.value }?.key
        self.inMain = segs.indices.map { find(nodeA[$0]) == main }
        self.component = segs.indices.map { find(nodeA[$0]) }
        self.cum = cum
        self.nodeA = nodeA
        self.nodeB = nodeB
        self.adj = adj
        self.markedNode = marked
        self.grid = grid
        self.full = segs.map { s in
            let f = RouteStats(length: s.length, ascent: Double(s.ascent), descent: Double(s.descent),
                               hours: RouteStats.walkingHours(length: s.length, up: Double(s.ascent), down: Double(s.descent)))
            let b = RouteStats(length: s.length, ascent: Double(s.descent), descent: Double(s.ascent),
                               hours: RouteStats.walkingHours(length: s.length, up: Double(s.descent), down: Double(s.ascent)))
            return (f, b)
        }
    }

    static func isMarked(_ kind: TrailKind) -> Bool { kind == .marked || kind == .viaFerrata }

    /// how far from a place (summit, saddle …) the route still looks for a trail to approach it
    static let approachRadius = 1500.0
    /// a place closer than this to a trail counts as lying on the trail
    static let onTrailDistance = 25.0

    /// Places you climb onto (summits, saddles, rocks …) are off the trails when further than
    /// `onTrailDistance`; places you walk to (lakes, huts, valleys …) are reached by the nearest trail
    /// within 400 m – their point is often in the middle of the lake or building.
    static func isClimbTarget(_ type: POIType?) -> Bool {
        guard let type else { return true }
        return [.peak, .saddle, .rock, .ridge, .gully, .slope].contains(type)
    }

    static func reach(for type: POIType?) -> Double { isClimbTarget(type) ? onTrailDistance : 400 }

    static func metres(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let dx = (b.longitude - a.longitude) * kx, dy = (b.latitude - a.latitude) * ky
        return (dx * dx + dy * dy).squareRoot()
    }

    // MARK: Snapping

    /// Nearest point on a trail within `radius` metres. A trail of the main network wins over a
    /// detached piece that is closer by less than `preferMain` metres.
    func snap(_ c: CLLocationCoordinate2D, radius: Double, preferMain: Double? = nil, preferMarked: Double = 0) -> Snap? {
        let slack = preferMain ?? radius * 0.6
        let dLat = radius / Router.ky, dLon = radius / Router.kx
        var cand = Set<Int32>()
        var lat = c.latitude - dLat
        while lat <= c.latitude + dLat + Router.cellLat {
            var lon = c.longitude - dLon
            while lon <= c.longitude + dLon + Router.cellLon {
                for s in grid[Router.key(min(lat, c.latitude + dLat), min(lon, c.longitude + dLon))] ?? [] { cand.insert(s) }
                lon += Router.cellLon
            }
            lat += Router.cellLat
        }
        let px = c.longitude * Router.kx, py = c.latitude * Router.ky
        var best: Snap?, bestMain: Snap?, bestMarked: Snap?
        for si in cand {
            let i = Int(si)
            let coords = data.segments[i].coordinates
            for k in 1..<coords.count {
                let ax = coords[k - 1].longitude * Router.kx, ay = coords[k - 1].latitude * Router.ky
                let bx = coords[k].longitude * Router.kx, by = coords[k].latitude * Router.ky
                let dx = bx - ax, dy = by - ay
                let len2 = dx * dx + dy * dy
                let t = len2 > 0 ? max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / len2)) : 0
                let qx = ax + t * dx, qy = ay + t * dy
                let d = ((qx - px) * (qx - px) + (qy - py) * (qy - py)).squareRoot()
                guard d <= radius else { continue }
                // ties (a junction shared by several trails): marked trails win, then lower index
                func better(_ o: Snap?) -> Bool {
                    guard let o else { return true }
                    if d < o.distance - 0.5 { return true }
                    if d > o.distance + 0.5 { return false }
                    let m = Router.isMarked(data.segments[i].kind), om = Router.isMarked(data.segments[o.segment].kind)
                    return m != om ? m : i < o.segment
                }
                let isBest = better(best)
                let isBestMain = inMain[i] && better(bestMain)
                let isBestMarked = preferMarked > 0 && inMain[i] && Router.isMarked(data.segments[i].kind) && better(bestMarked)
                guard isBest || isBestMain || isBestMarked else { continue }
                let off = cum[i][k - 1] + t * (cum[i][k] - cum[i][k - 1])
                let snap = Snap(segment: i, offset: off,
                                coordinate: CLLocationCoordinate2D(latitude: qy / Router.ky, longitude: qx / Router.kx), distance: d)
                if isBest { best = snap }
                if isBestMain { bestMain = snap }
                if isBestMarked { bestMarked = snap }
            }
        }
        // a place (hut, station, peak) next to a marked trail belongs to the marked trail
        if let m = bestMarked, let b = bestMain ?? best, m.distance <= b.distance + preferMarked { return m }
        if let m = bestMain, let b = best, m.distance <= b.distance + slack { return m }
        return best
    }

    // MARK: Geometry helpers

    private func geomLength(_ i: Int) -> Double { cum[i].last ?? 0 }

    private func point(_ i: Int, at off: Double) -> CLLocationCoordinate2D {
        let c = cum[i], coords = data.segments[i].coordinates
        if off <= 0 { return coords[0] }
        if off >= c.last! { return coords[coords.count - 1] }
        var lo = 0, hi = c.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if c[mid] <= off { lo = mid } else { hi = mid }
        }
        let t = c[hi] > c[lo] ? (off - c[lo]) / (c[hi] - c[lo]) : 0
        let a = coords[lo], b = coords[hi]
        return CLLocationCoordinate2D(latitude: a.latitude + t * (b.latitude - a.latitude),
                                      longitude: a.longitude + t * (b.longitude - a.longitude))
    }

    private func slice(_ p: RoutePiece) -> [CLLocationCoordinate2D] {
        let c = cum[p.segment], coords = data.segments[p.segment].coordinates
        let lo = min(p.from, p.to), hi = max(p.from, p.to)
        var out = [point(p.segment, at: lo)]
        for k in c.indices where c[k] > lo && c[k] < hi { out.append(coords[k]) }
        out.append(point(p.segment, at: hi))
        return p.to >= p.from ? out : out.reversed()
    }

    /// Elevation profile positions of a segment (the pipeline stores one value every 50 m + the end).
    private func profilePositions(_ s: TrailSegment) -> [Double] {
        let n = s.profile.count
        guard n >= 2 else { return [] }
        return (0..<n).map { $0 == n - 1 ? s.length : min(Double($0) * 50, s.length) }
    }

    private func elevation(_ s: TrailSegment, _ pos: [Double], at x: Double) -> Double {
        guard pos.count >= 2 else { return Double(s.eleMin ?? 0) }
        if x <= 0 { return Double(s.profile[0]) }
        if x >= s.length { return Double(s.profile[s.profile.count - 1]) }
        var k = 0
        while k + 1 < pos.count && pos[k + 1] < x { k += 1 }
        let a = pos[k], b = pos[min(k + 1, pos.count - 1)]
        let t = b > a ? (x - a) / (b - a) : 0
        return Double(s.profile[k]) + t * Double(s.profile[min(k + 1, pos.count - 1)] - s.profile[k])
    }

    /// Elevation samples (segment metres, elevation) along a piece in walking order.
    private func samples(_ p: RoutePiece) -> [(Double, Double)] {
        let s = data.segments[p.segment]
        let g = geomLength(p.segment)
        let scale = g > 0 ? s.length / g : 1
        let a = p.from * scale, b = p.to * scale
        let pos = profilePositions(s)
        guard !pos.isEmpty else { return [(0, Double(s.eleMin ?? 0)), (abs(b - a), Double(s.eleMin ?? 0))] }
        let lo = min(a, b), hi = max(a, b)
        var xs = [lo] + pos.filter { $0 > lo && $0 < hi } + [hi]
        if b < a { xs.reverse() }
        return xs.map { (abs($0 - a), elevation(s, pos, at: $0)) }
    }

    private func stats(_ p: RoutePiece) -> RouteStats {
        let g = geomLength(p.segment)
        if min(p.from, p.to) <= 0.5 && max(p.from, p.to) >= g - 0.5 {
            return p.to >= p.from ? full[p.segment].fwd : full[p.segment].bwd
        }
        let s = data.segments[p.segment]
        let length = abs(p.to - p.from) * (g > 0 ? s.length / g : 1)
        let (up, down) = Router.climb(samples(p).map(\.1))
        return RouteStats(length: length, ascent: up, descent: down, hours: RouteStats.walkingHours(length: length, up: up, down: down))
    }

    // MARK: Routing

    /// Penalty per kind of path. Marked trails are always preferred; other paths are used freely only
    /// next to a point that lies on them (or when the user allows them for the whole route).
    private func factor(_ i: Int, allowed: Bool) -> Double {
        switch data.segments[i].kind {
        case .marked, .viaFerrata: 1
        case .road, .track, .street: allowed ? 1.3 : 30
        case .unmarked: allowed ? 1.35 : 30
        case .restricted: allowed ? 1.5 : 50
        case .abandoned: allowed ? 2 : 80
        case .climb: allowed ? 3 : 150
        }
    }

    /// The unmarked paths around a point that is not on a marked trail: everything reachable from it
    /// without crossing a marked trail. Inside this "pocket" unmarked paths are fine to use.
    private func pocket(_ snap: Snap) -> Set<Int> {
        guard !Router.isMarked(data.segments[snap.segment].kind) else { return [] }
        // a point right at a junction with a marked trail is on the marked network
        if (snap.offset < 1 && markedNode[Int(nodeA[snap.segment])]) ||
            (snap.offset > geomLength(snap.segment) - 1 && markedNode[Int(nodeB[snap.segment])]) { return [] }
        var out: Set<Int> = [snap.segment]
        var queue = [nodeA[snap.segment], nodeB[snap.segment]]
        var seen = Set(queue)
        while let n = queue.popLast(), out.count < 3000 {
            if markedNode[Int(n)] { continue }
            for e in adj[Int(n)] {
                let i = Int(e.segment)
                if Router.isMarked(data.segments[i].kind) { continue }
                out.insert(i)
                if seen.insert(e.other).inserted { queue.append(e.other) }
            }
        }
        return out
    }

    func leg(from a: Snap, to b: Snap, allowAll: Bool) -> RouteLeg {
        legMulti(from: [(a, 0)], to: [(b, 0)], allowAll: allowAll).leg
    }

    /// Best way over the trails from any of several start spots to any of several end spots, each with
    /// an extra cost (the off-trail approach to a summit from that spot). One Dijkstra run.
    func legMulti(from sources: [(Snap, Double)], to targets: [(Snap, Double)], allowAll: Bool)
        -> (leg: RouteLeg, source: Int, target: Int, cost: Double) {
        var pocketSet = Set<Int>()
        if !allowAll { for (s, _) in sources + targets { pocketSet.formUnion(pocket(s)) } }
        func f(_ i: Int) -> Double { factor(i, allowed: allowAll || pocketSet.contains(i)) }
        func cost(_ p: RoutePiece) -> Double { stats(p).hours * f(p.segment) + 1e-6 }

        var bestCost = Double.infinity
        var bestPieces: [RoutePiece] = []
        var bestST = (0, 0)
        for (si, (a, ea)) in sources.enumerated() {
            for (ti, (b, eb)) in targets.enumerated() where a.segment == b.segment {
                let p = RoutePiece(segment: a.segment, from: a.offset, to: b.offset)
                let c = ea + eb + cost(p)
                if c < bestCost { bestCost = c; bestPieces = [p]; bestST = (si, ti) }
            }
        }

        let n = adj.count
        var dist = [Double](repeating: .infinity, count: n)
        var prevSeg = [Int32](repeating: -1, count: n)
        var prevNode = [Int32](repeating: -1, count: n)
        var seedTo = [Double](repeating: -1, count: n)
        var seedSource = [Int32](repeating: -1, count: n)
        var heap = MinHeap()
        for (si, (a, ea)) in sources.enumerated() {
            for (node, end) in [(nodeA[a.segment], 0.0), (nodeB[a.segment], geomLength(a.segment))] {
                let c = ea + cost(RoutePiece(segment: a.segment, from: a.offset, to: end))
                if c < dist[Int(node)] {
                    dist[Int(node)] = c
                    seedTo[Int(node)] = end
                    seedSource[Int(node)] = Int32(si)
                    prevSeg[Int(node)] = -1
                    heap.push(c, Int64(node))
                }
            }
        }
        // node → ways to finish there (target index, the end of its segment we come from, cost to its spot)
        var finish: [Int32: [(Int, Double, Double)]] = [:]
        for (ti, (b, eb)) in targets.enumerated() {
            let g = geomLength(b.segment)
            finish[nodeA[b.segment], default: []].append((ti, 0, eb + cost(RoutePiece(segment: b.segment, from: 0, to: b.offset))))
            finish[nodeB[b.segment], default: []].append((ti, g, eb + cost(RoutePiece(segment: b.segment, from: g, to: b.offset))))
        }
        var bestEnd: (node: Int32, target: Int, from: Double)?

        while let (d, n64) = heap.pop() {
            let node = Int32(n64)
            if d >= bestCost { break }
            if d > dist[Int(node)] { continue }
            for (ti, from, fin) in finish[node] ?? [] where d + fin < bestCost {
                bestCost = d + fin
                bestEnd = (node, ti, from)
            }
            for e in adj[Int(node)] {
                let i = Int(e.segment)
                let nd = d + (e.forward ? full[i].fwd.hours : full[i].bwd.hours) * f(i) + 1e-6
                if nd < dist[Int(e.other)] {
                    dist[Int(e.other)] = nd
                    prevSeg[Int(e.other)] = e.segment
                    prevNode[Int(e.other)] = node
                    seedTo[Int(e.other)] = -1
                    heap.push(nd, Int64(e.other))
                }
            }
        }

        if let end = bestEnd {
            var middle: [RoutePiece] = []
            var cur = end.node
            while prevSeg[Int(cur)] >= 0 {
                let i = Int(prevSeg[Int(cur)])
                let forward = nodeB[i] == cur && nodeA[i] == prevNode[Int(cur)] ? true : (nodeA[i] == cur ? false : true)
                middle.append(forward ? RoutePiece(segment: i, from: 0, to: geomLength(i)) : RoutePiece(segment: i, from: geomLength(i), to: 0))
                cur = prevNode[Int(cur)]
            }
            let si = Int(max(seedSource[Int(cur)], 0))
            let a = sources[si].0, b = targets[end.target].0
            let start = RoutePiece(segment: a.segment, from: a.offset, to: seedTo[Int(cur)] >= 0 ? seedTo[Int(cur)] : 0)
            bestPieces = [start] + middle.reversed() + [RoutePiece(segment: b.segment, from: end.from, to: b.offset)]
            bestST = (si, end.target)
        }

        var leg = RouteLeg()
        guard bestCost.isFinite, !sources.isEmpty, !targets.isEmpty else {
            leg.connected = false
            leg.coordinates = [sources.first?.0.coordinate, targets.first?.0.coordinate].compactMap { $0 }
            return (leg, 0, 0, .infinity)
        }
        leg.pieces = bestPieces.filter { abs($0.to - $0.from) > 0.01 }
        for p in leg.pieces {
            leg.stats.add(stats(p))
            let sl = slice(p)
            leg.coordinates += leg.coordinates.isEmpty ? sl : Array(sl.dropFirst())
        }
        // DIN 33466 is meant for whole sections – summing it piece by piece would overstate the time
        leg.stats.hours = RouteStats.walkingHours(length: leg.stats.length, up: leg.stats.ascent, down: leg.stats.descent)
        if leg.coordinates.isEmpty { leg.coordinates = [sources[bestST.0].0.coordinate] }
        return (leg, bestST.0, bestST.1, bestCost)
    }

    /// Spots on trails from which a place off the trails can be approached: the nearest point of every
    /// trail within `radius`, spread out (at least 150 m apart), nearest first.
    func accessSpots(_ c: CLLocationCoordinate2D, radius: Double, max k: Int = 12) -> [Snap] {
        let dLat = radius / Router.ky, dLon = radius / Router.kx
        var cand = Set<Int32>()
        var lat = c.latitude - dLat
        while lat <= c.latitude + dLat + Router.cellLat {
            var lon = c.longitude - dLon
            while lon <= c.longitude + dLon + Router.cellLon {
                for s in grid[Router.key(min(lat, c.latitude + dLat), min(lon, c.longitude + dLon))] ?? [] { cand.insert(s) }
                lon += Router.cellLon
            }
            lat += Router.cellLat
        }
        let px = c.longitude * Router.kx, py = c.latitude * Router.ky
        var perSegment: [Snap] = []
        for si in cand where inMain[Int(si)] {
            let i = Int(si)
            let coords = data.segments[i].coordinates
            var best: Snap?
            for j in 1..<coords.count {
                let ax = coords[j - 1].longitude * Router.kx, ay = coords[j - 1].latitude * Router.ky
                let bx = coords[j].longitude * Router.kx, by = coords[j].latitude * Router.ky
                let dx = bx - ax, dy = by - ay
                let len2 = dx * dx + dy * dy
                let t = len2 > 0 ? max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / len2)) : 0
                let qx = ax + t * dx, qy = ay + t * dy
                let d = ((qx - px) * (qx - px) + (qy - py) * (qy - py)).squareRoot()
                if d <= radius, best == nil || d < best!.distance {
                    best = Snap(segment: i, offset: cum[i][j - 1] + t * (cum[i][j] - cum[i][j - 1]),
                                coordinate: CLLocationCoordinate2D(latitude: qy / Router.ky, longitude: qx / Router.kx), distance: d)
                }
            }
            if let best { perSegment.append(best) }
        }
        perSegment.sort { $0.distance < $1.distance }
        var out: [Snap] = []
        for s in perSegment where out.allSatisfy({ Router.metres($0.coordinate, s.coordinate) > 150 }) {
            out.append(s)
            if out.count == k { break }
        }
        return out
    }

    /// A spot to put on the route as a visible dot; `direct` = straight line from it to the next point.
    struct Dot: Sendable {
        let snap: Snap
        let direct: Bool
    }

    /// How to get from the trail spot `a` to a place off the trails – as visible dots to insert before
    /// the place (empty = straight from `a`). Options, cheapest wins (off-trail counted 2.5× slower):
    /// • leave the trail network at the best spot and go straight,
    /// • a path near the place that isn't joined to the network (a gap in the map data): join it at
    ///   its real end, follow it, and go straight from its nearest point.
    func approach(from a: Snap, to place: CLLocationCoordinate2D, placeEle: Double?, allowUnmarked: Bool) -> [Dot] {
        var best: (cost: Double, dots: [Dot]) = (straightCost(a.coordinate, place, eleB: placeEle), [])
        let access = accessSpots(place, radius: Router.approachRadius).map { (s: Snap) in (s, straightCost(s.coordinate, place, eleB: placeEle)) }
        if !access.isEmpty {
            let m = legMulti(from: [(a, 0)], to: access, allowAll: allowUnmarked)
            if m.cost < best.cost { best = (m.cost, [Dot(snap: access[m.target].0, direct: false)]) }
        }
        for d in detachedPaths(near: place, placeEle: placeEle) {
            let toJoin = legMulti(from: [(a, 0)], to: [(d.join, 0)], allowAll: allowUnmarked).cost
            let cost = toJoin + d.cost
            if cost < best.cost { best = (cost, [Dot(snap: d.join, direct: true), Dot(snap: d.end, direct: false), Dot(snap: d.near, direct: false)]) }
        }
        return best.dots
    }

    /// The same backwards: from a place off the trails to the trail spot `b` (dots after the place).
    func departure(from place: CLLocationCoordinate2D, placeEle: Double?, to b: Snap, allowUnmarked: Bool) -> [Dot] {
        var best: (cost: Double, dots: [Dot]) = (straightCost(place, b.coordinate, eleA: placeEle), [])
        let access = accessSpots(place, radius: Router.approachRadius).map { (s: Snap) in (s, straightCost(place, s.coordinate, eleA: placeEle)) }
        if !access.isEmpty {
            let m = legMulti(from: access, to: [(b, 0)], allowAll: allowUnmarked)
            if m.cost < best.cost { best = (m.cost, [Dot(snap: access[m.source].0, direct: false)]) }
        }
        for d in detachedPaths(near: place, placeEle: placeEle) {
            let fromJoin = legMulti(from: [(d.join, 0)], to: [(b, 0)], allowAll: allowUnmarked).cost
            let cost = d.cost + fromJoin
            if cost < best.cost { best = (cost, [Dot(snap: d.near, direct: false), Dot(snap: d.end, direct: true), Dot(snap: d.join, direct: false)]) }
        }
        return best.dots
    }

    private func straightCost(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D, eleA: Double? = nil, eleB: Double? = nil) -> Double {
        straightLeg(a, b, eleA: eleA, eleB: eleB).0.stats.hours * Router.offTrailFactor
    }

    /// Paths near a place that are not joined to the trail network, each with: where it can be joined
    /// (`join` on the network, at most 80 m from the path's own end `end`), its point nearest to the
    /// place (`near`) and the cost of bridge + path + the straight rest to the place.
    private func detachedPaths(near place: CLLocationCoordinate2D, placeEle: Double?)
        -> [(join: Snap, end: Snap, near: Snap, cost: Double)] {
        var byComponent: [Int32: [Int]] = [:]
        for s in segmentsNear(place, radius: Router.approachRadius) where !inMain[s] { byComponent[component[s], default: []].append(s) }
        var out: [(join: Snap, end: Snap, near: Snap, cost: Double)] = []
        for (_, segs) in byComponent where segs.count < 400 {
            guard let near = nearestPoint(place, on: segs) else { continue }
            var best: (join: Snap, end: Snap, cost: Double)?
            for i in segs {
                for (node, off) in [(nodeA[i], 0.0), (nodeB[i], geomLength(i))] where adj[Int(node)].count == 1 {
                    let end = Snap(segment: i, offset: off, coordinate: point(i, at: off), distance: 0)
                    guard let join = nearestPoint(end.coordinate, radius: 80, where: { self.inMain[$0] }) else { continue }
                    let along = legMulti(from: [(end, 0)], to: [(near, 0)], allowAll: true).cost
                    guard along.isFinite else { continue }
                    let cost = straightCost(join.coordinate, end.coordinate) + along + straightCost(near.coordinate, place, eleB: placeEle)
                    if best == nil || cost < best!.cost { best = (join, end, cost) }
                }
            }
            if let best { out.append((best.join, best.end, near, best.cost)) }
        }
        return out
    }

    private func segmentsNear(_ c: CLLocationCoordinate2D, radius: Double) -> Set<Int> {
        let dLat = radius / Router.ky, dLon = radius / Router.kx
        var out = Set<Int>()
        var lat = c.latitude - dLat
        while lat <= c.latitude + dLat + Router.cellLat {
            var lon = c.longitude - dLon
            while lon <= c.longitude + dLon + Router.cellLon {
                for s in grid[Router.key(min(lat, c.latitude + dLat), min(lon, c.longitude + dLon))] ?? [] { out.insert(Int(s)) }
                lon += Router.cellLon
            }
            lat += Router.cellLat
        }
        return out
    }

    /// Nearest point to `c` on the given segments.
    private func nearestPoint(_ c: CLLocationCoordinate2D, on segs: [Int]) -> Snap? {
        let px = c.longitude * Router.kx, py = c.latitude * Router.ky
        var best: Snap?
        for i in segs {
            let coords = data.segments[i].coordinates
            for j in 1..<coords.count {
                let ax = coords[j - 1].longitude * Router.kx, ay = coords[j - 1].latitude * Router.ky
                let bx = coords[j].longitude * Router.kx, by = coords[j].latitude * Router.ky
                let dx = bx - ax, dy = by - ay
                let len2 = dx * dx + dy * dy
                let t = len2 > 0 ? max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / len2)) : 0
                let qx = ax + t * dx, qy = ay + t * dy
                let d = ((qx - px) * (qx - px) + (qy - py) * (qy - py)).squareRoot()
                if best == nil || d < best!.distance {
                    best = Snap(segment: i, offset: cum[i][j - 1] + t * (cum[i][j] - cum[i][j - 1]),
                                coordinate: CLLocationCoordinate2D(latitude: qy / Router.ky, longitude: qx / Router.kx), distance: d)
                }
            }
        }
        return best
    }

    private func nearestPoint(_ c: CLLocationCoordinate2D, radius: Double, where ok: (Int) -> Bool) -> Snap? {
        nearestPoint(c, on: segmentsNear(c, radius: radius).filter(ok)).flatMap { $0.distance <= radius ? $0 : nil }
    }

    /// Off-trail walking is much slower than on a path – used only to choose between options.
    static let offTrailFactor = 2.5

    /// Whole route through the points in order.
    func route(_ points: [RoutePoint], allowUnmarked: Bool, outAndBack: Bool = false) -> RouteResult {
        var r = RouteResult()
        r.snaps = points.map { p in
            if p.free { return nil }
            return p.poiID != nil ? snap(p.coordinate, radius: Router.approachRadius, preferMain: 400, preferMarked: 30)
                                  : snap(p.coordinate, radius: 60, preferMain: 2)   // stored exactly on its own path
        }
        // off the trails: free points, and places further from a trail than `onTrailDistance`
        // (they are joined by straight lines – where to leave the trail is a visible point of its own)
        let offTrail = points.indices.map { i in
            points[i].free || points[i].poiID.map { id in
                (r.snaps[i]?.distance ?? .infinity) > Router.reach(for: data.poiByID[id]?.type)
            } ?? false
        }
        r.anchors = points.indices.map { i in offTrail[i] ? points[i].coordinate : (r.snaps[i]?.coordinate ?? points[i].coordinate) }
        var dist = 0.0
        var seen = Set<String>()
        var runCoords: [CLLocationCoordinate2D] = []
        var runMarked: Bool?
        func flush() {
            if runCoords.count >= 2, let m = runMarked { r.lines.append(RouteLine(coordinates: runCoords, marked: m, gap: false)) }
            runCoords = []
            runMarked = nil
        }
        func at(_ i: Int) -> CLLocationCoordinate2D { r.anchors[i] }
        r.pointDistances = [0]
        var freeRun: [CLLocationCoordinate2D] = []
        func flushFree() {
            if freeRun.count >= 2 { r.lines.append(RouteLine(coordinates: freeRun, marked: false, gap: false, free: true)) }
            freeRun = []
        }
        for k in 0..<max(points.count - 1, 0) {
            if offTrail[k] || offTrail[k + 1] || points[k].direct {
                // off-trail (or a chosen shortcut): a straight line, elevations from the terrain model
                flush()
                let (leg, smp) = straightLeg(at(k), at(k + 1), eleA: placeEle(points[k]), eleB: placeEle(points[k + 1]))
                r.legs.append(leg)
                for (x, e) in smp { r.profile.append(ProfilePoint(distance: dist + x, elevation: e)) }
                if freeRun.isEmpty { freeRun = [at(k)] }
                freeRun.append(at(k + 1))
                dist += leg.stats.length
                r.offTrailMetres += leg.stats.length
                r.stats.add(leg.stats)
                r.pointDistances.append(dist)
                continue
            }
            flushFree()
            guard let a = r.snaps[k], let b = r.snaps[k + 1] else {
                r.legs.append(RouteLeg(connected: false, coordinates: [points[k].coordinate, points[k + 1].coordinate]))
                flush()
                r.lines.append(RouteLine(coordinates: [points[k].coordinate, points[k + 1].coordinate], marked: false, gap: true))
                r.pointDistances.append(dist)
                continue
            }
            let leg = leg(from: a, to: b, allowAll: allowUnmarked)
            if !leg.connected {
                r.legs.append(leg)
                flush()
                r.lines.append(RouteLine(coordinates: [at(k), at(k + 1)], marked: false, gap: true))
                r.pointDistances.append(dist)
                continue
            }
            for p in leg.pieces {
                let s = data.segments[p.segment]
                let st = stats(p)
                let marked = Router.isMarked(s.kind)
                if runMarked != marked {
                    let last = runCoords.last
                    flush()
                    if let last { runCoords = [last] }
                    runMarked = marked
                }
                let sl = slice(p)
                runCoords += runCoords.isEmpty ? sl : Array(sl.dropFirst())
                r.metresByKind[s.kind, default: 0] += st.length
                if seen.insert(s.id).inserted { r.segmentIDs.append(s.id) }
                for (x, e) in samples(p) {
                    r.profile.append(ProfilePoint(distance: dist + x, elevation: e))
                }
                dist += st.length
            }
            r.legs.append(leg)
            r.stats.add(leg.stats)
            r.pointDistances.append(dist)
        }
        flush()
        flushFree()
        r.outboundLegs = r.legs.count
        r.markerPoints = Array(points.indices)
        if outAndBack && !r.legs.isEmpty {
            // back the same way: the same pieces walked in reverse
            let total = dist
            for leg in r.legs.reversed() {
                var back = RouteLeg()
                back.connected = leg.connected
                back.pieces = leg.pieces.reversed().map { RoutePiece(segment: $0.segment, from: $0.to, to: $0.from) }
                back.coordinates = leg.coordinates.reversed()
                let s = leg.stats
                back.stats = RouteStats(length: s.length, ascent: s.descent, descent: s.ascent,
                                        hours: RouteStats.walkingHours(length: s.length, up: s.descent, down: s.ascent))
                r.legs.append(back)
                r.stats.add(back.stats)
            }
            r.profile += r.profile.reversed().map { ProfilePoint(distance: 2 * total - $0.distance, elevation: $0.elevation) }
            let outbound = r.pointDistances
            for i in stride(from: outbound.count - 2, through: 0, by: -1) {
                r.pointDistances.append(2 * total - outbound[i])
                r.markerPoints.append(i)
            }
            for (k, v) in r.metresByKind { r.metresByKind[k] = 2 * v }
            r.offTrailMetres *= 2
        }
        r.eleMin = r.profile.map(\.elevation).min()
        r.eleMax = r.profile.map(\.elevation).max()
        if r.profile.count > 600 {
            let step = Double(r.profile.count) / 600
            r.profile = stride(from: 0.0, to: Double(r.profile.count), by: step).map { r.profile[Int($0)] } + [r.profile.last!]
        }
        return r
    }

    /// Elevation of a point that is a place with a known height (summits are sharper than the model).
    private func placeEle(_ p: RoutePoint) -> Double? {
        guard let id = p.poiID, let poi = data.poiByID[id] else { return nil }
        return poi.ele
    }

    /// Straight off-trail line: length, climb (from the terrain model, 3 m hysteresis), DIN time.
    func straightLeg(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D, eleA: Double? = nil, eleB: Double? = nil)
        -> (RouteLeg, [(Double, Double)]) {
        let length = Router.metres(a, b)
        let n = max(1, Int((length / 20).rounded(.up)))
        var smp: [(Double, Double)] = []
        for k in 0...n {
            let t = Double(k) / Double(n)
            let c = CLLocationCoordinate2D(latitude: a.latitude + t * (b.latitude - a.latitude), longitude: a.longitude + t * (b.longitude - a.longitude))
            var e = dem?.elevation(c)
            if k == 0, let eleA { e = eleA }
            if k == n, let eleB { e = eleB }
            if let e { smp.append((t * length, e)) }
        }
        var leg = RouteLeg()
        leg.coordinates = [a, b]
        var up = 0.0, down = 0.0
        if smp.count >= 2 { (up, down) = Router.climb(smp.map(\.1)) }
        leg.stats = RouteStats(length: length, ascent: up, descent: down, hours: RouteStats.walkingHours(length: length, up: up, down: down))
        return (leg, smp)
    }

    /// Ascent / descent with 3 m hysteresis (terrain-model wiggles are not climbing).
    static func climb(_ els: [Double], threshold: Double = 3) -> (Double, Double) {
        guard var ref = els.first else { return (0, 0) }
        var up = 0.0, down = 0.0
        for e in els.dropFirst() {
            if e - ref >= threshold { up += e - ref; ref = e } else if ref - e >= threshold { down += ref - e; ref = e }
        }
        if let last = els.last { if last > ref { up += last - ref } else { down += ref - last } }
        return (up, down)
    }

    /// Distance (metres) from `c` to the drawn line of every leg – used to insert a new point
    /// between the two points of the leg it was put on.
    func nearestLeg(_ c: CLLocationCoordinate2D, in result: RouteResult) -> (leg: Int, distance: Double)? {
        var best: (Int, Double)?
        for (i, leg) in result.legs.prefix(result.outboundLegs).enumerated() where leg.connected && leg.coordinates.count >= 2 {
            for k in 1..<leg.coordinates.count {
                let d = Router.distance(c, leg.coordinates[k - 1], leg.coordinates[k])
                if best == nil || d < best!.1 { best = (i, d) }
            }
        }
        return best.map { (leg: $0.0, distance: $0.1) }
    }

    static func distance(_ p: CLLocationCoordinate2D, _ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let px = p.longitude * kx, py = p.latitude * ky
        let ax = a.longitude * kx, ay = a.latitude * ky, bx = b.longitude * kx, by = b.latitude * ky
        let dx = bx - ax, dy = by - ay
        let len2 = dx * dx + dy * dy
        let t = len2 > 0 ? max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / len2)) : 0
        let qx = ax + t * dx - px, qy = ay + t * dy - py
        return (qx * qx + qy * qy).squareRoot()
    }
}

extension Double {
    /// "3 h 25 min" / "45 min"
    nonisolated var hoursText: String {
        let m = Int((self * 60 / 5).rounded()) * 5
        if m < 60 { return "\(max(m, 5)) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}
