import Foundation
import CoreLocation

/// Verified emergency numbers and contacts of staffed huts (contacts.json, each with its source).
nonisolated struct Contacts: Decodable, Sendable {
    struct Phone: Decodable, Sendable, Hashable {
        let dial: String
        let label: String
        var url: URL? { URL(string: "tel:" + dial.filter { $0.isNumber || $0 == "+" }) }

        /// "+421 910 125 756" – the number part of the label
        var number: String {
            let digits = label.prefix { $0.isNumber || $0 == "+" || $0 == " " }
            let n = digits.trimmingCharacters(in: .whitespaces)
            return n.filter(\.isNumber).count >= 3 ? n : label
        }

        /// "rezervace · 14–20 h" – what the number is for, if the label says
        var detail: String? {
            let rest = label.dropFirst(label.prefix { $0.isNumber || $0 == "+" || $0 == " " }.count)
            var t = rest.trimmingCharacters(in: .whitespaces)
            while let f = t.first, "–-—".contains(f) { t = String(t.dropFirst()).trimmingCharacters(in: .whitespaces) }
            t = t.replacingOccurrences(of: " (", with: " · ").replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
            guard !t.isEmpty else { return nil }
            // the purpose (Czech in the data) in the app's language; hours etc. stay as they are
            let parts = t.components(separatedBy: " · ")
            return ([Self.purpose(parts[0])] + parts.dropFirst()).joined(separator: " · ")
        }

        private static func purpose(_ p: String) -> String {
            switch p {
            case "rezervace": String(localized: "rezervace")
            case "rezervace ubytování": String(localized: "rezervace ubytování")
            case "recepce": String(localized: "recepce")
            case "chata": String(localized: "chata")
            case "chatárka": String(localized: "chatárka")
            case "provoz chaty": String(localized: "provoz chaty")
            case "restaurace": String(localized: "restaurace")
            case "ubytování": String(localized: "ubytování")
            case "pevná linka": String(localized: "pevná linka")
            case "mobil": String(localized: "mobil")
            case "podle webu chaty": String(localized: "podle webu chaty")
            case "podle provozovatele": String(localized: "podle provozovatele")
            case "jen v nezbytných případech": String(localized: "jen v nezbytných případech")
            default: p
            }
        }
    }

    struct Emergency: Decodable, Sendable, Identifiable {
        let id: String
        private let titleText: LocalizedText
        private let subtitleText: LocalizedText
        let numbers: [Phone]
        private let noteText: LocalizedText
        let source: String
        var title: String { titleText.text }
        var subtitle: String { subtitleText.text }
        var note: String { noteText.text }

        private enum CodingKeys: String, CodingKey {
            case id, titleText = "title", subtitleText = "subtitle", numbers, noteText = "note", source
        }
    }

    struct App: Decodable, Sendable, Identifiable {
        let name: String
        let country: String
        let url: String
        let ios: String?
        private let noteText: LocalizedText
        let source: String
        var id: String { name }
        var note: String { noteText.text }

        private enum CodingKeys: String, CodingKey { case name, country, url, ios, noteText = "note", source }
    }

    struct Hut: Decodable, Sendable, Identifiable {
        let name: String
        let aliases: [String]
        let country: String
        let phones: [Phone]
        let website: String?
        let source: String
        private let noteText: LocalizedText
        let lat: Double?
        let lon: Double?
        var id: String { name }
        var note: String { noteText.text }

        private enum CodingKeys: String, CodingKey { case name, aliases, country, phones, website, source, noteText = "note", lat, lon }
        var coordinate: CLLocationCoordinate2D? {
            guard let lat, let lon else { return nil }
            return CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
    }

    let checked: String
    let emergency: [Emergency]
    let apps: [App]
    let huts: [Hut]

    static let shared: Contacts = {
        guard let url = Bundle.main.url(forResource: "contacts", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let c = try? JSONDecoder().decode(Contacts.self, from: data) else {
            return Contacts(checked: "", emergency: [], apps: [], huts: [])
        }
        return c
    }()

    /// Contact of a hut place from the map (by name, or by position within 150 m).
    func hut(for poi: POI) -> Hut? {
        let key = poi.name.searchFolded
        if let h = huts.first(where: { ([$0.name] + $0.aliases).contains { $0.searchFolded == key } }) { return h }
        guard poi.type == .hut else { return nil }
        return huts.first { h in
            guard let c = h.coordinate else { return false }
            return Router.metres(c, poi.coordinate) < 150
        }
    }

    /// "12. 11. 2026"
    var checkedText: String {
        let p = checked.split(separator: "-").compactMap { Int($0) }
        return p.count == 3 ? "\(p[2]). \(p[1]). \(p[0])" : checked
    }
}
