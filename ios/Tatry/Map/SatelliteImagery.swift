import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@preconcurrency import MapLibre

/// The satellite base map = national orthophotos, fixed up while their tiles load
/// (MapLibre hands every network response to `didReceiveResponse:` before it uses / caches it):
/// - Polish GUGiK tiles: colour balance per 1:5000 sheet (`sat_pl_balance.json` from
///   data-pipeline/sat_balance.py) – the Polish mosaic is made of differently lit flights (bluish,
///   olive, …) that showed as hard rectangles; the balance matches them to each other and to the
///   Slovak orthophoto and feathers what is left at the seams;
/// - Slovak ZBGIS edge tiles (PNG, transparent outside Slovakia): their outermost pixel is a light
///   fringe that drew a dotted line along the border, it is cut off (the Polish layer below has
///   data there).
nonisolated final class SatelliteImagery: NSObject, MLNNetworkConfigurationDelegate, @unchecked Sendable {
    static let shared = SatelliteImagery()
    private let balance = SheetBalance.loadFromBundle()

    /// Call before the first map view is created.
    static func install() {
        MLNNetworkConfiguration.sharedManager.delegate = shared
    }

    @objc(didReceiveResponse:)
    func didReceive(_ response: MLNNetworkResponse) -> MLNNetworkResponse {
        guard let http = response.response as? HTTPURLResponse, http.statusCode == 200,
              let url = http.url, let host = url.host, let data = response.data else { return response }
        var fixed: Data?
        if host == "mapy.geoportal.gov.pl", url.path.contains("/ORTO/"), let balance {
            fixed = balance.process(data, url: url)
        } else if host == "zbgis.skgeodesy.sk", url.path.contains("/Ortofoto/"), data.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            fixed = Self.trimEdge(png: data)
        }
        if let fixed { response.data = fixed }
        return response
    }

    /// Makes opaque pixels next to transparent ones transparent (1 px).
    static func trimEdge(png: Data) -> Data? {
        guard var img = RGBAImage(data: png, alpha: true) else { return nil }
        let w = img.width, h = img.height
        let alpha = (0..<(w * h)).map { img.pixels[$0 * 4 + 3] }
        var changed = false
        for y in 0..<h {
            for x in 0..<w where alpha[y * w + x] == 255 {
                var edge = false
                for dy in -1...1 where !edge {
                    for dx in -1...1 {
                        let nx = x + dx, ny = y + dy
                        if nx >= 0, ny >= 0, nx < w, ny < h, alpha[ny * w + nx] < 255 { edge = true; break }
                    }
                }
                if edge {
                    let o = (y * w + x) * 4
                    img.pixels[o] = 0; img.pixels[o + 1] = 0; img.pixels[o + 2] = 0; img.pixels[o + 3] = 0
                    changed = true
                }
            }
        }
        return changed ? img.encoded(as: .png) : nil
    }
}

/// Colour balance of the Polish orthophoto: for every 1:5000 sheet (geographic grid) a linear
/// correction per channel plus offset ramps fading in from its edges (seam feathering).
nonisolated struct SheetBalance: Decodable, Sendable {
    let lon0: Double, lat0: Double, dlon: Double, dlat: Double
    let cols: Int, rows: Int
    let cells: [Int]
    /// per sheet: gain r, offset r, gain g, offset g, gain b, offset b
    let transforms: [[Double]]
    let ramp: Double
    /// per sheet: offsets at the west, east, south, north edge (r, g, b each)
    let ramps: [[Double]]

    static func loadFromBundle(_ bundle: Bundle = .main) -> SheetBalance? {
        guard let url = bundle.url(forResource: "sat_pl_balance", withExtension: "json"),
              let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SheetBalance.self, from: d)
    }

    /// Weight of an edge ramp at distance `d` (fraction of the sheet) from that edge.
    func fade(_ d: Double) -> Double {
        let t = min(max(d / ramp, 0), 1)
        return 1 - t * t * (3 - 2 * t)
    }

    /// Re-colours a WMS tile; the area comes from its BBOX (EPSG:3857). nil = leave as is.
    func process(_ data: Data, url: URL) -> Data? {
        guard let bbox = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first(where: { $0.name.uppercased() == "BBOX" })?.value?
                .split(separator: ",").compactMap({ Double($0) }), bbox.count == 4,
              var img = RGBAImage(data: data, alpha: false) else { return nil }
        guard apply(to: &img, minX: bbox[0], minY: bbox[1], maxX: bbox[2], maxY: bbox[3]) else { return nil }
        return img.encoded(as: .jpeg)
    }

    /// Applies the balance to pixels of an image covering the given Web-Mercator box. false = no sheet inside.
    func apply(to img: inout RGBAImage, minX: Double, minY: Double, maxX: Double, maxY: Double) -> Bool {
        let w = img.width, h = img.height
        let r = 6_378_137.0
        var col = [Int](repeating: -1, count: w), fx = [Double](repeating: 0, count: w)
        for x in 0..<w {
            let lon = (minX + (Double(x) + 0.5) / Double(w) * (maxX - minX)) / r * 180 / .pi
            let f = (lon - lon0) / dlon
            let i = Int(floor(f))
            if i >= 0, i < cols { col[x] = i; fx[x] = f - Double(i) }
        }
        var row = [Int](repeating: -1, count: h), fy = [Double](repeating: 0, count: h)
        for y in 0..<h {
            let lat = atan(sinh((maxY - (Double(y) + 0.5) / Double(h) * (maxY - minY)) / r)) * 180 / .pi
            let f = (lat - lat0) / dlat
            let j = Int(floor(f))
            if j >= 0, j < rows { row[y] = j; fy[y] = f - Double(j) }
        }
        guard col.contains(where: { $0 >= 0 }), row.contains(where: { $0 >= 0 }) else { return false }
        let fadeW = fx.map { fade($0) }, fadeE = fx.map { fade(1 - $0) }
        let fadeS = fy.map { fade($0) }, fadeN = fy.map { fade(1 - $0) }
        var touched = false
        img.pixels.withUnsafeMutableBufferPointer { px in
            for y in 0..<h where row[y] >= 0 {
                for x in 0..<w where col[x] >= 0 {
                    let k = cells[row[y] * cols + col[x]]
                    guard k >= 0 else { continue }
                    let o = (y * w + x) * 4
                    let pr = px[o], pg = px[o + 1], pb = px[o + 2]
                    // the WMS no-data (outside Poland) is pure black / white – keep it
                    if max(pr, pg, pb) <= 6 || min(pr, pg, pb) >= 250 { continue }
                    let t = transforms[k], rp = ramps[k]
                    for c in 0..<3 {
                        var v = t[2 * c] * Double(px[o + c]) + t[2 * c + 1]
                        v += fadeW[x] * rp[c] + fadeE[x] * rp[3 + c] + fadeS[y] * rp[6 + c] + fadeN[y] * rp[9 + c]
                        px[o + c] = UInt8(min(max(v.rounded(), 0), 255))
                    }
                    touched = true
                }
            }
        }
        return touched
    }
}

/// 8-bit RGBA pixels of a decoded tile (premultiplied alpha, rows from the top).
nonisolated struct RGBAImage {
    let width: Int
    let height: Int
    var pixels: [UInt8]
    let alpha: Bool

    init(width: Int, height: Int, pixels: [UInt8], alpha: Bool) {
        self.width = width
        self.height = height
        self.pixels = pixels
        self.alpha = alpha
    }

    init?(data: Data, alpha: Bool) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: info) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        self.init(width: w, height: h, pixels: buf, alpha: alpha)
    }

    func encoded(as type: UTType) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        guard let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                               space: space, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider,
                               decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
