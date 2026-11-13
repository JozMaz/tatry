#if DEBUG
import Foundation
import CoreLocation

/// Launch arguments for screenshots / manual testing, e.g.
/// `-demoTab routes`, `-demoSelect Rysy`, `-demoPlan "Štrbské Pleso|Popradské pleso|Rysy"`, `-demoBase satellite`.
enum DebugLaunch {
    static func apply(to model: AppModel) {
        let args = ProcessInfo.processInfo.arguments
        func value(_ key: String) -> String? {
            guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        guard let data = model.data else { return }

        if let b = value("-demoBase"), let base = BaseMap(rawValue: b) { model.baseMap = base }
        if let name = value("-demoSelect"), let poi = data.pois.first(where: { $0.name == name }) {
            model.focus(on: poi)
        }
        if let f = value("-demoFocus") {
            let p = f.split(separator: ",").compactMap { Double($0) }
            if p.count == 3 {
                model.focus = FocusRequest(coordinates: [CLLocationCoordinate2D(latitude: p[0], longitude: p[1])], zoom: p[2])
            }
        }
        if let names = value("-demoPlan") {
            for name in names.split(separator: "|") {
                if let poi = data.pois.first(where: { $0.name == String(name) }) { model.addPoint(poi: poi) }
            }
            model.focusOnPlan()
        }
        if let shots = value("-demoShots") {
            Task { await DebugShots.run(shots, model: model) }
        }
        switch value("-demoTab") {
        case "routes": model.selectedTab = .routes
        case "help": model.selectedTab = .help
        default: break
        }
    }
}
#endif
