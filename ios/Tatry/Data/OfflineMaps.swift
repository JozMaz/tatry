import Foundation
import Network
import ImageIO
import CoreGraphics
import UIKit
@preconcurrency import MapLibre

/// Offline maps. What the app ships (trails, peaks, contours, LIDAR relief, glyphs) works without
/// internet anyway; the rest of the map comes from servers and can be downloaded on request:
/// - "base": OpenFreeMap vector tiles (forest, meadows, water, villages, roads) + the coarse global
///   relief used when zoomed out (AWS Terrain Tiles);
/// - "satellite": the national orthophotos (ZBGIS Slovakia, GUGiK Poland), up to zoom 16 or 17.
/// Tiles are stored as files in Application Support/OfflineMaps/<source>/<z>/<x>/<y> (not purged by
/// iOS, not in backups). `OfflineTileProtocol` sits in MapLibre's URL session: a request for a tile
/// that is on the phone is answered from the file, anything else goes to the network as before.

// MARK: - Sources and tiles

nonisolated enum OfflineSource: String, CaseIterable, Sendable {
    case omt, dem, satSK = "sat-sk", satPL = "sat-pl"

    /// source id in TatryStyle.json
    var styleID: String {
        switch self {
        case .omt: "omt"
        case .dem: "dem"
        case .satSK: "satellite-sk"
        case .satPL: "satellite-pl"
        }
    }

    var isSatellite: Bool { self == .satSK || self == .satPL }

    /// Which stored tile a map request is for (nil = not a tile we keep offline).
    static func tile(for url: URL) -> OfflineTile? {
        guard let host = url.host else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        switch host {
        case "tiles.openfreemap.org":
            // /planet/<version>/z/x/y.pbf
            guard parts.count == 5, parts[0] == "planet", let z = Int(parts[2]), let x = Int(parts[3]),
                  let y = Int(parts[4].split(separator: ".").first ?? "") else { return nil }
            return OfflineTile(source: .omt, z: z, x: x, y: y)
        case "s3.amazonaws.com":
            // /elevation-tiles-prod/terrarium/z/x/y.png
            guard parts.count == 5, parts[1] == "terrarium", let z = Int(parts[2]), let x = Int(parts[3]),
                  let y = Int(parts[4].split(separator: ".").first ?? "") else { return nil }
            return OfflineTile(source: .dem, z: z, x: x, y: y)
        case "zbgis.skgeodesy.sk":
            // /zbgis/rest/services/Ortofoto/MapServer/tile/z/y/x
            guard parts.contains("Ortofoto"), let i = parts.firstIndex(of: "tile"), parts.count == i + 4,
                  let z = Int(parts[i + 1]), let y = Int(parts[i + 2]), let x = Int(parts[i + 3]) else { return nil }
            return OfflineTile(source: .satSK, z: z, x: x, y: y)
        case "mapy.geoportal.gov.pl":
            // WMS GetMap – the tile follows from its BBOX (Web Mercator)
            guard url.path.contains("/ORTO/"),
                  let b = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .first(where: { $0.name.uppercased() == "BBOX" })?.value?
                    .split(separator: ",").compactMap({ Double($0) }), b.count == 4, b[2] > b[0] else { return nil }
            let world = 2 * OfflineTile.mercatorHalf, w = b[2] - b[0]
            let z = Int(log2(world / w).rounded())
            let x = Int(((b[0] + OfflineTile.mercatorHalf) / w).rounded())
            let y = Int(((OfflineTile.mercatorHalf - b[3]) / w).rounded())
            return OfflineTile(source: .satPL, z: z, x: x, y: y)
        default:
            return nil
        }
    }
}

nonisolated struct OfflineTile: Hashable, Sendable {
    static let mercatorHalf = 20_037_508.342789244

    let source: OfflineSource
    let z: Int
    let x: Int
    let y: Int

    var parent: OfflineTile { OfflineTile(source: source, z: z - 1, x: x >> 1, y: y >> 1) }

    /// "minX,minY,maxX,maxY" in EPSG:3857
    var mercatorBBox: String {
        let s = 2 * Self.mercatorHalf / Double(1 << z)
        return String(format: "%.6f,%.6f,%.6f,%.6f", -Self.mercatorHalf + Double(x) * s, Self.mercatorHalf - Double(y + 1) * s,
                      -Self.mercatorHalf + Double(x + 1) * s, Self.mercatorHalf - Double(y) * s)
    }

    var centre: (lat: Double, lon: Double) {
        let n = Double(1 << z)
        let lon = (Double(x) + 0.5) / n * 360 - 180
        let lat = atan(sinh(.pi * (1 - 2 * (Double(y) + 0.5) / n))) * 180 / .pi
        return (lat, lon)
    }

    static func x(_ lon: Double, _ z: Int) -> Int { Int(floor((lon + 180) / 360 * Double(1 << z))) }
    static func y(_ lat: Double, _ z: Int) -> Int {
        Int(floor((1 - asinh(tan(lat * .pi / 180)) / .pi) / 2 * Double(1 << z)))
    }
}

// MARK: - Files on the phone

nonisolated enum OfflineStore {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("OfflineMaps", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }()

    static func path(_ t: OfflineTile) -> String { root.path + "/\(t.source.rawValue)/\(t.z)/\(t.x)/\(t.y)" }
    static var tileJSONPath: String { root.path + "/omt/tilejson.json" }

    /// The stored file that answers a map request (nil = not on the phone). An empty file = the
    /// server has no imagery there.
    static func file(for url: URL) -> String? {
        if url.host == "tiles.openfreemap.org", url.path == "/planet" || url.path == "/planet/" {
            return FileManager.default.fileExists(atPath: tileJSONPath) ? tileJSONPath : nil
        }
        guard let t = OfflineSource.tile(for: url) else { return nil }
        let p = path(t)
        return FileManager.default.fileExists(atPath: p) ? p : nil
    }

    static func size(_ p: String) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: p))?[.size].flatMap { ($0 as? NSNumber)?.intValue }
    }

    static func write(_ data: Data, to p: String) throws {
        let url = URL(fileURLWithPath: p)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    static func remove(_ source: OfflineSource) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(source.rawValue, isDirectory: true))
    }
}

/// Answers MapLibre's requests for downloaded tiles from the files.
nonisolated final class OfflineTileProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        guard let url = request.url, url.scheme == "https" else { return false }
        return OfflineStore.file(for: url) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let path = OfflineStore.file(for: url) else {
            client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
            return
        }
        let data = FileManager.default.contents(atPath: path) ?? Data()
        let type = path.hasSuffix(".json") ? "application/json" : (url.host == "tiles.openfreemap.org" ? "application/x-protobuf" : "image/*")
        let response = HTTPURLResponse(url: url, statusCode: data.isEmpty ? 404 : 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": type, "Cache-Control": "max-age=86400"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !data.isEmpty { client?.urlProtocol(self, didLoad: data) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - What to download

/// The tile URLs, taken from the map style itself (one source of truth).
nonisolated struct OfflineTemplates: Sendable {
    let tileJSON: URL
    let dem: String
    let satSK: String
    let satPL: String
    /// the style's `bounds` per source (west, south, east, north): the map never asks for tiles
    /// outside them – and the servers refuse them
    var bounds: [OfflineSource: [Double]] = [:]

    func covers(_ t: OfflineTile) -> Bool {
        guard let b = bounds[t.source], b.count == 4 else { return true }
        let n = Double(1 << t.z)
        let west = Double(t.x) / n * 360 - 180, east = Double(t.x + 1) / n * 360 - 180
        let lat = { (y: Int) in atan(sinh(.pi * (1 - 2 * Double(y) / n))) * 180 / .pi }
        let north = lat(t.y), south = lat(t.y + 1)
        return east > b[0] && west < b[2] && north > b[1] && south < b[3]
    }

    static func fromBundledStyle(_ bundle: Bundle = .main) -> OfflineTemplates? {
        guard let url = bundle.url(forResource: "TatryStyle", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sources = json["sources"] as? [String: [String: Any]] else { return nil }
        func tiles(_ id: String) -> String? { (sources[id]?["tiles"] as? [String])?.first }
        guard let tj = (sources["omt"]?["url"] as? String).flatMap(URL.init(string:)),
              let dem = tiles("dem"), let sk = tiles("satellite-sk"), let pl = tiles("satellite-pl") else { return nil }
        var t = OfflineTemplates(tileJSON: tj, dem: dem, satSK: sk, satPL: pl)
        for src in OfflineSource.allCases {
            if let b = (sources[src.styleID]?["bounds"] as? [NSNumber])?.map(\.doubleValue) { t.bounds[src] = b }
        }
        return t
    }

    func url(for t: OfflineTile, omt: String) -> URL? {
        let template: String
        switch t.source {
        case .omt: template = omt
        case .dem: template = dem
        case .satSK: template = satSK
        case .satPL: template = satPL
        }
        let s = template.replacingOccurrences(of: "{z}", with: String(t.z))
            .replacingOccurrences(of: "{x}", with: String(t.x))
            .replacingOccurrences(of: "{y}", with: String(t.y))
            .replacingOccurrences(of: "{bbox-epsg-3857}", with: t.mercatorBBox)
        return URL(string: s)
    }
}

/// Tiles to download, level by level (lower zoom first – a satellite tile whose parent has no imagery
/// is skipped).
nonisolated struct OfflinePlan: Sendable {
    struct Box: Sendable { let south, west, north, east: Double }

    let levels: [[OfflineTile]]
    var count: Int { levels.reduce(0) { $0 + $1.count } }

    /// tiles covering what can be on screen at `displayZoom` while the map centre stays in `box`
    /// (half a tall phone screen around it, with some reserve)
    static func area(_ source: OfflineSource, z: Int, displayZoom: Double, box: Box) -> [OfflineTile] {
        let span = 360 / pow(2, displayZoom)
        let dLat = 1.3 * 466 / 512 * span * cos(49.2 * .pi / 180), dLon = 1.3 * 215 / 512 * span
        let x0 = OfflineTile.x(box.west - dLon, z), x1 = OfflineTile.x(box.east + dLon, z)
        let y0 = OfflineTile.y(box.north + dLat, z), y1 = OfflineTile.y(box.south - dLat, z)
        return (x0...x1).flatMap { x in (y0...y1).map { OfflineTile(source: source, z: z, x: x, y: $0) } }
    }

    /// Our map: vector tiles z8–14 (512 px, shown from zoom 8.2) + global relief z9–11 (256 px).
    static func base(box: Box) -> OfflinePlan {
        var levels: [[OfflineTile]] = []
        for z in 8...14 { levels.append(area(.omt, z: z, displayZoom: max(Double(z), 8.2), box: box)) }
        for z in 9...11 { levels.append(area(.dem, z: z, displayZoom: max(Double(z - 1), 8.2), box: box)) }
        return OfflinePlan(levels: levels)
    }

    /// Satellite: both orthophotos; from zoom 14 only near the Tatras (`keep14` = the zoom 14 tiles
    /// to keep, the finer levels are their children).
    static func satellite(box: Box, maxZoom: Int, keep14: Set<OfflineTile>) -> OfflinePlan {
        var levels: [[OfflineTile]] = []
        var positions: [OfflineTile] = []
        for z in 9...maxZoom {
            if z <= 14 {
                positions = area(.satSK, z: z, displayZoom: max(Double(z - 1), 8.2), box: box)
                if z == 14 { positions = positions.filter(keep14.contains) }
            } else {
                positions = positions.flatMap { p in
                    [(0, 0), (1, 0), (0, 1), (1, 1)].map { OfflineTile(source: .satSK, z: z, x: p.x * 2 + $0.0, y: p.y * 2 + $0.1) }
                }
            }
            levels.append(positions.flatMap { [$0, OfflineTile(source: .satPL, z: $0.z, x: $0.x, y: $0.y)] })
        }
        return OfflinePlan(levels: levels)
    }
}

/// Recognises satellite tiles with no imagery: Slovak ones are transparent outside Slovakia, the
/// Polish WMS is pure black / white outside Poland.
nonisolated enum OfflineImagery {
    static func isEmpty(_ data: Data, source: OfflineSource) -> Bool {
        guard source.isSatellite,
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                     kCGImageSourceThumbnailMaxPixelSize: 32] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return false }
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return false }
        for i in 0..<(w * h) {
            let r = px[i * 4], g = px[i * 4 + 1], b = px[i * 4 + 2], a = px[i * 4 + 3]
            if source == .satSK {
                if a != 0 { return false }
            } else if a != 0, max(r, g, b) > 6, min(r, g, b) < 250 {
                return false
            }
        }
        return true
    }
}

// MARK: - Downloading

nonisolated struct OfflineProgress: Sendable, Equatable {
    var done = 0
    var total = 0
    var bytes: Int64 = 0
    var failed = 0
    var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }
}

nonisolated final class OfflineDownloader: Sendable {
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpMaximumConnectionsPerHost = 6
        c.timeoutIntervalForRequest = 30
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    enum Fetch: Sendable { case stored(Int64, empty: Bool), failed }

    /// The OpenFreeMap tile URL (it has a data version in it), from the stored or a fresh TileJSON.
    func omtTemplate(_ templates: OfflineTemplates, refresh: Bool) async -> String? {
        func parse(_ d: Data) -> String? {
            ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["tiles"].flatMap { ($0 as? [String])?.first }
        }
        if !refresh, let d = FileManager.default.contents(atPath: OfflineStore.tileJSONPath), let t = parse(d) { return t }
        guard let (d, r) = try? await session.data(from: templates.tileJSON), (r as? HTTPURLResponse)?.statusCode == 200,
              let t = parse(d) else { return nil }
        try? OfflineStore.write(d, to: OfflineStore.tileJSONPath)
        return t
    }

    func run(_ plan: OfflinePlan, templates: OfflineTemplates, omt: String, force: Bool,
             report: @escaping @Sendable (OfflineProgress) -> Void) async -> OfflineProgress {
        var p = OfflineProgress(total: plan.count)
        var emptyBefore = Set<OfflineTile>()
        var lastReport = Date.distantPast
        for level in plan.levels {
            if Task.isCancelled { break }
            var empty = Set<OfflineTile>()
            var queue: [OfflineTile] = []
            for t in level {
                if !templates.covers(t) {
                    p.done += 1              // outside the source's area: the map never asks for it
                    continue
                }
                if t.source.isSatellite, emptyBefore.contains(t.parent) {
                    empty.insert(t)          // no imagery in the parent → none here
                    p.done += 1
                    continue
                }
                if !force, let size = OfflineStore.size(OfflineStore.path(t)) {
                    if size == 0 { empty.insert(t) }
                    p.done += 1
                    p.bytes += Int64(size)
                    continue
                }
                queue.append(t)
            }
            await withTaskGroup(of: (OfflineTile, Fetch).self) { group in
                var next = 0
                func add() {
                    guard next < queue.count, !Task.isCancelled else { return }
                    let t = queue[next]
                    next += 1
                    let url = templates.url(for: t, omt: omt)
                    group.addTask { (t, await self.fetch(t, url: url)) }
                }
                for _ in 0..<8 { add() }
                while let (t, r) = await group.next() {
                    switch r {
                    case .stored(let n, let isEmpty):
                        p.bytes += n
                        if isEmpty { empty.insert(t) }
                    case .failed:
                        p.failed += 1
                    }
                    p.done += 1
                    if Date().timeIntervalSince(lastReport) > 0.25 {
                        lastReport = Date()
                        report(p)
                    }
                    add()
                }
            }
            emptyBefore = empty
        }
        report(p)
        return p
    }

    private func fetch(_ t: OfflineTile, url: URL?) async -> Fetch {
        guard let url else { return .failed }
        let path = OfflineStore.path(t)
        for attempt in 0..<3 {
            if Task.isCancelled { return .failed }
            if let (data, resp) = try? await session.data(from: url), let http = resp as? HTTPURLResponse {
                if http.statusCode == 404 || http.statusCode == 204 {
                    try? OfflineStore.write(Data(), to: path)
                    return .stored(0, empty: true)
                }
                let mime = http.mimeType ?? ""
                if http.statusCode == 200, !data.isEmpty, !t.source.isSatellite || mime.hasPrefix("image/") {
                    if OfflineImagery.isEmpty(data, source: t.source) {
                        try? OfflineStore.write(Data(), to: path)
                        return .stored(0, empty: true)
                    }
                    guard (try? OfflineStore.write(data, to: path)) != nil else { return .failed }
                    return .stored(Int64(data.count), empty: false)
                }
            }
            try? await Task.sleep(for: .seconds(1 + 2 * attempt))
        }
        return .failed
    }
}

// MARK: - State for the app

@Observable
final class OfflineMaps {
    enum Pack: String, CaseIterable, Identifiable, Sendable {
        case base, satellite
        var id: String { rawValue }
        var sources: [OfflineSource] { self == .base ? [.omt, .dem] : [.satSK, .satPL] }
    }

    struct Manifest: Codable, Equatable {
        var date: Date
        var bytes: Int64
        var failed: Int
        var complete: Bool
        var maxZoom: Int?
    }

    private(set) var manifests: [Pack: Manifest] = [:]
    private(set) var progress: [Pack: OfflineProgress] = [:]
    private var tasks: [Pack: Task<Void, Never>] = [:]
    /// detail of the satellite download: 16 (basic) or 17 (detailed)
    var satelliteZoom: Int {
        didSet { UserDefaults.standard.set(satelliteZoom, forKey: "offlineSatelliteZoom") }
    }
    private(set) var online = true
    /// mobile data (or a hotspot)
    private(set) var expensive = false
    private let monitor = NWPathMonitor()
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init() {
        let z = UserDefaults.standard.integer(forKey: "offlineSatelliteZoom")
        satelliteZoom = z == 17 ? 17 : 16
        for p in Pack.allCases {
            if let d = try? Data(contentsOf: manifestURL(p)), let m = try? JSONDecoder().decode(Manifest.self, from: d) { manifests[p] = m }
        }
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied, expensive = path.isExpensive
            Task { @MainActor [weak self] in
                self?.online = online
                self?.expensive = expensive
            }
        }
        monitor.start(queue: DispatchQueue(label: "offline-maps.network"))
    }

    /// Puts the offline tiles into MapLibre's URL session – before the first map view is created.
    static func install() {
        let config: URLSessionConfiguration = MLNNetworkConfiguration.sharedManager.sessionConfiguration
        let copy = (config.copy() as? URLSessionConfiguration) ?? .default
        copy.protocolClasses = [OfflineTileProtocol.self] + (copy.protocolClasses ?? [])
        MLNNetworkConfiguration.sharedManager.sessionConfiguration = copy
    }

    func isDownloading(_ p: Pack) -> Bool { tasks[p] != nil }
    func isReady(_ p: Pack) -> Bool { manifests[p]?.complete == true }
    var totalBytes: Int64 { manifests.values.reduce(0) { $0 + $1.bytes } }

    private static var box: OfflinePlan.Box {
        let b = TatryOutline.shared.bounds
        return .init(south: b.south, west: b.west, north: b.north, east: b.east)
    }

    func plan(_ p: Pack) -> OfflinePlan {
        switch p {
        case .base:
            return .base(box: Self.box)
        case .satellite:
            // zoom 14 tiles (2.4 × 1.6 km) whose centre is within 3 km of the Tatras outline
            let outline = TatryOutline.shared
            let keep = Set(OfflinePlan.area(.satSK, z: 14, displayZoom: 13, box: Self.box).filter { t in
                let c = t.centre
                return outline.distance(to: .init(latitude: c.lat, longitude: c.lon)) < 3_000
            })
            return .satellite(box: Self.box, maxZoom: satelliteZoom, keep14: keep)
        }
    }

    /// rough size before downloading (typical tile sizes of these servers)
    func estimate(_ p: Pack) -> Int64 {
        let plan = plan(p)
        switch p {
        case .base:
            let omt = plan.levels.flatMap { $0 }.filter { $0.source == .omt }.count
            return Int64(omt) * 30_000 + Int64(plan.count - omt) * 110_000
        case .satellite:
            return Int64(plan.count / 2) * 28_000
        }
    }

    func start(_ p: Pack, refresh: Bool = false) {
        guard tasks[p] == nil, let templates = OfflineTemplates.fromBundledStyle() else { return }
        let plan = plan(p)
        let zoom = p == .satellite ? satelliteZoom : nil
        progress[p] = OfflineProgress(total: plan.count)
        keepAwake(true)
        tasks[p] = Task { [weak self] in
            let downloader = OfflineDownloader()
            var omt = ""
            if p == .base {
                guard let t = await downloader.omtTemplate(templates, refresh: refresh) else {
                    self?.finish(p, result: OfflineProgress(total: plan.count, failed: plan.count), zoom: zoom)
                    return
                }
                omt = t
            }
            let result = await downloader.run(plan, templates: templates, omt: omt, force: refresh) { [weak self] pr in
                Task { @MainActor [weak self] in if self?.tasks[p] != nil { self?.progress[p] = pr } }
            }
            self?.finish(p, result: result, zoom: zoom)
        }
    }

    func cancel(_ p: Pack) {
        tasks[p]?.cancel()
    }

    func delete(_ p: Pack) {
        tasks[p]?.cancel()
        tasks[p] = nil
        progress[p] = nil
        p.sources.forEach(OfflineStore.remove)
        if p == .base { try? FileManager.default.removeItem(atPath: OfflineStore.tileJSONPath) }
        try? FileManager.default.removeItem(at: manifestURL(p))
        manifests[p] = nil
        keepAwake(!tasks.isEmpty)
    }

    private func finish(_ p: Pack, result: OfflineProgress, zoom: Int?) {
        let complete = result.done == result.total && result.failed == 0
        let m = Manifest(date: .now, bytes: result.bytes, failed: result.total - result.done + result.failed, complete: complete, maxZoom: zoom)
        if result.bytes > 0 || complete {
            manifests[p] = m
            if let d = try? JSONEncoder().encode(m) { try? d.write(to: manifestURL(p), options: .atomic) }
        }
        tasks[p] = nil
        progress[p] = nil
        keepAwake(!tasks.isEmpty)
    }

    private func manifestURL(_ p: Pack) -> URL { OfflineStore.root.appendingPathComponent("\(p.rawValue).json") }

    /// the screen stays on while downloading (it runs only with the app open) + a little time to
    /// finish when the app goes to the background
    private func keepAwake(_ on: Bool) {
        UIApplication.shared.isIdleTimerDisabled = on
        if on, backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "offline-maps") { [weak self] in
                guard let self else { return }
                UIApplication.shared.endBackgroundTask(self.backgroundTask)
                self.backgroundTask = .invalid
            }
        } else if !on, backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }
}
