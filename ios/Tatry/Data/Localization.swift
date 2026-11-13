import Foundation

/// The app's language (Czech, Slovak or Polish – iOS picks it from the phone's languages; it can also
/// be set per app in Settings → Tatry → Language).
nonisolated enum AppLanguage {
    static var code: String {
        let c = Bundle.main.preferredLocalizations.first ?? "cs"
        return ["cs", "sk", "pl"].contains(c) ? c : "cs"
    }
    /// the language of place names that goes first for places on the state border
    static var placeNames: String { code == "pl" ? "pl" : "sk" }
}

/// A text from the data in several languages: {"cs": …, "sk": …, "pl": …} (or one plain string).
nonisolated struct LocalizedText: Decodable, Sendable, Hashable {
    let values: [String: String]

    init(_ text: String) { values = ["cs": text] }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) {
            values = ["cs": s]
        } else {
            values = try c.decode([String: String].self)
        }
    }

    var text: String { values[AppLanguage.code] ?? values["cs"] ?? values.values.first ?? "" }
}
