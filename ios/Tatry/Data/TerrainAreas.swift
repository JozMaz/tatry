import CoreLocation
import Foundation

/// Areas of named gullies (terrain_areas.geojson from data-pipeline/terrain_areas.py – drainage basins
/// on the LIDAR model). The app only needs their extent here: tapping a gully zooms to all of it; the map
/// draws the shape itself.
nonisolated final class TerrainAreas: Sendable {
    /// place id → south-west and north-east corner
    let bounds: [String: (sw: CLLocationCoordinate2D, ne: CLLocationCoordinate2D)]

    init(data: Data) {
        var out: [String: (sw: CLLocationCoordinate2D, ne: CLLocationCoordinate2D)] = [:]
        if let fc = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let feats = fc["features"] as? [[String: Any]] {
            for f in feats {
                guard let id = (f["properties"] as? [String: Any])?["id"] as? String, let g = f["geometry"] as? [String: Any] else { continue }
                let pts = g["type"] as? String == "Polygon" ? ((g["coordinates"] as? [[[Double]]])?.first ?? []) : []
                guard let first = pts.first, first.count >= 2 else { continue }
                var minLon = first[0], maxLon = first[0], minLat = first[1], maxLat = first[1]
                for p in pts where p.count >= 2 {
                    minLon = min(minLon, p[0]); maxLon = max(maxLon, p[0]); minLat = min(minLat, p[1]); maxLat = max(maxLat, p[1])
                }
                out[id] = (CLLocationCoordinate2D(latitude: minLat, longitude: minLon), CLLocationCoordinate2D(latitude: maxLat, longitude: maxLon))
            }
        }
        bounds = out
    }

    static func loadFromBundle(_ bundle: Bundle = .main) -> TerrainAreas? {
        guard let url = bundle.url(forResource: "terrain_areas", withExtension: "geojson"), let d = try? Data(contentsOf: url) else { return nil }
        return TerrainAreas(data: d)
    }
}
