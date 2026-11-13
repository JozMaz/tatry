import SwiftUI
import Charts
import UniformTypeIdentifiers

extension UTType {
    static let gpx = UTType(importedAs: "com.topografix.gpx", conformingTo: .xml)
}

// MARK: - Panel over the map while planning

struct PlannerPanel: View {
    @Environment(AppModel.self) private var model
    let onDetail: () -> Void
    @State private var showSave = false
    @State private var name = ""
    @State private var confirmClose = false

    var body: some View {
        let plan = model.plan ?? RoutePlan()
        let r = model.routeResult
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(plan.name.isEmpty ? String(localized: "Nová trasa") : plan.name)
                    .font(.headline)
                    .lineLimit(1)
                if !plan.points.isEmpty {
                    Text(Self.pointsText(plan.points.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                Spacer(minLength: 4)
                iconButton("xmark", String(localized: "Zavřít plánování")) {
                    if plan.dirty && plan.points.count >= 2 { confirmClose = true } else { model.closePlan() }
                }
            }

            if let r, plan.points.count >= 2 {
                RouteMetrics(stats: r.stats, compact: true)
            }

            if let k = plan.selectedLeg, k + 1 < plan.points.count {
                legRow(plan, k, r)
            } else if let sel = plan.selected, let i = plan.points.firstIndex(where: { $0.id == sel }) {
                pointRow(plan, i, sel, r)
            } else if let (text, problem) = hint(plan, r) {
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(problem ? Color(hex: 0xC2410C) : .secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 8) {
                iconButton("arrow.uturn.backward", String(localized: "Zpět")) { model.undoPlan() }
                    .disabled(plan.history.isEmpty)
                Button { onDetail() } label: {
                    Label("Profil", systemImage: "chart.xyaxis.line")
                        .font(.subheadline)
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(.glass)
                .disabled(plan.points.isEmpty)
                Spacer(minLength: 4)
                Button {
                    name = plan.name
                    showSave = true
                } label: {
                    Label("Uložit", systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.routeFill)
                .disabled(plan.points.count < 2)
            }
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .alert("Uložit trasu", isPresented: $showSave) {
            TextField(model.defaultName(plan.points), text: $name)
            Button("Uložit") { model.savePlan(name: name) }
            Button("Zrušit", role: .cancel) {}
        }
        .confirmationDialog("Trasa není uložená", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Uložit") {
                name = plan.name
                showSave = true
            }
            Button("Zahodit změny", role: .destructive) { model.closePlan() }
        }
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 22)
        }
        .buttonStyle(.glass)
        .accessibilityLabel(label)
    }

    /// Selected point: one line – what it is, back here, more, delete.
    private func pointRow(_ plan: RoutePlan, _ i: Int, _ sel: UUID, _ r: RouteResult?) -> some View {
        let pt = plan.points[i]
        return HStack(spacing: 8) {
            if let n = model.mainNumber(i) { NumberBadge(number: n) } else { ShapeDot() }
            Text(pt.name != nil ? model.pointTitle(i) : r?.elevation(atPoint: i).map { "\(Int($0.rounded())) m n. m." } ?? String(localized: "Bod"))
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 4)
            if i < plan.points.count - 1 {
                iconButton("arrow.uturn.backward.circle", String(localized: "Sem zpět – přidat tento bod na konec")) { model.addCopyAtEnd(sel) }
            }
            Menu {
                if i < plan.points.count - 1 {
                    Button("Sem zpět (přidat na konec)", systemImage: "arrow.uturn.backward.circle") { model.addCopyAtEnd(sel) }
                }
                if pt.free {
                    Button("Přichytit na cestu", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { model.setFree(sel, false) }
                } else {
                    Button("Odpojit od cesty", systemImage: "scribble") { model.setFree(sel, true) }
                }
                Button(pt.shape ? String(localized: "Očíslovat bod") : String(localized: "Jen tečka (bez čísla)"),
                       systemImage: pt.shape ? "number.circle" : "circle.dotted") { model.toggleShape(sel) }
                Button("Smazat body před", systemImage: "arrow.left.to.line") { model.trim(before: sel) }
                    .disabled(i == 0)
                Button("Smazat body za", systemImage: "arrow.right.to.line") { model.trim(after: sel) }
                    .disabled(i == plan.points.count - 1)
            } label: {
                Image(systemName: "ellipsis").frame(width: 22, height: 22)
            }
            .buttonStyle(.glass)
            .accessibilityLabel("Další možnosti bodu")
            Button(role: .destructive) { model.removePoint(sel) } label: {
                Image(systemName: "trash").frame(width: 22, height: 22)
            }
            .buttonStyle(.glass)
            .accessibilityLabel("Odebrat bod")
        }
    }

    /// The tapped leg: follow trails, or a straight line (shortcut / off-trail).
    @ViewBuilder
    private func legRow(_ plan: RoutePlan, _ k: Int, _ r: RouteResult?) -> some View {
        let a = model.mainNumber(k).map(String.init) ?? "·", b = model.mainNumber(k + 1).map(String.init) ?? "·"
        let endsFree = plan.points[k].free || plan.points[k + 1].free
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Úsek \(a) → \(b)").font(.subheadline.weight(.semibold)).fixedSize()
                if let leg = r?.legs[safe: k] {
                    Text("\(leg.stats.length.distanceText) · ↑\(Int(leg.stats.ascent.rounded())) ↓\(Int(leg.stats.descent.rounded())) m")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Picker("Úsek", selection: Binding(get: { endsFree || plan.points[k].direct }, set: { model.setDirect(leg: k, $0) })) {
                Text("Po cestách").tag(false)
                Text("Přímo").tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(endsFree)
        }
    }

    /// Only when it helps: first steps, or something is wrong.
    private func hint(_ plan: RoutePlan, _ r: RouteResult?) -> (String, Bool)? {
        switch plan.points.count {
        case 0: return (String(localized: "Podrž prst na mapě nebo ťukni na vrchol, sedlo či chatu."), false)
        case 1: return (String(localized: "Přidej další bod – cesta se najde sama."), false)
        default: break
        }
        if let r {
            if let leg = r.unconnectedLegs.first {
                let a = model.mainNumber(leg).map(String.init) ?? "\(leg + 1)", b = model.mainNumber(leg + 1).map(String.init) ?? "\(leg + 2)"
                return (String(localized: "Body \(a) a \(b) nejde propojit po cestičkách."), true)
            }
            let off = r.offMarkedMetres
            if off >= 50 { return (String(localized: "\(off.distanceText) mimo značené chodníky."), true) }
        }
        return nil
    }

    /// "1 bod / 3 body / 5 bodů" – plural forms per language come from the string catalog
    static func pointsText(_ n: Int) -> String { String(localized: "\(n) bodů") }
}

struct RouteMetrics: View {
    let stats: RouteStats
    var compact = false

    var body: some View {
        HStack(spacing: 0) {
            metric(stats.length.distanceText, String(localized: "délka"), "point.topleft.down.to.point.bottomright.curvepath")
            metric(stats.ascent.metresText, String(localized: "stoupání"), "arrow.up.right")
            metric(stats.descent.metresText, String(localized: "klesání"), "arrow.down.right")
            metric(stats.hours.hoursText, String(localized: "chůze"), "clock")
        }
    }

    private func metric(_ value: String, _ label: String, _ icon: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(compact ? .subheadline.weight(.semibold) : .headline)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Label(label, systemImage: icon)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .labelStyle(.titleOnly)
        }
        .frame(maxWidth: .infinity)
    }
}

struct ShapeDot: View {
    var body: some View {
        Circle().strokeBorder(Theme.routeFill, lineWidth: 2.2).background(Circle().fill(.white)).frame(width: 12, height: 12)
    }
}

struct NumberBadge: View {
    let number: Int
    var size: CGFloat = 24

    var body: some View {
        Text("\(number)")
            .font(.system(size: size * 0.5, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Theme.routeFill, in: .circle)
    }
}

// MARK: - Points, profile, warnings

struct RoutePlanSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showProfile = false

    var body: some View {
        let plan = model.plan ?? RoutePlan()
        let r = model.routeResult
        NavigationStack {
            List {
                if let r, plan.points.count >= 2 {
                    Section {
                        VStack(spacing: 14) {
                            RouteMetrics(stats: r.stats)
                            if r.profile.count > 1 {
                                RouteProfileChart(result: r, label: { model.mainNumber($0).map(String.init) })
                                    .frame(height: 170)
                                    .contentShape(.rect)
                                    .onTapGesture { showProfile = true }
                                    .overlay(alignment: .topLeading) {
                                        Button { showProfile = true } label: {
                                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                                .font(.caption.weight(.semibold))
                                                .padding(6)
                                                .background(.background.secondary, in: .circle)
                                        }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(Theme.route)
                                        .accessibilityLabel("Otevřít profil přes celou obrazovku")
                                    }
                            }
                        }
                        .padding(.vertical, 6)
                    } footer: {
                        Text("Čas chůze bez přestávek podle normy DIN 33466 (4 km/h, 300 m/h nahoru, 500 m/h dolů). V náročném terénu počítej s víc.")
                    }
                }

                Section {
                    let stops = mainStops(plan)
                    ForEach(Array(stops.enumerated()), id: \.element) { k, i in
                        stopRow(plan, r, index: i, next: k + 1 < stops.count ? stops[k + 1] : nil)
                    }
                    // hold a point and drag it – no edit mode needed
                    .onMove { from, to in
                        guard let f = from.first else { return }
                        model.moveStop(plan.points[stops[f]].id, before: to < stops.count ? plan.points[stops[to]].id : nil)
                    }
                } header: {
                    Text("Body")
                } footer: {
                    Text("Pořadí změníš podržením bodu a přetažením. Smažeš ho tažením doleva, ťuknutím ho uvidíš na mapě.")
                }

                do {
                    Section {
                        Button { model.reversePlan() } label: { Label("Obrátit směr", systemImage: "arrow.uturn.right") }
                        Button {
                            model.focusOnPlan()
                            dismiss()
                        } label: { Label("Ukázat celou trasu", systemImage: "map") }
                        if plan.outAndBack {        // only older routes have it – the way back is now planned by hand
                            Toggle(isOn: Binding(get: { model.plan?.outAndBack ?? false }, set: { model.setOutAndBack($0) })) {
                                Label("Tam i zpět stejnou cestou", systemImage: "arrow.left.arrow.right")
                            }
                        }
                        Toggle(isOn: Binding(get: { model.plan?.allowUnmarked ?? false }, set: { model.setAllowUnmarked($0) })) {
                            Label("Používat i neznačené cesty", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        }
                    } footer: {
                        Text("Bez neznačených cest vede trasa po značených chodnících; neznačenou cestu použije jen u bodu, který na ní leží.")
                    }

                    if let r {
                        let warnings = model.warnings(for: r)
                        if !warnings.isEmpty {
                            Section("Upozornění") {
                                ForEach(warnings, id: \.self) { w in
                                    WarningBox(text: w.text, color: w.color)
                                        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(plan.name.isEmpty ? String(localized: "Trasa") : plan.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } }
            }
            .fullScreenCover(isPresented: $showProfile) {
                if let r {
                    ProfileExplorer(result: r, title: plan.name.isEmpty ? String(localized: "Výškový profil") : plan.name,
                                    label: { model.mainNumber($0).map(String.init) })
                }
            }
        }
    }

    /// indices of the numbered points (the small dots only shape the line between them)
    private func mainStops(_ plan: RoutePlan) -> [Int] {
        plan.points.indices.filter { model.mainNumber($0) != nil }
    }

    /// One stop of the itinerary: number, name, height – and the stretch to the next stop.
    private func stopRow(_ plan: RoutePlan, _ r: RouteResult?, index i: Int, next: Int?) -> some View {
        let id = plan.points[i].id
        let stretch = next.flatMap { j in r.map { stretchStats($0, from: i, to: j) } }
        return Button {
            model.selectPoint(id)
            model.focus = FocusRequest(coordinates: [r?.anchors[safe: i] ?? plan.points[i].coordinate], zoom: 15)
            dismiss()
        } label: {
            HStack(alignment: .top, spacing: 12) {
                NumberBadge(number: model.mainNumber(i) ?? i + 1)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(model.pointTitle(i)).font(.body.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        if let e = r?.elevation(atPoint: i) {
                            Text("\(Int(e.rounded())) m").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Image(systemName: "line.3.horizontal")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    if let st = stretch {
                        if st.connected {
                            HStack(spacing: 10) {
                                Label(st.stats.length.distanceText, systemImage: "arrow.down")
                                Text("↑\(Int(st.stats.ascent.rounded())) ↓\(Int(st.stats.descent.rounded())) m")
                                Text(st.stats.hours.hoursText)
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .labelStyle(.titleAndIcon)
                        } else {
                            Text("k dalšímu bodu nevede cesta").font(.caption).foregroundStyle(Color(hex: 0xC2410C))
                        }
                    }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button(role: .destructive) { model.removePoint(id) } label: { Label("Smazat", systemImage: "trash") }
                .tint(.red)
        }
    }

    /// Legs i ..< j added up (the dots between two numbered points), DIN time for the whole stretch.
    private func stretchStats(_ r: RouteResult, from i: Int, to j: Int) -> (stats: RouteStats, connected: Bool) {
        var st = RouteStats()
        var ok = true
        for k in i..<j where r.legs.indices.contains(k) {
            st.add(r.legs[k].stats)
            ok = ok && r.legs[k].connected
        }
        st.hours = RouteStats.walkingHours(length: st.length, up: st.ascent, down: st.descent)
        return (st, ok)
    }
}

struct RouteProfileChart: View {
    let result: RouteResult
    /// number shown above a point marker (nil = shape dot, no marker)
    var label: (Int) -> String? = { "\($0 + 1)" }

    private var totalKm: Double { max((result.pointDistances.last ?? result.profile.last?.distance ?? 0) / 1000, 0.05) }

    /// strictly increasing distances – samples where two stretches meet share a distance, and the
    /// rounded curve draws stray lines through such duplicates
    private var samples: [ProfilePoint] {
        var out: [ProfilePoint] = []
        for p in result.profile {
            if let last = out.last, p.distance <= last.distance + 0.5 {
                out[out.count - 1] = ProfilePoint(distance: last.distance, elevation: (last.elevation + p.elevation) / 2)
            } else {
                out.append(p)
            }
        }
        return out
    }

    /// numbered points; labels kept apart (≥ 7 % of the route) – the start and the end always shown
    private var markers: [(Int, Double, String)] {
        let all: [(Int, Double, String)] = result.pointDistances.enumerated().compactMap { k, d in
            let idx = result.markerPoints.indices.contains(k) ? result.markerPoints[k] : k
            return label(idx).map { (k, d / 1000, $0) }
        }
        let gap = totalKm * 0.07
        var out: [(Int, Double, String)] = []
        for (n, m) in all.enumerated() {
            if let prev = out.last, m.1 - prev.1 < gap {
                if n == all.count - 1 {                         // the end wins over a crowded neighbour
                    if out.count > 1 { out.removeLast() }
                    if let p = out.last, m.1 - p.1 < gap, out.count > 1 { out.removeLast() }
                    out.append(m)
                }
                continue
            }
            out.append(m)
        }
        return out
    }

    var body: some View {
        let lo = result.eleMin ?? 0, hi = result.eleMax ?? 0
        let pad = max(25, (hi - lo) * 0.1)
        Chart {
            ForEach(samples, id: \.self) { p in
                // monotone curve: gently rounded, never overshoots the real heights
                AreaMark(x: .value("km", p.distance / 1000), yStart: .value("min", lo - pad), yEnd: .value("m", p.elevation))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [Theme.route.opacity(0.32), Theme.route.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("km", p.distance / 1000), y: .value("m", p.elevation))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Theme.route)
                    .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
            ForEach(markers, id: \.0) { _, d, text in
                RuleMark(x: .value("km", d))
                    .foregroundStyle(Theme.route.opacity(0.25))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .annotation(position: .top, spacing: 2) {
                        Text(text).font(.caption2.weight(.bold)).foregroundStyle(Theme.route)
                    }
            }
        }
        .chartXScale(domain: 0...totalKm)
        .chartYScale(domain: (lo - pad)...(hi + pad))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { v in
                AxisGridLine()
                AxisValueLabel {
                    if let d = v.as(Double.self) { Text(d == 0 ? "0" : "\(d.formatted(.number.precision(.fractionLength(0...1)))) km") }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine()
                AxisValueLabel {
                    if let e = v.as(Double.self) { Text("\(Int(e)) m") }
                }
            }
        }
    }
}

// MARK: - Saved routes (tab)

struct RoutesView: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false

    var body: some View {
        NavigationStack {
            Group {
                if model.routes.isEmpty {
                    ContentUnavailableView {
                        Label("Zatím žádné trasy", systemImage: "point.topright.arrow.triangle.backward.to.point.bottomleft.scurvepath")
                    } description: {
                        Text("Na mapě podrž prst na cestičce nebo ťukni na vrchol, sedlo či chatu a přidávej body. Appka mezi nimi najde nejlepší cestu po značených chodnících.")
                    } actions: {
                        Button("Naplánovat trasu") { model.startPlan() }
                            .buttonStyle(.glassProminent)
                            .tint(Theme.routeFill)
                    }
                } else {
                    List {
                        Section {
                            ForEach(model.routes) { route in
                                Button { model.open(route) } label: { RouteRow(route: route) }
                                    .foregroundStyle(.primary)
                            }
                            .onDelete { idx in
                                let items = idx.map { model.routes[$0] }
                                for r in items { model.delete(r) }
                            }
                        } footer: {
                            if let a = model.account.account {
                                Text("Zálohováno na účet \(a.email ?? "Apple ID"). Stažením dolů načteš změny z dalších zařízení.")
                            } else {
                                Text("Trasy jsou jen v tomto iPhonu. Přihlas se v Nastavení na mapě, ať o ně nepřijdeš a máš je i na dalším telefonu.")
                            }
                        }
                    }
                    .refreshable { await model.account.sync() }
                }
            }
            .navigationTitle("Trasy")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { importing = true } label: { Label("Importovat GPX", systemImage: "square.and.arrow.down") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.startPlan() } label: { Label("Nová trasa", systemImage: "plus") }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.gpx, .xml]) { result in
                if case .success(let url) = result { model.importGPX(url) }
            }
        }
    }
}

struct RouteRow: View {
    @Environment(AppModel.self) private var model
    let route: PlannedRoute

    var body: some View {
        let pts = route.points
        VStack(alignment: .leading, spacing: 5) {
            Text(route.name).font(.headline).lineLimit(1)
            if let s = model.routeStats[route.uuid] {
                Text("\(s.length.distanceText) · ↑ \(Int(s.ascent.rounded())) m · ↓ \(Int(s.descent.rounded())) m · \(s.hours.hoursText)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            let names = pts.compactMap(\.name)
            if !names.isEmpty {
                Text(names.count > 4 ? ([names[0], names[1], "…", names[names.count - 1]]).joined(separator: " → ") : names.joined(separator: " → "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 3)
    }
}

// MARK: - Model helpers for the planner views

struct RouteWarning: Hashable {
    let text: String
    let color: Color
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

extension RouteResult {
    var offMarkedMetres: Double {
        metresByKind.filter { !Router.isMarked($0.key) }.values.reduce(0, +)
    }

    func elevation(atPoint i: Int) -> Double? {
        guard pointDistances.indices.contains(i), !profile.isEmpty else { return nil }
        let d = pointDistances[i]
        return profile.min { abs($0.distance - d) < abs($1.distance - d) }?.elevation
    }
}

extension AppModel {
    /// "Rysy" / name of the trail the point lies on.
    func pointTitle(_ i: Int) -> String {
        guard let plan, plan.points.indices.contains(i) else { return "" }
        if let n = plan.points[i].name {
            // a guidepost named only by its number: "Rozcestí 5807"
            if n.allSatisfy(\.isNumber), let id = plan.points[i].poiID, let t = data?.poiByID[id]?.type { return "\(t.title) \(n)" }
            return n
        }
        if plan.points[i].shape { return String(localized: "Bod") }
        if plan.points[i].free { return String(localized: "Bod mimo cesty") }
        if let r = routeResult, r.snaps.indices.contains(i), let s = r.snaps[i], let data {
            let seg = data.segments[s.segment]
            if let n = seg.wayName ?? seg.routes.first { return n }
            if !seg.colors.isEmpty { return String(localized: "Bod na \(seg.colors.map(Theme.colorName).joined(separator: " + ")) značce") }
            return String(localized: "Bod na cestičce")
        }
        return String(localized: "Bod mimo cestičky")
    }

    func warnings(for r: RouteResult) -> [RouteWarning] {
        guard let data else { return [] }
        var out: [RouteWarning] = []
        let pts = plan?.points ?? []
        for (i, s) in r.snaps.enumerated() where s == nil && !(pts.indices.contains(i) && pts[i].free) {
            out.append(RouteWarning(text: String(localized: "Bod \(i + 1) neleží u žádné cestičky."), color: Color(hex: 0xC2410C)))
        }
        for leg in r.unconnectedLegs where r.snaps[leg] != nil && r.snaps[leg + 1] != nil {
            out.append(RouteWarning(text: String(localized: "Body \(leg + 1) a \(leg + 2) se nepodařilo propojit po cestičkách."), color: Color(hex: 0xC2410C)))
        }
        if r.offTrailMetres >= 20 {
            out.append(RouteWarning(text: String(localized: "\(r.offTrailMetres.distanceText) vede mimo cestičky (rovné čáry mezi body). Délka a převýšení jsou podle terénního modelu, skutečná cesta bývá delší a pomalejší."), color: Color(hex: 0x6B6F7A)))
        }
        let off = r.offMarkedMetres
        if off >= 20 {
            let restricted = (r.metresByKind[.restricted] ?? 0) + (r.metresByKind[.climb] ?? 0) + (r.metresByKind[.abandoned] ?? 0)
            var t = String(localized: "\(off.distanceText) trasy vede mimo značené chodníky")
            if restricted >= 20 { t += String(localized: " (z toho \(restricted.distanceText) horolezecký nebo zaniklý terén)") }
            t += String(localized: ". V TANAPu i TPN je pohyb mimo značené chodníky zakázán – výjimky má jen doprovod horského vůdce a horolezci.")
            out.append(RouteWarning(text: t, color: Theme.restricted))
        }
        let segs = r.segmentIDs.compactMap { data.segmentByID[$0] }
        var closures: [String: [String]] = [:]
        for s in segs {
            if let c = s.closure, c.isActive() { closures[c.text, default: []].append(s.title) }
        }
        for (text, titles) in closures.sorted(by: { $0.key < $1.key }) {
            let names = Array(Set(titles)).sorted().prefix(2).joined(separator: ", ")
            out.append(RouteWarning(text: String(localized: "Právě platí zimní uzávěra \(text): \(names)\(titles.count > 2 ? " a další" : "")."), color: Color(hex: 0x5B7FA6)))
        }
        for t in Set(segs.compactMap(\.closedNowText)).sorted() {
            out.append(RouteWarning(text: t, color: Color(hex: 0xC2410C)))
        }
        if segs.contains(where: \.isExtreme) {
            out.append(RouteWarning(text: String(localized: "Trasa vede velmi náročným terénem (T5–T6) – lezení, expozice."), color: Color(hex: 0x1F2328)))
        }
        if let h = segs.compactMap(\.hazardTitle).first {
            out.append(RouteWarning(text: "Na trase: \(h).", color: Color(hex: 0xD9534F)))
        }
        if segs.contains(where: { $0.aid }) {
            out.append(RouteWarning(text: String(localized: "Na trase jsou úseky zajištěné řetězy."), color: Color(hex: 0xE39B2D)))
        }
        return out
    }
}
