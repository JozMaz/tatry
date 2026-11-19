#if DEBUG
import SwiftUI
import UIKit
import CoreLocation

/// Screens of the screenshot tour: `-demoShots all` (or a comma separated list) – the app opens each
/// screen in light and dark mode and saves a picture of its window to Documents/shots/<name>.png
/// (copy them to the Mac with `xcrun devicectl device copy from … --domain-type appDataContainer`).
enum DebugScreen: String, CaseIterable, Identifiable {
    case settings, settingsAccount, signIn, register, code, codeError, resetCode, forgot, offline, avalanche, search
    /// the planned route's sheet – shown by the tour after it planned a demo route
    case plan

    var id: String { rawValue }

    @ViewBuilder var view: some View {
        switch self {
        case .settings, .settingsAccount: SettingsView()
        case .signIn: NavigationStack { SignInView() }
        case .register: NavigationStack { SignInView(mode: .register, email: "jana.novakova@example.com", password: "Horolezec", password2: "Horol") }
        case .code: NavigationStack { CodeView(request: CodeRequest(email: "jana.novakova@example.com", reset: false)) }
        case .codeError: NavigationStack { CodeView(request: CodeRequest(email: "jana.novakova@example.com", reset: false),
                                                     error: String(localized: "Tenhle e-mail už je ověřený. Přihlas se heslem.")) }
        case .resetCode: NavigationStack { CodeView(request: CodeRequest(email: "jana.novakova@example.com", reset: true)) }
        case .forgot: NavigationStack { ForgotPasswordView(email: "jana.novakova@example.com") }
        case .offline: NavigationStack { OfflineMapsView() }
        case .avalanche: NavigationStack { AvalancheView() }
        case .search: SearchView()
        case .plan: RoutePlanSheet()
        }
    }
}

enum DebugShots {
    /// the tour: sheets, then the tabs, then a place detail – each in light and dark mode
    static func run(_ list: String, model: AppModel) async {
        let screens = list == "all" ? DebugScreen.allCases.filter { $0 != .plan } : list.split(separator: ",").compactMap { DebugScreen(rawValue: String($0)) }
        let extras = list == "all" || list.contains("tabs")
        for style in [UIUserInterfaceStyle.light, .dark] {
            window?.overrideUserInterfaceStyle = style
            let suffix = style == .dark ? "-dark" : ""
            for s in screens {
                model.account.debugPretend(s == .settingsAccount ? .init(userId: "demo", provider: "email", email: "jana.novakova@example.com") : nil)
                model.debugScreen = s
                try? await Task.sleep(for: .seconds(1.6))
                snapshot(s.rawValue + suffix)
                model.debugScreen = nil
                try? await Task.sleep(for: .seconds(0.8))
            }
            model.account.debugPretend(nil)
            if extras {
                for (tab, name) in [(AppTab.routes, "routes"), (.help, "help")] {
                    model.selectedTab = tab
                    try? await Task.sleep(for: .seconds(1.2))
                    snapshot(name + suffix)
                }
                model.selectedTab = .map
                if let rysy = model.data?.pois.first(where: { $0.name == "Rysy" }) {
                    model.focus(on: rysy)
                    try? await Task.sleep(for: .seconds(2.0))
                    snapshot("poi" + suffix)
                    model.selection = nil
                    try? await Task.sleep(for: .seconds(0.8))
                }
                // a planned route: the panel over the map and its sheet
                for name in ["Štrbské Pleso", "Popradské pleso", "Rysy"] {
                    if let poi = model.data?.pois.first(where: { $0.name == name }) { model.addPoint(poi: poi) }
                }
                model.focusOnPlan()
                try? await Task.sleep(for: .seconds(2.0))
                snapshot("planPanel" + suffix)
                model.debugScreen = .plan
                try? await Task.sleep(for: .seconds(1.8))
                snapshot("planSheet" + suffix)
                model.debugScreen = nil
                try? await Task.sleep(for: .seconds(0.8))
                model.closePlan()
            }
        }
        window?.overrideUserInterfaceStyle = .unspecified
        if list == "all" || list.contains("layers") { await layers(model) }
        if list == "all" || list.contains("names") { await names(model) }
        print("SHOTS done")
    }

    /// the map with the difficulty badges and the avalanche layer (made-up bulletin: 3 above 1800 m, wind slab N–E)
    static func layers(_ model: AppModel) async {
        model.filters.difficulty = true
        model.focus = FocusRequest(coordinates: [.init(latitude: 49.1795, longitude: 20.0865)], zoom: 14.3)   // Rysy
        try? await Task.sleep(for: .seconds(3))
        snapshot("sac")
        model.focus = FocusRequest(coordinates: [.init(latitude: 49.2185, longitude: 20.0350)], zoom: 14.6)   // Orla Perć
        try? await Task.sleep(for: .seconds(3))
        snapshot("sac2")
        model.focus = FocusRequest(coordinates: [.init(latitude: 49.158, longitude: 20.085)], zoom: 13.8)    // Popradské pleso – easy trails
        try? await Task.sleep(for: .seconds(3))
        snapshot("sac3")

        model.filters.avalanche = true
        try? await Task.sleep(for: .seconds(2))
        func b(_ region: String, _ aspects: [String], from: Int) -> AvalancheBulletin {
            AvalancheBulletin(id: region, provider: region.hasPrefix("PL") ? .topr : .hzs, regions: [.init(id: region, name: nil)], published: .now,
                              validFrom: .now.addingTimeInterval(-3600), validTo: .now.addingTimeInterval(3600),
                              ratings: [.init(level: .considerable, band: .init(lower: .metres(from), upper: nil), period: .allDay),
                                        .init(level: .moderate, band: .init(lower: nil, upper: .metres(from)), period: .allDay)],
                              problems: [.init(type: "wind_slab", aspects: aspects, band: .init(lower: .metres(from), upper: nil), size: 2, period: .allDay),
                                         .init(type: "persistent_weak_layers", aspects: ["N", "NE"], band: .init(lower: .metres(1500), upper: nil), size: 2, period: .allDay)],
                              highlights: nil, activity: nil, snowpack: nil, advice: nil, tendency: nil, tendencyType: nil)
        }
        model.debugAvalancheOverlay(["SK-01": b("SK-01", ["NW", "N", "NE", "E"], from: 1800), "SK-02": b("SK-02", ["NW", "N", "NE", "E"], from: 1800),
                                     "SK-03": b("SK-03", ["NW", "N", "NE", "E"], from: 1800), "PL-12": b("PL-12", ["N", "NE", "E", "SE"], from: 1600)])
        model.focus = FocusRequest(coordinates: [.init(latitude: 49.195, longitude: 20.06)], zoom: 12.2)
        try? await Task.sleep(for: .seconds(3.5))
        snapshot("aval")
        model.focus = FocusRequest(coordinates: [.init(latitude: 49.172, longitude: 20.13)], zoom: 14)
        try? await Task.sleep(for: .seconds(3.5))
        snapshot("aval2")
        model.filters.avalanche = false
        model.filters.difficulty = false   // the tour turned them on – back to the default
    }

    /// names of valleys and gullies written along them, and a gully's detail (no distance from a trail)
    static func names(_ model: AppModel) async {
        model.focus = FocusRequest(coordinates: [.init(latitude: 49.205, longitude: 19.86)], zoom: 12.4)    // Western Tatras valleys
        try? await Task.sleep(for: .seconds(3))
        snapshot("names-valleys")
        model.focus = FocusRequest(coordinates: [.init(latitude: 49.193, longitude: 20.075)], zoom: 14.6)   // gullies above Morskie Oko
        try? await Task.sleep(for: .seconds(3))
        snapshot("names-gullies")
        // a gully shows its area; a valley (no known boundary) only moves the map to its name
        for name in ["Szeroki Żleb Buczynowy", "Dolina Roztoki"] {
            if let poi = model.data?.pois.first(where: { $0.name == name && [.valley, .gully].contains($0.type) }) {
                model.focus(on: poi)
                try? await Task.sleep(for: .seconds(3))
                snapshot("area-" + name)
                model.selection = nil
                try? await Task.sleep(for: .seconds(0.8))
            }
        }
        if let gully = model.data?.pois.first(where: { $0.type == .gully && $0.trailDistance != nil && ($0.trailDistance ?? 999) < 200 }) {
            model.focus(on: gully)
            try? await Task.sleep(for: .seconds(2.5))
            snapshot("names-gully-detail")
            model.selection = nil
        }
    }

    private static var window: UIWindow? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first
    }

    static func snapshot(_ name: String) {
        guard let w = window else { return }
        let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
        let dir = URL.documentsDirectory.appending(path: "shots", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? img.pngData()?.write(to: dir.appending(path: name + ".png"))
    }
}
#endif
