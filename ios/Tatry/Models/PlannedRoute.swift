import Foundation
import SwiftData

/// A route planned from points on the map. Only the points are stored – the path itself is
/// computed again from the current trail data, so saved routes stay valid after data updates.
@Model
final class PlannedRoute {
    var uuid: UUID = UUID()
    var name: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var pointsData: Data = Data()
    var allowUnmarked: Bool = false
    var outAndBack: Bool = false
    /// changed on this iPhone and not yet on the server (with an account; see AccountStore.sync)
    var needsUpload: Bool = true

    init(uuid: UUID = UUID(), name: String, points: [RoutePoint], allowUnmarked: Bool) {
        self.uuid = uuid
        self.name = name
        self.createdAt = Date()
        self.updatedAt = Date()
        self.pointsData = (try? JSONEncoder().encode(points)) ?? Data()
        self.allowUnmarked = allowUnmarked
    }

    var points: [RoutePoint] {
        get { (try? JSONDecoder().decode([RoutePoint].self, from: pointsData)) ?? [] }
        set { pointsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}

/// "I was on top" – one ascent of a peak. No longer shown (the feature was removed 2026-11-13);
/// the model stays in the store so that ascents saved by older versions are kept.
@Model
final class PeakVisit {
    var uuid: UUID = UUID()
    var poiID: String = ""
    var date: Date = Date()
    var note: String = ""

    init(poiID: String, date: Date, note: String = "") {
        self.uuid = UUID()
        self.poiID = poiID
        self.date = date
        self.note = note
    }
}
