import CoreGraphics
import CoreLocation
import Foundation
import UIKit

/// Steep terrain of the Tatras for the avalanche layer (aval_terrain.bin from the data pipeline,
/// avalanche_terrain.py): per ~38 m cell the slope class (30–35°, 35–40°, 40°+), the aspect, the
/// avalanche warning region (EAWS) and the elevation. Combined with today's bulletins it shows where
/// an avalanche problem applies: the cell's region has a valid bulletin with a problem whose elevation
/// band and aspects match the cell. Colour = danger level at that elevation, strength = steepness.
nonisolated final class AvalancheTerrain: Sendable {
    let width: Int
    let height: Int
    private let x0: Double, y1: Double, res: Double
    /// slope class | aspect << 2 | region << 5
    private let classes: [UInt8]
    /// (metres − 500) / 10
    private let elevations: [UInt8]
    private static let rMerc = 20_037_508.342789244

    /// region codes of the file → EAWS region ids of the bulletins
    static let regions: [UInt8: String] = [1: "SK-01", 2: "SK-02", 3: "SK-03", 4: "PL-12"]
    static let aspects = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
    /// the treeline in the Tatras – bulletins sometimes give it instead of a height
    static let treeline = 1550

    init?(data: Data) {
        guard data.count > 36, data.prefix(4) == Data("TAVT".utf8) else { return nil }
        func u32(_ o: Int) -> Int { Int(data.subdata(in: o..<o + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian) }
        func f64(_ o: Int) -> Double { Double(bitPattern: data.subdata(in: o..<o + 8).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }.littleEndian) }
        let w = u32(4), h = u32(8)
        guard let raw = try? (data.subdata(in: 36..<data.count) as NSData).decompressed(using: .zlib) as Data, raw.count == 2 * w * h else { return nil }
        width = w
        height = h
        x0 = f64(12)
        y1 = f64(20)
        res = f64(28)
        classes = [UInt8](raw.prefix(w * h))
        elevations = [UInt8](raw.suffix(w * h))
    }

    /// for tests: a grid made in code
    init(width: Int, height: Int, x0: Double, y1: Double, res: Double, classes: [UInt8], elevations: [UInt8]) {
        self.width = width; self.height = height; self.x0 = x0; self.y1 = y1; self.res = res
        self.classes = classes; self.elevations = elevations
    }

    static func loadFromBundle(_ bundle: Bundle = .main) -> AvalancheTerrain? {
        guard let url = bundle.url(forResource: "aval_terrain", withExtension: "bin"), let d = try? Data(contentsOf: url) else { return nil }
        return AvalancheTerrain(data: d)
    }

    /// corners of the grid for the map's image source
    var bounds: (north: Double, south: Double, west: Double, east: Double) {
        func lat(_ y: Double) -> Double { (2 * atan(exp(y / Self.rMerc * .pi)) - .pi / 2) * 180 / .pi }
        func lon(_ x: Double) -> Double { x / Self.rMerc * 180 }
        return (lat(y1), lat(y1 - Double(height) * res), lon(x0), lon(x0 + Double(width) * res))
    }

    // MARK: - What applies where

    /// The rule for one region, from its bulletin: for an elevation and aspect → the danger level
    /// shown there, or nil (no avalanche problem there).
    struct Rule: Sendable {
        let ratings: [(lower: Int, upper: Int, level: Int)]
        let problems: [(lower: Int, upper: Int, aspects: Set<String>)]

        init(_ b: AvalancheBulletin) {
            func range(_ band: AvalancheBulletin.Band) -> (Int, Int) {
                func m(_ bound: AvalancheBulletin.Bound?, _ fallback: Int) -> Int {
                    switch bound {
                    case .metres(let v)?: v
                    case .treeline?: AvalancheTerrain.treeline
                    case nil: fallback
                    }
                }
                return (m(band.lower, Int.min), m(band.upper, Int.max))
            }
            ratings = b.ratings.filter { $0.level.rawValue >= 1 }.map { let r = range($0.band); return (r.0, r.1, $0.level.rawValue) }
            problems = b.problems.map { let r = range($0.band); return (r.0, r.1, Set($0.aspects.map { $0.uppercased() })) }
        }

        /// both bands are "above lower / below upper"; a band given as "above 1800 m" includes 1800 m
        func level(elevation e: Int, aspect: String) -> Int? {
            guard problems.contains(where: { e >= $0.lower && e < $0.upper && ($0.aspects.isEmpty || $0.aspects.contains(aspect)) }) else { return nil }
            let levels = ratings.filter { e >= $0.lower && e < $0.upper }.map(\.level)
            return levels.max() ?? ratings.map(\.level).max()
        }
    }

    /// Danger level per cell index (0 = nothing) for these bulletins (region id → bulletin valid now).
    func levels(for bulletins: [String: AvalancheBulletin]) -> [UInt8] {
        let rules = Self.regions.mapValues { id in bulletins[id].map(Rule.init) }
        var out = [UInt8](repeating: 0, count: classes.count)
        for i in 0..<classes.count {
            let c = classes[i]
            guard c & 3 != 0, let rule = rules[c >> 5] ?? nil else { continue }
            let e = 500 + Int(elevations[i]) * 10
            if let l = rule.level(elevation: e, aspect: Self.aspects[Int((c >> 2) & 7)]) { out[i] = UInt8(l) }
        }
        return out
    }

    /// The overlay image: EAWS colour of the level, more opaque the steeper the slope. nil = nothing to show.
    func image(for bulletins: [String: AvalancheBulletin]) -> UIImage? {
        let lv = levels(for: bulletins)
        guard lv.contains(where: { $0 > 0 }) else { return nil }
        let colors: [UInt8: (UInt8, UInt8, UInt8)] = [
            1: (0xA8, 0xD8, 0x3C), 2: (0xF2, 0xD0, 0x00), 3: (0xF5, 0x8A, 0x00), 4: (0xE5, 0x1C, 0x1C), 5: (0x8E, 0x0C, 0x24),
        ]
        // light enough that the terrain, contours and labels stay readable underneath
        let alpha: [Double] = [0, 0.28, 0.40, 0.52]
        var px = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<lv.count where lv[i] > 0 {
            guard let (r, g, b) = colors[lv[i]] else { continue }
            let a = alpha[Int(classes[i] & 3)]
            // premultiplied RGBA
            px[i * 4] = UInt8(Double(r) * a)
            px[i * 4 + 1] = UInt8(Double(g) * a)
            px[i * 4 + 2] = UInt8(Double(b) * a)
            px[i * 4 + 3] = UInt8(255 * a)
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(px) as CFData),
              let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: cs,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
                               decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
