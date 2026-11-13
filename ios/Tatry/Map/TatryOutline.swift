import CoreLocation
import Foundation

/// Outline of the Tatras (national parks TANAP + TPN, +500 m) shipped as outline.geojson.
/// The map only shows what is inside; the camera may not wander off to the plain paper around.
struct TatryOutline {
    static let shared = TatryOutline.load()

    /// rings in local metres (equirectangular around the Tatras)
    private let rings: [[SIMD2<Double>]]

    private static let lat0 = 49.2, lon0 = 19.95
    private static let ky = 111_195.0
    private static let kx = 111_195.0 * cos(lat0 * .pi / 180)

    private static func xy(_ c: CLLocationCoordinate2D) -> SIMD2<Double> {
        SIMD2((c.longitude - lon0) * kx, (c.latitude - lat0) * ky)
    }

    private static func load() -> TatryOutline {
        guard let url = Bundle.main.url(forResource: "outline", withExtension: "geojson"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = json["features"] as? [[String: Any]] else { return TatryOutline(rings: []) }
        var rings: [[SIMD2<Double>]] = []
        for f in features {
            guard let props = f["properties"] as? [String: Any], props["role"] as? String == "edge",
                  let geom = f["geometry"] as? [String: Any],
                  let lines = geom["coordinates"] as? [[[Double]]] else { continue }
            for line in lines {
                rings.append(line.compactMap { $0.count >= 2 ? xy(CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0])) : nil })
            }
        }
        return TatryOutline(rings: rings)
    }

    var isEmpty: Bool { rings.isEmpty }

    func contains(_ c: CLLocationCoordinate2D) -> Bool {
        let p = Self.xy(c)
        var inside = false
        for ring in rings where ring.count > 2 {
            var j = ring.count - 1
            for i in 0..<ring.count {
                let a = ring[i], b = ring[j]
                if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x {
                    inside.toggle()
                }
                j = i
            }
        }
        return inside
    }

    /// 0 inside the Tatras, otherwise metres to the nearest edge
    func distance(to c: CLLocationCoordinate2D) -> Double {
        if rings.isEmpty || contains(c) { return 0 }
        let p = Self.xy(c)
        var best = Double.greatestFiniteMagnitude
        for ring in rings {
            for i in 1..<max(ring.count, 1) {
                let a = ring[i - 1], b = ring[i], d = b - a
                let len2 = (d * d).sum()
                let t = len2 > 0 ? max(0, min(1, ((p - a) * d).sum() / len2)) : 0
                let q = a + d * t - p
                best = min(best, (q * q).sum().squareRoot())
            }
        }
        return best
    }

    /// Bounding box of the Tatras (lat/lon). The map centre stays inside it: a rectangle has straight
    /// edges, so panning along the edge glides smoothly (the jagged outline made it stutter).
    var bounds: (south: Double, west: Double, north: Double, east: Double) {
        let all = rings.flatMap { $0 }
        guard !all.isEmpty else { return (49.07, 19.52, 49.34, 20.38) }
        let xs = all.map(\.x), ys = all.map(\.y)
        return (ys.min()! / Self.ky + Self.lat0, xs.min()! / Self.kx + Self.lon0,
                ys.max()! / Self.ky + Self.lat0, xs.max()! / Self.kx + Self.lon0)
    }

    /// The map centre put back into the bounding box (nil = it is inside).
    func clamp(_ c: CLLocationCoordinate2D) -> CLLocationCoordinate2D? {
        let b = Self.cachedBounds
        let lat = min(max(c.latitude, b.south), b.north), lon = min(max(c.longitude, b.west), b.east)
        return lat == c.latitude && lon == c.longitude ? nil : CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    private static let cachedBounds = TatryOutline.shared.bounds
}
