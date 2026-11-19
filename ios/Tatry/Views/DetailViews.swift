import SwiftUI
import Charts

// MARK: - POI detail

struct POIDetailView: View {
    @Environment(AppModel.self) private var model
    let poi: POI
    var showMapButton: Bool
    @State private var showPhoto = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    POIIcon(type: poi.type, size: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(poi.displayName)
                            .font(.title2.bold())
                            .fixedSize(horizontal: false, vertical: true)
                        Text("\(poi.type.title) · \(Theme.flag(poi.country)) \(poi.country == "PL" ? String(localized: "Polsko") : String(localized: "Slovensko"))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if let ele = poi.ele {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text("\(Int(ele.rounded()))")
                                .font(.title.bold())
                                .monospacedDigit()
                            Text(poi.eleEstimated ? "m (odhad)" : "m n. m.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if !poi.alternativeNames.isEmpty {
                    Label(poi.alternativeNames.joined(separator: " · "), systemImage: "character.bubble")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                let routable = model.canRoute(to: poi)
                VStack(alignment: .leading, spacing: 4) {
                    Button { model.addPoint(poi: poi) } label: {
                        Label(model.plan == nil ? String(localized: "Naplánovat trasu") : String(localized: "Přidat do trasy jako bod \((model.plan?.points.count ?? 0) + 1)"), systemImage: "point.topright.arrow.triangle.backward.to.point.bottomleft.scurvepath")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.routeFill)
                    .controlSize(.large)
                    if !routable {
                        Text("Do 1,5 km sem nevede žádná cestička – bod spojím rovnou čarou (přidej body podél cesty).").font(.caption).foregroundStyle(.secondary)
                    }
                }

                if let hut = Contacts.shared.hut(for: poi) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Kontakt", systemImage: "phone").font(.headline)
                        HutContactRow(hut: hut, compact: true)
                        Text("Ověřeno na webu chaty (\(Contacts.shared.checkedText)).").font(.caption2).foregroundStyle(.tertiary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background.secondary, in: .rect(cornerRadius: 18))
                }

                VStack(alignment: .leading, spacing: 8) {
                    if let trailText {
                        InfoRow(icon: "point.topleft.down.to.point.bottomright.curvepath", text: trailText)
                    }
                    if poi.sources.count > 1 || poi.sources.first != "osm" {
                        InfoRow(icon: "square.stack.3d.up", text: "Zdroje: " + poi.sources.map(sourceName).joined(separator: ", "))
                    }
                }

                if let nr = poi.normalRoute {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Normální cesta", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            .font(.headline)
                        Text(nr.route).font(.subheadline)
                        HStack(spacing: 6) {
                            Text("Obtížnost").font(.caption).foregroundStyle(.secondary)
                            Text(nr.grade).font(.caption.weight(.semibold))
                        }
                        WarningBox(text: nr.access, color: Color(hex: 0x1F2328))
                        if let url = URL(string: nr.src.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? nr.src) {
                            Link(destination: url) { Text("Zdroj: Wikipedie (CC BY-SA)").font(.caption) }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background.secondary, in: .rect(cornerRadius: 18))
                }

                if let url = poi.imageURL {
                    VStack(alignment: .leading, spacing: 4) {
                        Button { showPhoto = true } label: {
                            // the frame is set by the screen width; the photo only fills it (as an overlay it
                            // can't make the page wider – a wide panorama used to push everything off screen)
                            Rectangle()
                                .fill(.quaternary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 210)
                                .overlay {
                                    AsyncImage(url: url) { img in
                                        img.resizable().scaledToFill()
                                    } placeholder: {
                                        ProgressView()
                                    }
                                }
                                .clipShape(.rect(cornerRadius: 16))
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.caption.weight(.bold))
                                    .padding(7)
                                    .background(.black.opacity(0.45), in: .circle)
                                    .foregroundStyle(.white)
                                    .padding(8)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Zobrazit fotku")
                        if let credit = poi.imageCredit {
                            Text("Foto: \(credit)").font(.caption2).foregroundStyle(.tertiary).lineLimit(2)
                        }
                    }
                    .fullScreenCover(isPresented: $showPhoto) { PhotoViewer(poi: poi) }
                }

                HStack {
                    if let url = poi.wikipediaURL {
                        Link(destination: url) { Label("Wikipedie", systemImage: "book.closed") }
                            .buttonStyle(.glass)
                    }
                    if showMapButton {
                        Button { model.focus(on: poi) } label: { Label("Na mapě", systemImage: "map") }
                            .buttonStyle(.glass)
                    }
                }
            }
            .padding(20)
        }
    }

    private var trailText: String? {
        // a gully is an area – the distance of its named point from a trail says nothing (valleys, streams,
        // meadows … have no detail at all, see POIType.isSelectable)
        if poi.type == .gully { return nil }
        switch poi.trailDistance {
        case 0: return String(localized: "Leží přímo na cestičce")
        case let d? where d < 200: return String(localized: "\(d) m od nejbližší cestičky")
        default:
            return poi.type == .peak || poi.type == .saddle || poi.type == .rock
                ? String(localized: "Bez cestičky v okolí – horolezecký terén") : String(localized: "Bez cestičky v okolí")
        }
    }

    private func sourceName(_ s: String) -> String {
        switch s {
        case "osm": "OpenStreetMap"
        case "zbgis": "ZBGIS (SK)"
        case "prng": "PRNG (PL)"
        case "wikidata": "Wikidata"
        default: s
        }
    }
}

// MARK: - Segment detail

struct SegmentDetailView: View {
    @Environment(AppModel.self) private var model
    let segment: TrailSegment

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    TrailBadge(segment: segment)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(segment.title)
                            .font(.title3.bold())
                            .fixedSize(horizontal: false, vertical: true)
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 0) {
                    metric(segment.length.distanceText, String(localized: "délka"))
                    metric(Double(segment.ascent).metresText, String(localized: "stoupání ↑"))
                    metric(Double(segment.descent).metresText, String(localized: "klesání ↓"))
                    if let lo = segment.eleMin, let hi = segment.eleMax {
                        metric("\(lo.formatted())–\(hi.formatted())", String(localized: "výška m"))
                    }
                }

                if segment.profile.count > 2 {
                    ElevationProfileView(profile: segment.profile, length: segment.length)
                }

                VStack(alignment: .leading, spacing: 8) {
                    if let sac = segment.sacTitle {
                        InfoRow(icon: "figure.climbing", text: String(localized: "Obtížnost \(sac)"))
                    }
                    if !segment.routes.isEmpty {
                        InfoRow(icon: "signpost.right", text: segment.routes.joined(separator: "\n"))
                    }
                    if segment.noDogs {
                        InfoRow(icon: "pawprint", text: String(localized: "Psi sem nesmí (podle TANAP)"))
                    }
                    if segment.isExtreme {
                        WarningBox(text: segment.kind == .climb
                                   ? String(localized: "Horolezecký výstup\(segment.grade.map { " (obtížnost \($0))" } ?? ""). Vyžaduje lezecké dovednosti, jištění a v TANAPu/TPN horolezecké oprávnění.")
                                   : String(localized: "Velmi náročný terén (\(segment.sacTitle ?? "T5–T6")): exponované lezení, často bez stopy. Jen pro zkušené, v parku jen s horským vůdcem."),
                                   color: Color(hex: 0x1F2328))
                    }
                    if segment.kind == .abandoned {
                        WarningBox(text: String(localized: "Zaniklý nebo starý, dnes neudržovaný chodník – v terénu může být sotva patrný."), color: Color(hex: 0x8C7A66))
                    }
                    if let closedNow = segment.closedNowText {
                        WarningBox(text: closedNow + (model.data?.meta.map { " – stav k \($0.version)" } ?? ""), color: Color(hex: 0xC2410C))
                    }
                    if segment.source == "zbgis" {
                        InfoRow(icon: "map", text: String(localized: "Doplněno ze slovenské státní mapy ZBGIS (v OpenStreetMap chybí)"))
                    } else if segment.source == "bdot" {
                        InfoRow(icon: "map", text: String(localized: "Doplněno z polské státní mapy BDOT10k (v OpenStreetMap chybí)"))
                    } else if segment.source == "tpn" {
                        InfoRow(icon: "map", text: String(localized: "Taternický přístup k jeskyni (podle TPN) – jen pro jeskyňáře a horolezce"))
                    }
                    if let v = segment.visibilityTitle {
                        InfoRow(icon: "eye.slash", text: v)
                    }
                    if segment.informal {
                        InfoRow(icon: "figure.walk", text: String(localized: "Neoficiální, vyšlapaná stezka"))
                    }
                    if let aidText = segment.aidDescription {
                        InfoRow(icon: "link", text: String(localized: "Zajištění: \(aidText) (podle TPN)"))
                    } else if segment.aid {
                        InfoRow(icon: "link", text: String(localized: "Zajištěno řetězy nebo lany"))
                    }
                    if segment.cairns {
                        InfoRow(icon: "square.stack.3d.up.fill", text: String(localized: "Značeno kamennými mužíky"))
                    }
                    if let h = segment.hazardTitle {
                        WarningBox(text: "Pozor: \(h).", color: Color(hex: 0xD9534F))
                    }
                    if let c = segment.closure {
                        WarningBox(text: c.isActive() ? String(localized: "Zimní uzávěra \(c.text) – právě platí, chodník je uzavřený.") : String(localized: "Zimní uzávěra \(c.text)."),
                                   color: Color(hex: 0x5B7FA6))
                    } else if segment.closed == "snow" {
                        WarningBox(text: String(localized: "Uzavřeno při sněhové pokrývce."), color: Color(hex: 0x5B7FA6))
                    } else if segment.closed == "winter" {
                        WarningBox(text: String(localized: "V zimním období uzavřeno (TPN)."), color: Color(hex: 0x5B7FA6))
                    }
                    if segment.kind == .restricted {
                        WarningBox(text: String(localized: "Mimo značené chodníky. V TANAPu i TPN je sem vstup povolen jen s horským vůdcem nebo členům horolezeckých organizací (a jen v povolené sezóně)."), color: Theme.restricted)
                    } else if segment.kind == .unmarked {
                        WarningBox(text: String(localized: "Neznačená cestička. V národním parku je pohyb mimo značené chodníky zpravidla zakázán."), color: Theme.unmarked)
                    }
                }
            }
            .padding(20)
        }
    }

    private var subtitle: String {
        var parts = [segment.kind.title]
        if !segment.colors.isEmpty { parts.append(segment.colors.map(Theme.colorName).joined(separator: " + ")) }
        parts.append(Theme.flag(segment.country))
        return parts.joined(separator: " · ")
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Building blocks

struct ElevationProfileView: View {
    let profile: [Int]
    let length: Double

    var body: some View {
        let lo = Double(profile.min() ?? 0), hi = Double(profile.max() ?? 0)
        let pad = max(20, (hi - lo) * 0.15)
        let step = length / Double(max(profile.count - 1, 1))
        VStack(alignment: .leading, spacing: 6) {
            Text("Výškový profil").font(.subheadline.weight(.semibold))
            Chart {
                ForEach(Array(profile.enumerated()), id: \.offset) { i, e in
                    AreaMark(
                        x: .value(String(localized: "Vzdálenost"), Double(i) * step / 1000),
                        yStart: .value("Min", lo - pad),
                        yEnd: .value(String(localized: "Výška"), Double(e))
                    )
                    .foregroundStyle(LinearGradient(colors: [Theme.spruce.opacity(0.45), Theme.spruce.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value(String(localized: "Vzdálenost"), Double(i) * step / 1000), y: .value(String(localized: "Výška"), Double(e)))
                        .foregroundStyle(Theme.spruce)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
            .chartYScale(domain: (lo - pad)...(hi + pad))
            .chartXAxisLabel("km")
            .frame(height: 130)
        }
    }
}

struct POIIcon: View {
    let type: POIType
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            Circle().fill(Theme.color(for: type))
            Image(systemName: type.symbol)
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

struct TrailBadge: View {
    let segment: TrailSegment

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(.white)
            if segment.colors.isEmpty {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Theme.color(for: segment.kind))
                    .frame(width: 30, height: 6)
            } else {
                VStack(spacing: 3) {
                    ForEach(segment.colors, id: \.self) { c in
                        RoundedRectangle(cornerRadius: 2).fill(Theme.trail(c)).frame(width: 30, height: 6)
                    }
                }
            }
        }
        .frame(width: 48, height: 48)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.3), lineWidth: 1))
    }
}

struct InfoRow: View {
    let icon: String
    let text: String

    var body: some View {
        Label {
            Text(text).font(.subheadline)
        } icon: {
            Image(systemName: icon).foregroundStyle(Theme.spruce)
        }
    }
}

struct WarningBox: View {
    let text: String
    let color: Color

    var body: some View {
        Label {
            Text(text).font(.footnote)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(color)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.1), in: .rect(cornerRadius: 14))
    }
}

struct POIRow: View {
    @Environment(AppModel.self) private var model
    let poi: POI

    var body: some View {
        HStack(spacing: 12) {
            POIIcon(type: poi.type, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(poi.displayName).font(.body.weight(.medium)).lineLimit(1)
                Text(([Theme.flag(poi.country)] + poi.alternativeNames.prefix(1)).joined(separator: " "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let t = poi.eleText {
                Text(t).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}
