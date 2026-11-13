import Foundation
import SwiftData

/// Hike log of the first prototype (trail segments + places). No longer shown – the model stays
/// in the store so that data saved by older versions is kept.
@Model
final class Hike {
    var uuid: UUID = UUID()
    var title: String = ""
    var date: Date = Date()
    var note: String = ""
    var segmentIDs: [String] = []
    var poiIDs: [String] = []
    var createdAt: Date = Date()

    init(title: String, date: Date, note: String = "", segmentIDs: [String] = [], poiIDs: [String] = []) {
        self.uuid = UUID()
        self.title = title
        self.date = date
        self.note = note
        self.segmentIDs = segmentIDs
        self.poiIDs = poiIDs
        self.createdAt = Date()
    }
}
