import Testing
import Foundation
@testable import Tatry

struct OfflineMapsTests {
    /// Every tile URL the downloader builds (from the style's own templates) is recognised again when
    /// the map asks for it – that is how a downloaded file answers the map's request.
    @Test func mapRequestsFindTheirDownloadedTile() throws {
        let templates = try #require(OfflineTemplates.fromBundledStyle())
        let omt = "https://tiles.openfreemap.org/planet/20261101_080013_pt/{z}/{x}/{y}.pbf"
        for source in OfflineSource.allCases {
            let tile = OfflineTile(source: source, z: 15, x: 18_213, y: 11_220)
            let url = try #require(templates.url(for: tile, omt: omt))
            #expect(OfflineSource.tile(for: url) == tile)
        }
        // another data version of OpenFreeMap → still the same stored tile
        #expect(OfflineSource.tile(for: URL(string: "https://tiles.openfreemap.org/planet/20270101_000000_pt/14/9100/5605.pbf")!)
                == OfflineTile(source: .omt, z: 14, x: 9100, y: 5605))
        #expect(OfflineSource.tile(for: URL(string: "https://example.com/14/1/2.png")!) == nil)
    }

    @Test func plansCoverTheTatras() throws {
        let box = OfflinePlan.Box(south: 49.076, west: 19.567, north: 49.344, east: 20.374)
        let rysy = (x: OfflineTile.x(20.0881, 14), y: OfflineTile.y(49.1794, 14))

        let base = OfflinePlan.base(box: box)
        #expect(base.levels.joined().contains(OfflineTile(source: .omt, z: 14, x: rysy.x, y: rysy.y)))
        #expect(base.count > 800 && base.count < 3000)

        let keep: Set = [OfflineTile(source: .satSK, z: 14, x: rysy.x, y: rysy.y)]
        let sat = OfflinePlan.satellite(box: box, maxZoom: 16, keep14: keep)
        let z16 = try #require(sat.levels.last)
        #expect(z16.count == 16 * 2)    // 4 × 4 children, Slovak + Polish imagery
        #expect(z16.allSatisfy { $0.z == 16 && $0.x >> 2 == rysy.x && $0.y >> 2 == rysy.y })
    }

    @Test func satelliteTilesWithoutImageryAreRecognised() throws {
        func png(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) throws -> Data {
            let px = (0..<(16 * 16)).flatMap { _ in [r, g, b, a] }
            return try #require(RGBAImage(width: 16, height: 16, pixels: px, alpha: true).encoded(as: .png))
        }
        // Slovak tiles are transparent outside Slovakia, the Polish WMS is black / white outside Poland
        #expect(OfflineImagery.isEmpty(try png(0, 0, 0, 0), source: .satSK))
        #expect(!OfflineImagery.isEmpty(try png(90, 110, 80, 255), source: .satSK))
        #expect(OfflineImagery.isEmpty(try png(0, 0, 0, 255), source: .satPL))
        #expect(OfflineImagery.isEmpty(try png(255, 255, 255, 255), source: .satPL))
        #expect(!OfflineImagery.isEmpty(try png(90, 110, 80, 255), source: .satPL))
        // map tiles are never judged by their look
        #expect(!OfflineImagery.isEmpty(try png(0, 0, 0, 0), source: .omt))
    }
}
