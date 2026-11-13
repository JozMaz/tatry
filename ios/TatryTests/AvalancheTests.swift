import Testing
import Foundation
@testable import Tatry

/// Avalanche bulletins: samples shaped like the real files (HZS CAAMLv6_2022 in Slovak,
/// TOPR through EAWS with local times without a zone).
struct AvalancheTests {
    static let hzs = """
    {"bulletins":[
     {"bulletinID":"a1","lang":"sk","publicationTime":"2026-11-12T18:23:23Z",
      "validTime":{"startTime":"2026-11-12T23:00:00Z","endTime":"2026-11-13T23:00:00Z"},
      "regions":[{"regionID":"SK-01","name":"Vysoké Tatry - východ"},{"regionID":"SK-02","name":"Vysoké Tatry - západ"},{"regionID":"SK-03","name":"Západné Tatry"}],
      "dangerRatings":[{"mainValue":"low","elevation":{"upperBound":"1800"},"validTimePeriod":"all_day"},
                       {"mainValue":"considerable","elevation":{"lowerBound":"1800"},"validTimePeriod":"all_day"}],
      "avalancheProblems":[{"problemType":"new_snow","aspects":["NE","E"],"avalancheSize":1,"elevation":{"lowerBound":"1800"},"validTimePeriod":"all_day"}],
      "avalancheActivity":{"highlights":"Pozor na lavíny z nového snehu.","comment":"Text<br/>druhý riadok"},
      "tendency":{"highlights":"zotrvalá\\n\\n<br><br><font size=\\"2\\">FK</font>","tendencyType":"steady"},
      "travelAdvisory":{}},
     {"bulletinID":"a2","publicationTime":"2026-11-12T18:23:23Z",
      "validTime":{"startTime":"2026-11-12T23:00:00Z","endTime":"2026-11-13T23:00:00Z"},
      "regions":[{"regionID":"SK-06","name":"Veľká Fatra"}],
      "dangerRatings":[{"mainValue":"low"}]}
    ]}
    """

    static func topr(published: String, from: String, to: String, level: String) -> Data {
        Data("""
        {"bulletins":[{"bulletinID":"PL-12_\(to)","publicationTime":"\(published)",
          "validTime":{"startTime":"\(from)","endTime":"\(to)"},"regions":[{"regionID":"PL-12"}],
          "dangerRatings":[{"mainValue":"\(level)","elevation":{"lowerBound":"1600"}},{"mainValue":"no_snow","elevation":{"upperBound":"1600"}}],
          "avalancheProblems":[{"problemType":"wind_slab","aspects":["N","NE"],"elevation":{"lowerBound":"1600"}}],
          "travelAdvisory":{"comment":"Na ogół dogodne warunki."}}]}
        """.utf8)
    }

    @Test func slovakBulletinKeepsOnlyTheTatras() throws {
        let list = CAAML.parse(Data(Self.hzs.utf8), provider: .hzs)
        let b = try #require(list.first)
        #expect(list.count == 1)
        #expect(b.regions.map(\.id) == ["SK-01", "SK-02", "SK-03"])
        #expect(b.maxLevel == .considerable)
        // the band above the limit is listed first
        #expect(b.ratings.first?.level == .considerable)
        #expect(b.ratings.first?.band == .init(lower: .metres(1800), upper: nil))
        #expect(b.problems.first?.type == "new_snow")
        #expect(b.problems.first?.size == 1)
        #expect(b.activity == "Text\ndruhý riadok")
        #expect(b.tendency == "zotrvalá")
        #expect(b.advice == nil)
        #expect(b.validFrom == CAAML.date("2026-11-12T23:00:00Z"))
    }

    @Test func polishTimesAreLocalTime() throws {
        let b = try #require(CAAML.parse(Self.topr(published: "2026-11-12T16:55:00", from: "2026-11-12T16:55:00",
                                                    to: "2026-11-13T20:00:00", level: "moderate"), provider: .topr).first)
        // 20:00 in Zakopane in November (CET) = 19:00 UTC
        #expect(b.validTo == ISO8601DateFormatter().date(from: "2026-11-13T19:00:00Z"))
        #expect(b.maxLevel == .moderate)
        #expect(b.ratings.last?.level == .noSnow)
        #expect(b.advice == "Na ogół dogodne warunki.")
    }

    @Test func currentBulletinIsTheNewestValidOne() throws {
        let today = try #require(CAAML.parse(Self.topr(published: "2026-11-11T16:38:00", from: "2026-11-11T16:38:00",
                                                        to: "2026-11-12T20:00:00", level: "low"), provider: .topr).first)
        let tomorrow = try #require(CAAML.parse(Self.topr(published: "2026-11-12T16:55:00", from: "2026-11-12T16:55:00",
                                                           to: "2026-11-13T20:00:00", level: "considerable"), provider: .topr).first)
        let at = { (s: String) in CAAML.date(s)! }
        // morning: only yesterday's evening bulletin is in force
        #expect(AvalancheStore.current([today, tomorrow], at: at("2026-11-12T09:00:00")) == [today])
        // evening, both valid: the new one replaces the old one
        #expect(AvalancheStore.current([today, tomorrow], at: at("2026-11-12T18:00:00")) == [tomorrow])
        // after both ended: nothing is shown as current
        #expect(AvalancheStore.current([today, tomorrow], at: at("2026-11-13T21:00:00")).isEmpty)
    }

    @Test func bulletinFilesOfTodayAndTomorrow() throws {
        let now = try #require(ISO8601DateFormatter().date(from: "2026-11-12T23:30:00Z"))   // 0:30 on the 13th in Zakopane
        #expect(AvalancheStore.days(around: now) == ["2026-11-13", "2026-11-14"])
        #expect(AvalancheProvider.hzs.url(day: "2026-11-13").absoluteString
                == "https://static.laviny.sk/bulletins/2026-11-13/2026-11-13_SK_sk_CAAMLv6_2022.json")
        #expect(AvalancheProvider.topr.url(day: "2026-11-13").absoluteString
                == "https://static.avalanche.report/eaws_bulletins/2026-11-13/2026-11-13-PL-12.json")
    }
}
