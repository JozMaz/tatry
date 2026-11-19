import SwiftUI

struct MapScreen: View {
    @Environment(AppModel.self) private var model
    @State private var showSearch = false
    @State private var showSettings = false
    @State private var showPlanSheet = false
    @State private var showAvalanche = false
    @State private var locate: UUID?
    @State private var heading: Double = 0
    @State private var resetNorth: UUID?
    @State private var userIndicator: UserIndicator?

    private var mapState: MapState {
        MapState(
            baseMap: model.baseMap,
            selection: model.selection,
            filters: model.filters,
            activeClosures: model.activeClosures,
            avalanche: model.avalancheOverlay,
            route: model.routeOverlay
        )
    }

    var body: some View {
        @Bindable var model = model
        ZStack(alignment: .top) {
            TatryMapView(
                state: mapState,
                focus: model.focus,
                locate: locate,
                resetNorth: resetNorth,
                onHeading: { heading = $0 },
                bottomInset: model.selection != nil ? 340 : (model.plan != nil ? 210 : 110),
                segmentLookup: { [data = model.data] in data?.segmentByID[$0] },
                onTap: { model.handleMapTap($0) },
                onWaypointTap: { model.handleWaypointTap($0) },
                planning: model.plan != nil,
                onLegTap: { model.handleLegTap($0) },
                onLongPress: { model.handleLongPress(at: $0, metresPerPoint: $1) },
                onDragPoint: { model.dragPoint($0, to: $1, metresPerPoint: $2, finished: $3) },
                onUserIndicator: { userIndicator = $0 },
                onLocatedOutside: { d in model.show(toast: String(localized: "Jsi mimo Tatry – asi \(d.distanceText). Šipka na okraji ukazuje směr."), seconds: TatryMapView.Coordinator.indicatorSeconds) }
            )
            .ignoresSafeArea()

            if let ind = userIndicator {
                Color.clear
                    .overlay(alignment: .topLeading) {
                        UserIndicatorBadge(indicator: ind)
                            .position(ind.point)
                            .onTapGesture { model.show(toast: "Jsi asi \(ind.distance.distanceText) odsud, mimo zobrazenou oblast.") }
                    }
                    .ignoresSafeArea()
                    .transition(.opacity)
            }

            VStack(spacing: 10) {
                topBar
                HStack(alignment: .top) {
                    if let level = model.avalanche.highestNow(), level >= .low {
                        Button { showAvalanche = true } label: { AvalancheChip(level: level) }
                            .buttonStyle(.plain)
                            .transition(.opacity)
                    }
                    Spacer()
                    controls
                }
            }
            .padding(.horizontal, 14)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let toast = model.toast {
                    Text(toast)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .glassEffect(.regular, in: .capsule)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if model.plan != nil {
                    PlannerPanel(onDetail: { showPlanSheet = true })
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if model.filters.avalanche {
                    AvalancheLayerLegend()
                } else if model.filters.slope {
                    SlopeLegend()
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
        // the avalanche layer follows the switch and every new bulletin
        .task(id: "\(model.filters.avalanche)|\(model.avalanche.updated?.timeIntervalSince1970 ?? 0)|\(model.data == nil)") {
            await model.updateAvalancheOverlay()
        }
        .animation(.snappy, value: model.plan != nil)
        .animation(.snappy, value: model.toast)
        .onChange(of: model.offline.online) { _, online in if !online { warnIfNotDownloaded() } }
        .onChange(of: model.baseMap) { _, _ in if !model.offline.online { warnIfNotDownloaded() } }
        .sheet(item: $model.selection) { sel in
            SelectionSheet(selection: sel)
                .presentationDetents([.height(340), .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .height(340)))
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog(model.pendingPoint.map { String(localized: "Kam přidat \($0.point.name ?? "bod")?") } ?? "",
                            isPresented: Binding(get: { model.pendingPoint != nil }, set: { if !$0 { model.pendingPoint = nil } }),
                            titleVisibility: .visible, presenting: model.pendingPoint) { pending in
            Button("Vložit mezi \(pending.between.0) a \(pending.between.1)") { model.resolvePending(between: true) }
            Button("Přidat na konec jako bod \(pending.endNumber)") { model.resolvePending(between: false) }
            Button("Zrušit", role: .cancel) { model.pendingPoint = nil }
        }
        .sheet(isPresented: $showSearch) { SearchView() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        // a tapped notification: avalanche ones open the bulletin, closure ones the map
        .onChange(of: NotificationStore.shared.opened, initial: true) { _, kind in
            guard let kind else { return }
            NotificationStore.shared.opened = nil
            model.selectedTab = .map
            if kind == "avalanche" { showAvalanche = true }
        }
        .sheet(isPresented: $showAvalanche) {
            NavigationStack { AvalancheView(onClose: { showAvalanche = false }) }
        }
        .sheet(isPresented: $showPlanSheet) {
            RoutePlanSheet()
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { showSearch = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    Text("Hledat vrchol, sedlo, pleso…")
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.body)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .frame(height: 48)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)

            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
        }
    }

    private var controls: some View {
        @Bindable var model = model
        return GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                Menu {
                    Picker("Podklad", selection: $model.baseMap) {
                        ForEach(BaseMap.allCases) { b in
                            Label(b.title, systemImage: b.symbol).tag(b)
                        }
                    }
                    Section("Terén") {
                        Toggle("Sklon svahů", isOn: $model.filters.slope)
                        Toggle("Lavinové svahy", isOn: $model.filters.avalanche)
                    }
                    Section("Zobrazit cestičky") {
                        Toggle("Neznačené chodníky", isOn: $model.filters.unmarked)
                        Toggle("Horolezecké přístupy", isOn: $model.filters.restricted)
                        Toggle("Lesní a svážné cesty", isOn: $model.filters.tracks)
                        Toggle("Zaniklé / staré chodníky", isOn: $model.filters.abandoned)
                        Toggle("Horolezecké výstupy", isOn: $model.filters.climbing)
                        Toggle("Obtížnost T1–T6", isOn: $model.filters.difficulty)
                    }
                } label: {
                    controlIcon("square.3.layers.3d")
                }
                .glassEffect(.regular.interactive(), in: .circle)

                Button { resetNorth = UUID() } label: {
                    CompassNeedle(heading: heading)
                        .frame(width: 46, height: 46)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("Natočit mapu na sever")

                Button { locate = UUID() } label: { controlIcon("location.fill") }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("Moje poloha")

                if model.plan == nil {
                    Button { model.startPlan() } label: { controlIcon("point.topright.arrow.triangle.backward.to.point.bottomleft.scurvepath") }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.tint(Theme.routeFill).interactive(), in: .circle)
                        .foregroundStyle(.white)
                        .accessibilityLabel("Naplánovat trasu")
                }
            }
        }
        .padding(.top, 54)
    }

    /// without internet only what is downloaded (or shipped with the app) shows
    private func warnIfNotDownloaded() {
        let pack: OfflineMaps.Pack = model.baseMap == .tatry ? .base : .satellite
        guard !model.offline.isReady(pack) else { return }
        model.show(toast: pack == .base ? String(localized: "Bez internetu – lesy, voda a obce se nenačtou. Stáhni si mapu v Nastavení → Offline mapy.")
                                        : String(localized: "Bez internetu – satelit není stažený (Nastavení → Offline mapy)."), seconds: 6)
    }

    private func controlIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .semibold))
            .frame(width: 46, height: 46)
            .contentShape(Circle())
    }
}

// MARK: - Selection sheet

struct SelectionSheet: View {
    @Environment(AppModel.self) private var model
    let selection: MapSelection

    var body: some View {
        NavigationStack {
            Group {
                switch selection {
                case .poi(let id):
                    if let poi = model.data?.poiByID[id] { POIDetailView(poi: poi, showMapButton: false) }
                case .segment(let id):
                    if let seg = model.data?.segmentByID[id] { SegmentDetailView(segment: seg) }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.selection = nil } label: { Image(systemName: "xmark") }
                }
            }
            .toolbarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Where am I (off screen)

/// Blue arrow at the screen edge pointing to your position + distance.
struct UserIndicatorBadge: View {
    let indicator: UserIndicator

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: "location.north.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .rotationEffect(.radians(indicator.angle + .pi / 2))
                .frame(width: 30, height: 30)
                .background(Color(hex: 0x1E7BF2), in: .circle)
                .overlay(Circle().stroke(.white, lineWidth: 2))
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            Text(indicator.distance.distanceText)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.regularMaterial, in: .capsule)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Tvoje poloha, \(indicator.distance.distanceText)")
    }
}

// MARK: - Slope legend

struct SlopeLegend: View {
    private let classes: [(String, Color)] = [
        ("25°", Color(red: 246 / 255, green: 232 / 255, blue: 98 / 255)),
        ("30°", Color(red: 247 / 255, green: 176 / 255, blue: 52 / 255)),
        ("35°", Color(red: 232 / 255, green: 76 / 255, blue: 48 / 255)),
        ("40°", Color(red: 184 / 255, green: 30 / 255, blue: 140 / 255)),
        ("45°+", Color(red: 92 / 255, green: 40 / 255, blue: 140 / 255)),
    ]

    var body: some View {
        HStack(spacing: 10) {
            Text("Sklon")
                .font(.caption.weight(.semibold))
            ForEach(classes, id: \.0) { label, color in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 14, height: 10)
                    Text(label).font(.caption2.monospacedDigit())
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Compass

/// Compass needle that turns with the map; tap resets to north.
struct CompassNeedle: View {
    let heading: Double

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                Triangle().fill(Color(hex: 0xD64545)).frame(width: 9, height: 13)
                Triangle().fill(Color.secondary.opacity(0.55)).frame(width: 9, height: 13).rotationEffect(.degrees(180))
            }
            Text("N")
                .font(.system(size: 8, weight: .heavy))
                .foregroundStyle(Color(hex: 0xD64545))
                .offset(y: -19)
        }
        .rotationEffect(.degrees(-heading))
        .animation(.easeOut(duration: 0.15), value: heading)
    }
}

nonisolated struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Legend of the avalanche layer: the levels it shows and what it means.
struct AvalancheLayerLegend: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let levels = model.avalancheOverlay.levels.compactMap(DangerLevel.init(rawValue:))
        let noBulletin = AvalancheProvider.allCases.allSatisfy { model.avalanche.current($0).isEmpty }
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Text("Lavinové svahy").font(.caption.weight(.semibold))
                ForEach(levels, id: \.self) { l in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3).fill(l.color).frame(width: 14, height: 10)
                        Text(verbatim: l.numberedTitle).font(.caption2)
                    }
                }
            }
            Text(noBulletin ? String(localized: "Lavinová předpověď teď neplatí."
                ) : levels.isEmpty ? String(localized: "Podle předpovědi teď žádný strmý svah s lavinovým problémem."
                ) : String(localized: "Svahy strmější než 30°, kde podle předpovědi platí lavinový problém (výška a orientace). Sytější = strmější. Jen orientačně – terén vždy posuzuj na místě."))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
