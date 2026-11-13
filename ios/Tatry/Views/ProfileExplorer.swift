import SwiftUI
import Charts

/// Visible part of the elevation profile (km × m) – zoom / pan / vertical stretch like a trading chart.
struct ChartViewport: Equatable {
    var x: ClosedRange<Double>
    var y: ClosedRange<Double>
    /// height follows the visible part until the user stretches it by hand
    var autoY = true
    let totalX: ClosedRange<Double>

    static let minSpanX = 0.15        // km
    static let minSpanY = 15.0        // m

    init(totalKm: Double, y: ClosedRange<Double>) {
        totalX = 0...max(totalKm, Self.minSpanX)
        x = totalX
        self.y = y
    }

    /// `scale` > 1 zooms in, around `anchor` (km) which stays under the fingers.
    mutating func zoomX(scale: Double, anchor: Double, from base: ClosedRange<Double>) {
        let total = totalX.upperBound - totalX.lowerBound
        let span = min(max((base.upperBound - base.lowerBound) / max(scale, 0.01), Self.minSpanX), total)
        let t = (anchor - base.lowerBound) / max(base.upperBound - base.lowerBound, 1e-9)
        setX(lower: anchor - t * span, span: span)
    }

    /// Moves the visible part by `dx` km (positive = later on the route).
    mutating func panX(by dx: Double, from base: ClosedRange<Double>) {
        setX(lower: base.lowerBound + dx, span: base.upperBound - base.lowerBound)
    }

    /// `factor` > 1 shows a bigger height range (flatter), < 1 stretches the profile.
    mutating func scaleY(by factor: Double, from base: ClosedRange<Double>, limit: ClosedRange<Double>) {
        let mid = (base.lowerBound + base.upperBound) / 2
        let maxSpan = max((limit.upperBound - limit.lowerBound) * 4, Self.minSpanY)
        let span = min(max((base.upperBound - base.lowerBound) * factor, Self.minSpanY), maxSpan)
        y = (mid - span / 2)...(mid + span / 2)
        autoY = false
    }

    private mutating func setX(lower: Double, span: Double) {
        let lo = min(max(lower, totalX.lowerBound), totalX.upperBound - span)
        x = lo...(lo + span)
    }

    var isZoomed: Bool { x != totalX || !autoY }
}

/// Full-screen elevation profile: pinch to zoom, drag to move, drag the height scale to stretch,
/// hold to read the height and slope at a spot.
struct ProfileExplorer: View {
    let result: RouteResult
    var title: String = String(localized: "Výškový profil")
    var label: (Int) -> String? = { "\($0 + 1)" }
    @Environment(\.dismiss) private var dismiss

    @State private var vp: ChartViewport
    @State private var baseX: ClosedRange<Double>?
    @State private var baseY: ClosedRange<Double>?
    @State private var cross: Double?          // km under the finger while reading values

    private let samples: [ProfilePoint]

    init(result: RouteResult, title: String = String(localized: "Výškový profil"), label: @escaping (Int) -> String? = { "\($0 + 1)" }) {
        self.result = result
        self.title = title
        self.label = label
        var s: [ProfilePoint] = []
        for p in result.profile {
            if let last = s.last, p.distance <= last.distance + 0.5 {
                s[s.count - 1] = ProfilePoint(distance: last.distance, elevation: (last.elevation + p.elevation) / 2)
            } else {
                s.append(p)
            }
        }
        samples = s
        let total = (result.pointDistances.last ?? s.last?.distance ?? 0) / 1000
        _vp = State(initialValue: ChartViewport(totalKm: total, y: ProfileExplorer.fit(s, 0...max(total, 0.15))))
    }

    /// height range of the samples within `x` (km) with a little air above and below
    static func fit(_ s: [ProfilePoint], _ x: ClosedRange<Double>) -> ClosedRange<Double> {
        let vis = s.filter { x.contains($0.distance / 1000) }.map(\.elevation)
        let lo = vis.min() ?? s.map(\.elevation).min() ?? 0, hi = vis.max() ?? s.map(\.elevation).max() ?? 100
        let pad = max(15, (hi - lo) * 0.1)
        return (lo - pad)...(hi + pad)
    }

    private var allY: ClosedRange<Double> { Self.fit(samples, vp.totalX) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                readout
                chart
                    .padding(.horizontal, 8)
                hint
            }
            .padding(.vertical, 8)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .close) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Celá trasa") { withAnimation(.snappy) { reset() } }
                        .disabled(!vp.isZoomed)
                }
            }
        }
    }

    // MARK: Chart

    private var markers: [(Int, Double, String)] {
        let all: [(Int, Double, String)] = result.pointDistances.enumerated().compactMap { k, d in
            let idx = result.markerPoints.indices.contains(k) ? result.markerPoints[k] : k
            return label(idx).map { (k, d / 1000, $0) }
        }.filter { vp.x.contains($0.1) }
        let gap = (vp.x.upperBound - vp.x.lowerBound) * 0.06
        var out: [(Int, Double, String)] = []
        for m in all where out.last.map({ m.1 - $0.1 >= gap }) ?? true { out.append(m) }
        return out
    }

    private var chart: some View {
        let visible = samples.filter { $0.distance / 1000 >= vp.x.lowerBound - 0.3 && $0.distance / 1000 <= vp.x.upperBound + 0.3 }
        return Chart {
            ForEach(visible, id: \.self) { p in
                AreaMark(x: .value("km", p.distance / 1000), yStart: .value("min", vp.y.lowerBound), yEnd: .value("m", p.elevation))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [Theme.route.opacity(0.32), Theme.route.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("km", p.distance / 1000), y: .value("m", p.elevation))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Theme.route)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            ForEach(markers, id: \.0) { _, d, text in
                RuleMark(x: .value("km", d))
                    .foregroundStyle(Theme.route.opacity(0.25))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .annotation(position: .top, spacing: 2) {
                        Text(text).font(.caption.weight(.bold)).foregroundStyle(Theme.route)
                    }
            }
            if let x = cross, let e = elevation(atKm: x) {
                RuleMark(x: .value("km", x)).foregroundStyle(Color.primary.opacity(0.5))
                PointMark(x: .value("km", x), y: .value("m", e))
                    .symbolSize(70)
                    .foregroundStyle(Theme.route)
            }
        }
        .chartXScale(domain: vp.x)
        .chartYScale(domain: vp.y)
        .chartPlotStyle { $0.clipped() }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { v in
                AxisGridLine()
                AxisValueLabel {
                    if let d = v.as(Double.self) { Text("\(d.formatted(.number.precision(.fractionLength(0...2)))) km") }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 6)) { v in
                AxisGridLine()
                AxisValueLabel {
                    if let e = v.as(Double.self) { Text("\(Int(e)) m") }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                if let plotFrame = proxy.plotFrame {
                    let plot = geo[plotFrame]
                    ZStack(alignment: .topLeading) {
                        // the plot: pinch = zoom, drag = move, hold = read values, double tap = whole route
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .frame(width: plot.width, height: plot.height)
                            .offset(x: plot.minX, y: plot.minY)
                            .gesture(panGesture(plot: plot))
                            .simultaneousGesture(zoomGesture(plot: plot))
                            .simultaneousGesture(readGesture(proxy: proxy, plot: plot))
                            .onTapGesture(count: 2) { withAnimation(.snappy) { reset() } }
                        // the height scale on the right: drag up / down = stretch, double tap = automatic
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .frame(width: max(geo.size.width - plot.maxX, 44), height: plot.height)
                            .offset(x: plot.maxX, y: plot.minY)
                            .gesture(heightGesture())
                            .onTapGesture(count: 2) {
                                withAnimation(.snappy) {
                                    vp.autoY = true
                                    vp.y = Self.fit(samples, vp.x)
                                }
                            }
                    }
                }
            }
        }
    }

    // MARK: Gestures

    private func panGesture(plot: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                guard cross == nil else { return }
                let base = baseX ?? vp.x
                if baseX == nil { baseX = vp.x }
                let kmPerPoint = (base.upperBound - base.lowerBound) / max(plot.width, 1)
                vp.panX(by: -Double(v.translation.width) * kmPerPoint, from: base)
                if vp.autoY { vp.y = Self.fit(samples, vp.x) }
            }
            .onEnded { _ in baseX = nil }
    }

    private func zoomGesture(plot: CGRect) -> some Gesture {
        MagnifyGesture()
            .onChanged { v in
                let base = baseX ?? vp.x
                if baseX == nil { baseX = vp.x }
                let fx = Double((v.startLocation.x - plot.minX) / max(plot.width, 1))
                let anchor = base.lowerBound + min(max(fx, 0), 1) * (base.upperBound - base.lowerBound)
                vp.zoomX(scale: Double(v.magnification), anchor: anchor, from: base)
                if vp.autoY { vp.y = Self.fit(samples, vp.x) }
            }
            .onEnded { _ in baseX = nil }
    }

    private func readGesture(proxy: ChartProxy, plot: CGRect) -> some Gesture {
        LongPressGesture(minimumDuration: 0.3)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                if case .second(true, let drag?) = value {
                    let x = drag.location.x
                    if let km: Double = proxy.value(atX: x) { cross = min(max(km, vp.x.lowerBound), vp.x.upperBound) }
                } else if case .second(true, nil) = value, cross == nil {
                    cross = (vp.x.lowerBound + vp.x.upperBound) / 2
                }
            }
            .onEnded { _ in cross = nil }
    }

    private func heightGesture() -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                let base = baseY ?? vp.y
                if baseY == nil { baseY = vp.y }
                // drag up = stretch the profile (smaller height range), down = flatten it
                vp.scaleY(by: exp(Double(v.translation.height) / 180), from: base, limit: allY)
            }
            .onEnded { _ in baseY = nil }
    }

    private func reset() {
        vp.x = vp.totalX
        vp.autoY = true
        vp.y = Self.fit(samples, vp.totalX)
    }

    // MARK: Values under the finger

    private func elevation(atKm km: Double) -> Double? {
        let d = km * 1000
        guard let j = samples.firstIndex(where: { $0.distance >= d }) else { return samples.last?.elevation }
        if j == 0 { return samples[0].elevation }
        let a = samples[j - 1], b = samples[j]
        let t = (d - a.distance) / max(b.distance - a.distance, 0.001)
        return a.elevation + t * (b.elevation - a.elevation)
    }

    /// slope in % over ±40 m around the spot
    private func slope(atKm km: Double) -> Double? {
        guard let a = elevation(atKm: max(km - 0.04, 0)), let b = elevation(atKm: min(km + 0.04, vp.totalX.upperBound)) else { return nil }
        let run = (min(km + 0.04, vp.totalX.upperBound) - max(km - 0.04, 0)) * 1000
        return run > 1 ? (b - a) / run * 100 : nil
    }

    @ViewBuilder
    private var readout: some View {
        HStack(spacing: 16) {
            if let x = cross, let e = elevation(atKm: x) {
                value("\(x.formatted(.number.precision(.fractionLength(2)))) km", "od startu")
                value("\(Int(e.rounded())) m", String(localized: "výška"))
                if let s = slope(atKm: x) { value("\(s >= 0 ? "+" : "")\(Int(s.rounded())) %", "sklon") }
            } else {
                value("\(vp.x.lowerBound.formatted(.number.precision(.fractionLength(1))))–\(vp.x.upperBound.formatted(.number.precision(.fractionLength(1)))) km", "zobrazeno")
                value(result.stats.ascent.metresText, String(localized: "stoupání"))
                value(result.stats.descent.metresText, String(localized: "klesání"))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(.background.secondary, in: .rect(cornerRadius: 16))
        .padding(.horizontal, 16)
        .animation(nil, value: cross)
    }

    private func value(_ v: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var hint: some View {
        Text("Dva prsty: přiblížit · Tažení: posunout · Tažení po výškách vpravo: roztáhnout výšku · Podržet: odečíst výšku a sklon · Dvojí ťuknutí: celá trasa")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
    }
}
