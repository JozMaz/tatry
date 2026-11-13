import Foundation
import CoreLocation

/// Compact LIDAR terrain model (~25 m, dem.bin from the data pipeline) – elevations for route
/// parts that don't follow a trail (off-trail lines, imported GPX tracks).
nonisolated final class DEMGrid: Sendable {
    let width: Int
    let height: Int
    private let x0: Double, y1: Double, res: Double
    private let values: [Int16]
    private static let rMerc = 20_037_508.342789244

    init?(data: Data) {
        guard data.count > 36, data.prefix(4) == Data("TDEM".utf8) else { return nil }
        func u32(_ o: Int) -> Int { Int(data.subdata(in: o..<o + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian) }
        func f64(_ o: Int) -> Double {
            Double(bitPattern: data.subdata(in: o..<o + 8).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }.littleEndian)
        }
        let w = u32(4), h = u32(8)
        guard let raw = try? (data.subdata(in: 36..<data.count) as NSData).decompressed(using: .zlib) as Data,
              raw.count == w * h * 2 else { return nil }
        width = w
        height = h
        x0 = f64(12)
        y1 = f64(20)
        res = f64(28)
        values = raw.withUnsafeBytes { buf in
            (0..<(w * h)).map { Int16(littleEndian: buf.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) }
        }
    }

    static func loadFromBundle(_ bundle: Bundle = .main) -> DEMGrid? {
        guard let url = bundle.url(forResource: "dem", withExtension: "bin"), let d = try? Data(contentsOf: url) else { return nil }
        return DEMGrid(data: d)
    }

    /// Bilinear elevation in metres, nil outside the model.
    func elevation(_ c: CLLocationCoordinate2D) -> Double? {
        let mx = c.longitude * Self.rMerc / 180
        let my = log(tan(.pi / 4 + c.latitude * .pi / 360)) * Self.rMerc / .pi
        let gx = (mx - x0) / res - 0.5, gy = (y1 - my) / res - 0.5
        let i = Int(gx.rounded(.down)), j = Int(gy.rounded(.down))
        guard i >= 0, j >= 0, i + 1 < width, j + 1 < height else { return nil }
        let fx = gx - Double(i), fy = gy - Double(j)
        let a = Double(values[j * width + i]), b = Double(values[j * width + i + 1])
        let c2 = Double(values[(j + 1) * width + i]), d = Double(values[(j + 1) * width + i + 1])
        guard a > 0, b > 0, c2 > 0, d > 0 else { return nil }
        return (a * (1 - fx) + b * fx) * (1 - fy) + (c2 * (1 - fx) + d * fx) * fy
    }
}
