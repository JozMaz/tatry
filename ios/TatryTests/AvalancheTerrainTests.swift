import Foundation
import Testing
@testable import Tatry

struct AvalancheTerrainTests {
    /// class byte as in avalanche_terrain.py: slope | aspect << 2 | region << 5
    private func cell(slope: UInt8, aspect: String, region: UInt8) -> UInt8 {
        slope | UInt8(AvalancheTerrain.aspects.firstIndex(of: aspect)!) << 2 | region << 5
    }

    private func bulletin(_ region: String, ratings: [AvalancheBulletin.Rating], problems: [AvalancheBulletin.Problem]) -> AvalancheBulletin {
        AvalancheBulletin(id: region, provider: region.hasPrefix("PL") ? .topr : .hzs, regions: [.init(id: region, name: nil)],
                          published: .now, validFrom: .now.addingTimeInterval(-3600), validTo: .now.addingTimeInterval(3600),
                          ratings: ratings, problems: problems, highlights: nil, activity: nil, snowpack: nil, advice: nil,
                          tendency: nil, tendencyType: nil)
    }

    @Test func onlyMatchingElevationAspectAndRegion() {
        let elev = { (m: Int) in UInt8((m - 500) / 10) }
        let grid = AvalancheTerrain(width: 6, height: 1, x0: 0, y1: 0, res: 38, classes: [
            cell(slope: 2, aspect: "N", region: 1),     // SK-01, 2000 m, north – wind slab applies
            cell(slope: 1, aspect: "S", region: 1),     // south – no problem on that aspect
            cell(slope: 3, aspect: "NE", region: 1),    // 1700 m – below the problem's band
            0,                                          // not steep
            cell(slope: 3, aspect: "W", region: 4),     // PL-12, 1500 m – below the treeline
            cell(slope: 1, aspect: "W", region: 4),     // PL-12, 1800 m
        ], elevations: [elev(2000), elev(2000), elev(1700), elev(2000), elev(1500), elev(1800)])

        let above = AvalancheBulletin.Band(lower: .metres(1800), upper: nil)
        let below = AvalancheBulletin.Band(lower: nil, upper: .metres(1800))
        let sk = bulletin("SK-01", ratings: [.init(level: .considerable, band: above, period: .allDay), .init(level: .moderate, band: below, period: .allDay)],
                          problems: [.init(type: "wind_slab", aspects: ["N", "NE", "E"], band: above, size: 2, period: .allDay)])
        let pl = bulletin("PL-12", ratings: [.init(level: .low, band: .init(lower: nil, upper: nil), period: .allDay)],
                          problems: [.init(type: "new_snow", aspects: [], band: .init(lower: .treeline, upper: nil), size: 1, period: .allDay)])

        #expect(grid.levels(for: ["SK-01": sk, "PL-12": pl]) == [3, 0, 0, 0, 0, 1])
        // without a bulletin for a region nothing is shown there
        #expect(grid.levels(for: ["SK-01": sk]) == [3, 0, 0, 0, 0, 0])
        #expect(grid.image(for: [:]) == nil)
        #expect(grid.image(for: ["SK-01": sk]) != nil)
    }

    @Test func theBundledGridLoads() throws {
        let grid = try #require(AvalancheTerrain.loadFromBundle())
        #expect(grid.width > 1000 && grid.height > 500)
        let b = grid.bounds
        // the Tatras
        #expect(b.south > 49.0 && b.north < 49.4 && b.west > 19.5 && b.east < 20.4)
    }
}
