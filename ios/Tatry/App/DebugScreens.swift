#if DEBUG
import SwiftUI
import UIKit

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
        print("SHOTS done")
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
