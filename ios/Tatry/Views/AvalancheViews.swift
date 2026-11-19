import SwiftUI

// MARK: - Danger level look (European scale colours)

extension DangerLevel {
    var color: Color {
        switch self {
        case .low: Color(hex: 0xCCFF66)
        case .moderate: Color(hex: 0xFFFF00)
        case .considerable: Color(hex: 0xFF9900)
        case .high: Color(hex: 0xFF0000)
        case .veryHigh: Color(hex: 0xA50000)
        case .noSnow, .noRating: Color(hex: 0xD6D6D6)
        }
    }

    var title: String {
        switch self {
        case .low: String(localized: "nízké")
        case .moderate: String(localized: "mírné")
        case .considerable: String(localized: "značné")
        case .high: String(localized: "vysoké")
        case .veryHigh: String(localized: "velmi vysoké")
        case .noSnow: String(localized: "bez sněhu")
        case .noRating: String(localized: "bez hodnocení")
        }
    }

    /// "3 – značné" / "bez sněhu"
    var numberedTitle: String { rawValue >= 1 ? "\(rawValue) – \(title)" : title }

    static let scale: [DangerLevel] = [.low, .moderate, .considerable, .high, .veryHigh]
}

/// The level as the usual square with its number (level 5 is chequered red / black).
struct DangerBadge: View {
    let level: DangerLevel
    var size: CGFloat = 28

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
        ZStack {
            if level == .veryHigh {
                Canvas { ctx, s in
                    let n = 4, cell = s.width / CGFloat(n)
                    for i in 0..<n {
                        for j in 0..<n {
                            ctx.fill(Path(CGRect(x: CGFloat(i) * cell, y: CGFloat(j) * cell, width: cell, height: cell)),
                                     with: .color((i + j) % 2 == 0 ? Color(hex: 0xE00000) : .black))
                        }
                    }
                }
            } else {
                level.color
            }
            Text(verbatim: level.rawValue >= 1 ? String(level.rawValue) : "–")
                .font(.system(size: size * 0.6, weight: .heavy, design: .rounded))
                .foregroundStyle(level >= .high ? .white : .black)
                .shadow(color: level == .veryHigh ? .black : .clear, radius: 1)
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.stroke(.black.opacity(0.2), lineWidth: 0.5))
        .accessibilityElement()
        .accessibilityLabel(level.numberedTitle)
    }
}

extension AvalancheBulletin.Band {
    var text: String {
        switch (lower, upper) {
        case let (.metres(a)?, .metres(b)?): String(localized: "\(a)–\(b) m")
        case let (.metres(a)?, nil): String(localized: "nad \(a) m")
        case let (nil, .metres(b)?): String(localized: "pod \(b) m")
        case (.treeline?, _): String(localized: "nad hranicí lesa")
        case (_, .treeline?): String(localized: "pod hranicí lesa")
        default: String(localized: "ve všech výškách")
        }
    }
}

extension AvalancheBulletin.Period {
    var text: String? {
        switch self {
        case .allDay: nil
        case .earlier: String(localized: "dopoledne")
        case .later: String(localized: "odpoledne")
        }
    }
}

enum AvalancheText {
    static func problem(_ type: String) -> String {
        switch type {
        case "new_snow": String(localized: "Nový sníh")
        case "wind_slab": String(localized: "Navátý sníh")
        case "persistent_weak_layers": String(localized: "Slabé vrstvy ve starém sněhu")
        case "wet_snow": String(localized: "Mokrý sníh")
        case "gliding_snow": String(localized: "Klouzavý sníh")
        case "cornices": String(localized: "Převěje")
        case "no_distinct_avalanche_problem": String(localized: "Bez výrazného problému")
        case "favourable_situation": String(localized: "Příznivá situace")
        default: type.replacingOccurrences(of: "_", with: " ")
        }
    }

    /// compass point as the app's language writes it (S/SV/V… or N/NE/E…)
    static func aspect(_ a: String) -> String {
        guard AppLanguage.code != "pl" else { return a }
        let cs: [String: String] = ["N": "S", "NE": "SV", "E": "V", "SE": "JV", "S": "J", "SW": "JZ", "W": "Z", "NW": "SZ"]
        return cs[a] ?? a
    }

    static let aspectOrder = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]

    static func tendency(_ type: String?) -> String? {
        switch type {
        case "increasing": String(localized: "Nebezpečí poroste")
        case "steady": String(localized: "Nebezpečí zůstane stejné")
        case "decreasing": String(localized: "Nebezpečí klesne")
        default: nil
        }
    }

    static func date(_ d: Date, time: Bool) -> String {
        var style = Date.FormatStyle(timeZone: TimeZone(identifier: "Europe/Warsaw")!)
            .locale(Locale(identifier: AppLanguage.code)).weekday(.abbreviated).day().month(.defaultDigits)
        if time { style = style.hour().minute() }
        return d.formatted(style)
    }

    /// "Platí na čt 13. 11." for a whole day, otherwise "Platí do čt 13. 11. 20:00"
    static func validity(_ b: AvalancheBulletin) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        let midnight = { (d: Date) in cal.startOfDay(for: d) == d }
        if midnight(b.validFrom), midnight(b.validTo), b.validTo.timeIntervalSince(b.validFrom) <= 25 * 3600 {
            return String(localized: "Platí na \(date(b.validFrom, time: false))")
        }
        return String(localized: "Platí do \(date(b.validTo, time: true))")
    }

    static func time(_ d: Date) -> String {
        d.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Locale(identifier: AppLanguage.code)))
    }
}

// MARK: - Map chip

/// Over the map while a bulletin is in force: the highest level in the Tatras; tap = the bulletins.
struct AvalancheChip: View {
    let level: DangerLevel

    var body: some View {
        HStack(spacing: 7) {
            DangerBadge(level: level, size: 24)
            Text("Laviny").font(.subheadline.weight(.semibold))
        }
        .padding(.leading, 7)
        .padding(.trailing, 13)
        .frame(height: 38)
        .contentShape(.capsule)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Lavinové nebezpečí, stupeň \(level.rawValue)"))
    }
}

// MARK: - Bulletins

/// Both sides of the Tatras: what is in force now, the next one (published in the evening), source.
struct AvalancheView: View {
    @Environment(AppModel.self) private var model
    var onClose: (() -> Void)? = nil

    private var providers: [AvalancheProvider] { AppLanguage.code == "pl" ? [.topr, .hzs] : [.hzs, .topr] }

    var body: some View {
        let store = model.avalanche
        List {
            if providers.contains(where: { !store.current($0).isEmpty }) {
                Section {
                    Button {
                        model.filters.avalanche = true
                        model.selectedTab = .map
                        onClose?()
                    } label: {
                        Label("Ukázat ohrožené svahy na mapě", systemImage: "map")
                    }
                } footer: {
                    Text("Strmé svahy nad 30°, kde podle předpovědi platí lavinový problém – ve výšce a orientaci, které předpověď uvádí.")
                }
            }
            ForEach(providers) { p in
                let now = store.current(p)
                Section {
                    if now.isEmpty {
                        Text("Předpověď teď není vydaná – mimo sezónu nebo ještě nevyšla.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(now) { BulletinCard(bulletin: $0) }
                    ForEach(store.upcoming(p)) { b in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Další předpověď")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                            BulletinCard(bulletin: b, compact: true)
                        }
                    }
                    Link(destination: p.website) {
                        Label(String(localized: "Celá předpověď na \(p.website.host() ?? "")"), systemImage: "safari")
                            .font(.subheadline)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text(verbatim: Theme.flag(p == .topr ? "PL" : "SK"))
                        Text(verbatim: p == .topr ? String(localized: "Polská strana · TOPR") : String(localized: "Slovenská strana · HZS"))
                    }
                }
            }

            Section {
                ForEach(DangerLevel.scale, id: \.rawValue) { l in
                    HStack(spacing: 12) {
                        DangerBadge(level: l, size: 24)
                        Text(l.title).font(.subheadline)
                    }
                }
            } header: {
                Text("Stupně nebezpečí")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Stupeň platí pro celou oblast, ne pro konkrétní svah. Vydávají ho TOPR a Stredisko lavínovej prevencie HZS, appka ho jen přebírá – před túrou si přečti celou předpověď.")
                    if store.offline {
                        if let u = store.updated {
                            Text("Bez připojení – uložená předpověď z \(AvalancheText.time(u))")
                        } else if store.bulletins.isEmpty {
                            Text("Bez připojení a bez uložené předpovědi.")
                        }
                    } else if let u = store.updated {
                        Text("Načteno \(AvalancheText.time(u))")
                    }
                }
            }
        }
        .navigationTitle("Lavinové nebezpečí")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.refresh() }
        .task { await store.refresh(ifOlderThan: 300) }
        .toolbar {
            if store.loading {
                ToolbarItem(placement: .topBarLeading) { ProgressView() }
            }
            if let onClose {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close, action: onClose)
                }
            }
        }
    }
}

struct BulletinCard: View {
    let bulletin: AvalancheBulletin
    /// the next day's bulletin: levels and the headline only
    var compact = false
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if bulletin.provider == .hzs {
                let names = bulletin.regions.compactMap(\.name).map { $0.replacingOccurrences(of: " - ", with: " – ") }
                if !names.isEmpty {
                    Text(verbatim: names.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(bulletin.ratings.enumerated()), id: \.offset) { _, r in
                    HStack(spacing: 12) {
                        DangerBadge(level: r.level, size: compact ? 26 : 34)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: r.level.numberedTitle).font(compact ? .subheadline.weight(.semibold) : .headline)
                            Text(verbatim: [r.band.text, r.period.text].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if let h = headline {
                Text(verbatim: h).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            }

            if !compact, !bulletin.problems.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Lavinové problémy")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    ForEach(Array(bulletin.problems.enumerated()), id: \.offset) { _, p in ProblemRow(problem: p) }
                }
            }

            if !compact, !texts.isEmpty {
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(texts, id: \.0) { title, body in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(title).font(.caption.weight(.semibold))
                                Text(verbatim: body).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if bulletin.provider.language != AppLanguage.code {
                            Text(verbatim: bulletin.provider == .topr ? String(localized: "Text je v originále – polsky.")
                                                                      : String(localized: "Text je v originále – slovensky."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text("Podrobnosti").font(.subheadline.weight(.medium))
                }
            }

            HStack(spacing: 4) {
                Text(verbatim: AvalancheText.validity(bulletin))
                if let p = bulletin.published {
                    Text(verbatim: "·")
                    Text("Vydáno \(AvalancheText.date(p, time: true))")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }

    /// the bulletin's main sentence – TOPR has none, its travel advice takes the place
    private var headline: String? { bulletin.highlights ?? bulletin.advice }

    private var texts: [(String, String)] {
        var t: [(String, String)] = []
        if let s = bulletin.advice, bulletin.highlights != nil { t.append((String(localized: "Doporučení"), s)) }
        if let s = bulletin.activity { t.append((String(localized: "Lavinová aktivita"), s)) }
        if let s = bulletin.snowpack { t.append((String(localized: "Sněhová pokrývka"), s)) }
        if let s = bulletin.tendency ?? AvalancheText.tendency(bulletin.tendencyType) { t.append((String(localized: "Vývoj"), s)) }
        return t
    }
}

struct ProblemRow: View {
    let problem: AvalancheBulletin.Problem

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            AspectRose(aspects: Set(problem.aspects))
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: AvalancheText.problem(problem.type)).font(.subheadline.weight(.semibold))
                Text(verbatim: details).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var details: String {
        var parts = [problem.band.text]
        if let p = problem.period.text { parts.append(p) }
        let ordered = AvalancheText.aspectOrder.filter { problem.aspects.contains($0) }
        if !ordered.isEmpty, ordered.count < 8 { parts.append(ordered.map(AvalancheText.aspect).joined(separator: ", ")) }
        if let s = problem.size { parts.append(String(localized: "velikost laviny \(s)")) }
        return parts.joined(separator: " · ")
    }
}

/// Compass rose with the dangerous slope aspects filled.
struct AspectRose: View {
    let aspects: Set<String>

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2 + 2)
            let r = min(size.width, size.height - 6) / 2 - 1
            for (i, a) in AvalancheText.aspectOrder.enumerated() {
                let mid = Double(i) * 45 - 90
                var p = Path()
                p.move(to: c)
                p.addArc(center: c, radius: r, startAngle: .degrees(mid - 22.5), endAngle: .degrees(mid + 22.5), clockwise: false)
                p.closeSubpath()
                ctx.fill(p, with: .color(aspects.contains(a) ? Color.primary.opacity(0.8) : Color.gray.opacity(0.2)))
                ctx.stroke(p, with: .color(Color(uiColor: .secondarySystemGroupedBackground)), lineWidth: 0.8)
            }
            var tick = Path()
            tick.move(to: CGPoint(x: c.x - 3, y: c.y - r - 1))
            tick.addLine(to: CGPoint(x: c.x + 3, y: c.y - r - 1))
            tick.addLine(to: CGPoint(x: c.x, y: c.y - r - 5))
            tick.closeSubpath()
            ctx.fill(tick, with: .color(Color(hex: 0xD64545)))
        }
        .accessibilityElement()
        .accessibilityLabel(AvalancheText.aspectOrder.filter(aspects.contains).map(AvalancheText.aspect).joined(separator: ", "))
    }
}

/// One line per side for the Help tab.
struct AvalancheSummary: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.avalanche
        let order: [AvalancheProvider] = AppLanguage.code == "pl" ? [.topr, .hzs] : [.hzs, .topr]
        if order.allSatisfy({ store.current($0).isEmpty }) {
            Label("Teď není vydaná žádná předpověď", systemImage: "snowflake")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(order) { p in
                    let list = store.current(p)
                    HStack(spacing: 10) {
                        Text(verbatim: Theme.flag(p == .topr ? "PL" : "SK"))
                        if let top = list.map(\.maxLevel).max() {
                            DangerBadge(level: top, size: 22)
                            Text(verbatim: top.numberedTitle).font(.subheadline.weight(.semibold))
                        } else {
                            Text("Teď není vydaná žádná předpověď").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }
}
