import Foundation
import CoreLocation

/// Minimal GPX reader: track points (or route points) + the track name.
nonisolated final class GPXReader: NSObject, XMLParserDelegate {
    struct Track {
        var name: String?
        var points: [CLLocationCoordinate2D]
    }

    private var trk: [CLLocationCoordinate2D] = []
    private var rte: [CLLocationCoordinate2D] = []
    private var name: String?
    private var text = ""
    private var depthName = false

    static func read(_ data: Data) -> Track? {
        let r = GPXReader()
        let p = XMLParser(data: data)
        p.delegate = r
        guard p.parse() || !r.trk.isEmpty || !r.rte.isEmpty else { return nil }
        let pts = r.trk.isEmpty ? r.rte : r.trk
        return pts.count >= 2 ? Track(name: r.name, points: pts) : nil
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        let el = element.lowercased()
        if el == "trkpt" || el == "rtept", let la = attributes["lat"].flatMap(Double.init), let lo = attributes["lon"].flatMap(Double.init) {
            let c = CLLocationCoordinate2D(latitude: la, longitude: lo)
            if el == "trkpt" { trk.append(c) } else { rte.append(c) }
        }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        // first <name> inside <trk>/<rte>/<metadata> – good enough for a title
        if element.lowercased() == "name", name == nil {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { name = t }
        }
    }

    /// Douglas–Peucker in metres; raises the tolerance until at most `maxPoints` remain.
    static func simplify(_ pts: [CLLocationCoordinate2D], tolerance: Double = 6, maxPoints: Int = 400) -> [CLLocationCoordinate2D] {
        guard pts.count > 2 else { return pts }
        var tol = tolerance
        while true {
            var keep = [Bool](repeating: false, count: pts.count)
            keep[0] = true
            keep[pts.count - 1] = true
            var stack = [(0, pts.count - 1)]
            while let (a, b) = stack.popLast() {
                guard b > a + 1 else { continue }
                var best = -1.0, idx = a
                for i in (a + 1)..<b {
                    let d = Router.distance(pts[i], pts[a], pts[b])
                    if d > best { best = d; idx = i }
                }
                if best > tol {
                    keep[idx] = true
                    stack.append((a, idx))
                    stack.append((idx, b))
                }
            }
            let out = pts.indices.filter { keep[$0] }.map { pts[$0] }
            if out.count <= maxPoints { return out }
            tol *= 1.5
        }
    }
}

extension AppModel {
    /// Opens a GPX track in the planner: start and end as numbered points, the track itself as
    /// shape points joined by straight lines – edit it (move / delete / trim) and save it as a route.
    func importGPX(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let track = GPXReader.read(data) else {
            show(toast: String(localized: "Soubor GPX se nepodařilo přečíst."))
            selectedTab = .map
            return
        }
        let pts = GPXReader.simplify(track.points)
        var plan = RoutePlan()
        plan.name = track.name ?? url.deletingPathExtension().lastPathComponent
        plan.dirty = true
        plan.points = pts.enumerated().map { i, c in
            let end = i == 0 || i == pts.count - 1
            let place = end ? self.data?.nearestPlace(to: c, within: 60) : nil
            return RoutePoint(lat: c.latitude, lon: c.longitude, poiID: place?.id, name: place?.displayName, free: true, shape: !end)
        }
        selection = nil
        self.plan = plan
        selectedTab = .map
        focusOnPlan()
        show(toast: String(localized: "GPX načteno (\(pts.count) bodů) – uprav a ulož"))
    }
}
