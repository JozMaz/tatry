import Foundation

/// The app draws its own base map (TatryStyle.json): terrain, landcover, contours – without
/// third-party trails or peak labels, so only our own trails and names are shown.
enum BaseMap: String, CaseIterable, Identifiable {
    case tatry, satellite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tatry: String(localized: "Turistická mapa")
        case .satellite: String(localized: "Satelitní snímky")
        }
    }

    var symbol: String {
        switch self {
        case .tatry: "map"
        case .satellite: "globe.europe.africa.fill"
        }
    }
}
