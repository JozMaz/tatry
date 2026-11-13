import Foundation

/// Avalanche danger, live – the official bulletins of both sides of the Tatras, in the European
/// standard format (EAWS, CAAML v6 JSON):
/// - Poland: TOPR (lawiny.topr.pl), through the EAWS hub static.avalanche.report – text in Polish;
/// - Slovakia: Stredisko lavínovej prevencie HZS (avalanches.sk), static.laviny.sk – text in Slovak.
/// Each service publishes one file per day; today's and tomorrow's are fetched. The bulletin shown as
/// current is the newest one whose validity covers now – an expired one is never shown as current.
nonisolated enum AvalancheProvider: String, Sendable, CaseIterable, Identifiable {
    case hzs, topr
    var id: String { rawValue }

    /// regions of the Tatras in this service's bulletins (the HZS file covers all Slovak mountains)
    var regions: Set<String> { self == .topr ? ["PL-12"] : ["SK-01", "SK-02", "SK-03"] }
    var website: URL { URL(string: self == .topr ? "https://lawiny.topr.pl" : "https://avalanches.sk")! }
    var language: String { self == .topr ? "pl" : "sk" }

    /// the bulletin file valid on `day` ("2026-11-13")
    func url(day: String) -> URL {
        switch self {
        case .topr: URL(string: "https://static.avalanche.report/eaws_bulletins/\(day)/\(day)-PL-12.json")!
        case .hzs: URL(string: "https://static.laviny.sk/bulletins/\(day)/\(day)_SK_sk_CAAMLv6_2022.json")!
        }
    }
}

/// European avalanche danger scale; noSnow / noRating are below 1.
nonisolated enum DangerLevel: Int, Sendable, Comparable, Hashable {
    case noRating = -1, noSnow = 0, low = 1, moderate, considerable, high, veryHigh

    init(_ caaml: String) {
        switch caaml {
        case "low": self = .low
        case "moderate": self = .moderate
        case "considerable": self = .considerable
        case "high": self = .high
        case "very_high": self = .veryHigh
        case "no_snow": self = .noSnow
        default: self = .noRating
        }
    }

    static func < (a: DangerLevel, b: DangerLevel) -> Bool { a.rawValue < b.rawValue }
}

nonisolated struct AvalancheBulletin: Sendable, Hashable, Identifiable {
    enum Period: String, Sendable { case allDay = "all_day", earlier, later }
    enum Bound: Sendable, Hashable { case metres(Int), treeline }
    /// elevation band: above `lower`, below `upper` (nil = no limit)
    struct Band: Sendable, Hashable { var lower: Bound?; var upper: Bound? }

    struct Rating: Sendable, Hashable {
        let level: DangerLevel
        let band: Band
        let period: Period
    }

    struct Problem: Sendable, Hashable {
        let type: String          // EAWS problem type: new_snow, wind_slab, persistent_weak_layers, …
        let aspects: [String]     // N, NE, E, …
        let band: Band
        let size: Int?            // expected avalanche size 1–5
        let period: Period
    }

    struct Region: Sendable, Hashable { let id: String; let name: String? }

    let id: String
    let provider: AvalancheProvider
    /// regions of the Tatras it covers, with their names from the bulletin
    let regions: [Region]
    let published: Date?
    let validFrom: Date
    let validTo: Date
    let ratings: [Rating]
    let problems: [Problem]
    let highlights: String?
    let activity: String?
    let snowpack: String?
    let advice: String?
    let tendency: String?
    let tendencyType: String?

    var maxLevel: DangerLevel { ratings.map(\.level).max() ?? .noRating }
    func isValid(at date: Date) -> Bool { validFrom <= date && date < validTo }

    static func == (a: AvalancheBulletin, b: AvalancheBulletin) -> Bool { a.id == b.id && a.published == b.published }
    func hash(into h: inout Hasher) { h.combine(id); h.combine(published) }
}

// MARK: - Parsing (CAAML v6 JSON, only what the app shows)

nonisolated enum CAAML {
    /// Bulletins of one file that cover a region of the Tatras.
    static func parse(_ data: Data, provider: AvalancheProvider) -> [AvalancheBulletin] {
        guard let doc = try? JSONDecoder().decode(Doc.self, from: data) else { return [] }
        return doc.bulletins.compactMap { b in
            let regions = (b.regions ?? []).filter { provider.regions.contains($0.regionID) }
            guard !regions.isEmpty, let vt = b.validTime, let from = date(vt.startTime), let to = date(vt.endTime) else { return nil }
            let tendency = b.tendency?.values.first
            return AvalancheBulletin(
                id: "\(provider.rawValue)-\(b.bulletinID ?? vt.startTime ?? "")",
                provider: provider,
                regions: regions.map { .init(id: $0.regionID, name: $0.name) },
                published: date(b.publicationTime),
                validFrom: from, validTo: to,
                ratings: (b.dangerRatings ?? []).map {
                    .init(level: DangerLevel($0.mainValue), band: band($0.elevation), period: period($0.validTimePeriod))
                }.sorted { ($0.period.order, -bandOrder($0.band)) < ($1.period.order, -bandOrder($1.band)) },
                problems: (b.avalancheProblems ?? []).map {
                    .init(type: $0.problemType, aspects: $0.aspects ?? [], band: band($0.elevation), size: $0.avalancheSize?.value,
                          period: period($0.validTimePeriod))
                },
                highlights: clean(b.avalancheActivity?.highlights),
                activity: clean(b.avalancheActivity?.comment),
                snowpack: clean(b.snowpackStructure?.comment),
                advice: clean(b.travelAdvisory?.comment),
                tendency: clean(tendency?.highlights),
                tendencyType: tendency?.tendencyType)
        }
    }

    /// CAAML times: with a zone (HZS: "…Z") or without one (TOPR: local time in Poland).
    static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/Warsaw")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm"] {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    /// Plain text: line breaks for <br>, no other markup, no forecaster initials in <font>.
    static func clean(_ s: String?) -> String? {
        guard var t = s else { return nil }
        t = t.replacingOccurrences(of: "<font[^>]*>.*?</font>", with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
        t = t.replacingOccurrences(of: "\n\\s*\n(\\s*\n)+", with: "\n\n", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static func band(_ e: Elevation?) -> AvalancheBulletin.Band {
        func bound(_ s: String?) -> AvalancheBulletin.Bound? {
            guard let s else { return nil }
            if s.lowercased().hasPrefix("treeline") { return .treeline }
            return Int(s).map { .metres($0) }
        }
        return .init(lower: bound(e?.lowerBound?.text), upper: bound(e?.upperBound?.text))
    }

    /// above-a-limit bands first, then below
    private static func bandOrder(_ b: AvalancheBulletin.Band) -> Int {
        if case .metres(let m)? = b.lower { return m }
        if b.lower == .treeline { return 1500 }
        return 0
    }

    private static func period(_ s: String?) -> AvalancheBulletin.Period { s.flatMap(AvalancheBulletin.Period.init) ?? .allDay }

    // raw JSON shape (unknown keys ignored, missing ones optional)
    struct Doc: Decodable { let bulletins: [Bulletin] }
    struct Bulletin: Decodable {
        let bulletinID: String?
        let publicationTime: String?
        let validTime: ValidTime?
        let regions: [Region]?
        let dangerRatings: [Rating]?
        let avalancheProblems: [Problem]?
        let avalancheActivity: Texts?
        let snowpackStructure: Texts?
        let travelAdvisory: Texts?
        let tendency: OneOrMany<Tendency>?
    }
    struct ValidTime: Decodable { let startTime: String?; let endTime: String? }
    struct Region: Decodable { let regionID: String; let name: String? }
    struct Rating: Decodable { let mainValue: String; let elevation: Elevation?; let validTimePeriod: String? }
    struct Problem: Decodable {
        let problemType: String
        let aspects: [String]?
        let elevation: Elevation?
        let avalancheSize: Flexible?
        let validTimePeriod: String?
    }
    struct Elevation: Decodable { let lowerBound: Flexible?; let upperBound: Flexible? }
    struct Texts: Decodable { let highlights: String?; let comment: String? }
    struct Tendency: Decodable { let highlights: String?; let tendencyType: String? }

    /// a number or a string ("1800", 1800, "treeline")
    struct Flexible: Decodable {
        let text: String
        var value: Int? { Int(text) }
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let i = try? c.decode(Int.self) { text = String(i) } else { text = try c.decode(String.self) }
        }
    }

    /// one object, an array of them (possibly with nulls) or null
    struct OneOrMany<T: Decodable>: Decodable {
        let values: [T]
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let a = try? c.decode([T?].self) { values = a.compactMap { $0 } }
            else if let one = try? c.decode(T.self) { values = [one] }
            else { values = [] }
        }
    }
}

private extension AvalancheBulletin.Period {
    nonisolated var order: Int { self == .later ? 1 : 0 }
}

// MARK: - Live store

/// Fetches the bulletins (on launch, every 15 min while the app is open, on pull to refresh) and keeps
/// the last files on disk for when there is no signal.
@Observable
final class AvalancheStore {
    private(set) var bulletins: [AvalancheBulletin] = []
    /// last successful download
    private(set) var updated: Date?
    private(set) var loading = false
    /// the last attempt could not reach the servers (showing saved data)
    private(set) var offline = false

    private let cacheDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("avalanche", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    init() { loadCache() }

    /// Bulletins valid now for that side: per region the most recently published one.
    func current(_ provider: AvalancheProvider, at now: Date = .now) -> [AvalancheBulletin] {
        Self.current(bulletins.filter { $0.provider == provider }, at: now)
    }

    /// The next bulletin(s) that start later (tomorrow's, published in the evening).
    func upcoming(_ provider: AvalancheProvider, at now: Date = .now) -> [AvalancheBulletin] {
        let later = bulletins.filter { $0.provider == provider && $0.validFrom > now }
        guard let first = later.map(\.validFrom).min() else { return [] }
        return Self.current(later.filter { $0.validFrom == first }, at: first)
    }

    /// Highest level valid now in the whole Tatras (nil = no bulletin in force).
    func highestNow(at now: Date = .now) -> DangerLevel? {
        AvalancheProvider.allCases.flatMap { current($0, at: now) }.map(\.maxLevel).max()
    }

    nonisolated static func current(_ list: [AvalancheBulletin], at now: Date) -> [AvalancheBulletin] {
        let valid = list.filter { $0.isValid(at: now) }
        var chosen: [AvalancheBulletin] = []
        for region in Set(valid.flatMap { $0.regions.map(\.id) }).sorted() {
            let newest = valid.filter { $0.regions.contains { $0.id == region } }
                .max { ($0.published ?? $0.validFrom) < ($1.published ?? $1.validFrom) }
            if let newest, !chosen.contains(newest) { chosen.append(newest) }
        }
        return chosen
    }

    /// the days whose files matter now: today and tomorrow (Central European time)
    nonisolated static func days(around now: Date = .now) -> [String] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        let f = DateFormatter()
        f.calendar = cal
        f.timeZone = cal.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return [0, 1].compactMap { cal.date(byAdding: .day, value: $0, to: now).map(f.string(from:)) }
    }

    func refresh(ifOlderThan age: TimeInterval = 0) async {
        if loading { return }
        if age > 0, let updated, Date.now.timeIntervalSince(updated) < age { return }
        loading = true
        defer { loading = false }
        let jobs = AvalancheProvider.allCases.flatMap { p in Self.days().map { (p, $0) } }
        let results = await withTaskGroup(of: (AvalancheProvider, String, Data?, Int).self) { group in
            for (p, day) in jobs {
                group.addTask {
                    var req = URLRequest(url: p.url(day: day), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                    req.setValue("application/json", forHTTPHeaderField: "Accept")
                    guard let (data, resp) = try? await URLSession.shared.data(for: req) else { return (p, day, nil, 0) }
                    return (p, day, data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
                }
            }
            var all: [(AvalancheProvider, String, Data?, Int)] = []
            for await r in group { all.append(r) }
            return all
        }
        var reached = false
        for (p, day, data, status) in results {
            let file = cacheDir.appendingPathComponent("\(p.rawValue)_\(day).json")
            if status == 200, let data, !CAAML.parse(data, provider: p).isEmpty {
                try? data.write(to: file, options: .atomic)
                reached = true
            } else if status == 404 {
                // not published (yet / any more) – forget a saved copy
                try? FileManager.default.removeItem(at: file)
                reached = true
            } else if status != 0 {
                reached = true
            }
        }
        offline = !reached
        if reached { updated = .now }
        loadCache()
    }

    /// reads the saved files; drops the ones that ended more than a day ago
    private func loadCache() {
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil)) ?? []
        var list: [AvalancheBulletin] = []
        for f in files where f.pathExtension == "json" {
            guard let p = AvalancheProvider(rawValue: f.lastPathComponent.components(separatedBy: "_").first ?? ""),
                  let data = try? Data(contentsOf: f) else { continue }
            let parsed = CAAML.parse(data, provider: p)
            if parsed.isEmpty || parsed.allSatisfy({ $0.validTo < Date.now.addingTimeInterval(-86_400) }) {
                try? FileManager.default.removeItem(at: f)
                continue
            }
            list += parsed
        }
        bulletins = list
    }
}
