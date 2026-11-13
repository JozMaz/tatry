import Foundation
import SwiftData
import Testing
@testable import Tatry

@MainActor
struct AccountTests {
    @Test func googlePKCEMatchesTheRFC() {
        // RFC 7636, appendix B
        #expect(GoogleOAuth.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(GoogleOAuth.redirectScheme(clientID: "1234-abc.apps.googleusercontent.com") == "com.googleusercontent.apps.1234-abc")
        let url = GoogleOAuth.authURL(clientID: "1234-abc.apps.googleusercontent.com", challenge: "c", state: "s", nonce: "n")
        #expect(url.absoluteString.contains("redirect_uri=com.googleusercontent.apps.1234-abc:/oauthredirect"))
    }

    @Test func passwordRulesAreTheServers() {
        // the same cases as backend/test/api.test.ts
        #expect(PasswordRule.missing(in: "horolezec") == [.uppercase, .digit])
        #expect(PasswordRule.missing(in: "Kr1v") == [.length])
        #expect(PasswordRule.missing(in: "Štít2655x").isEmpty)
        #expect(EmailFormat.isValid("jana@example.com"))
        #expect(!EmailFormat.isValid("jana@example"))
    }

    @Test func routeJSONIsWhatTheServerAndAndroidGet() throws {
        let dto = RouteDTO(name: "Rysy", createdAt: 1_700_000_000_000, allowUnmarked: true, outAndBack: false,
                           points: [RoutePoint(lat: 49.1794, lon: 20.0881, poiID: "n123", name: "Rysy")])
        let obj = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(dto)) as? [String: Any])
        #expect(Set(obj.keys) == ["v", "name", "createdAt", "allowUnmarked", "outAndBack", "points"])
        #expect(obj["v"] as? Int == 1)
        // a route another version cannot read is skipped, the rest of the answer still works
        let json = #"{"cursor":3,"more":false,"routes":[{"id":"6f1c2b9e-4d3a-4c8b-9e2f-1a2b3c4d5e6f","updatedAt":5,"deleted":false,"data":{"v":2,"shape":"?"}}]}"#
        let res = try JSONDecoder().decode(SyncResponse.self, from: Data(json.utf8))
        #expect(res.routes.count == 1 && res.routes[0].data == nil)
    }

    @Test func serverVersionsMergeIntoTheStore() throws {
        let container = try ModelContainer(for: Hike.self, PlannedRoute.self, PeakVisit.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = container.mainContext
        let point = [RoutePoint(lat: 49.18, lon: 20.09)]
        func route(_ name: String, updated: Int64, dirty: Bool) -> PlannedRoute {
            let r = PlannedRoute(name: name, points: point, allowUnmarked: false)
            r.updatedAt = Date(timeIntervalSince1970: Double(updated) / 1000)
            r.needsUpload = dirty
            ctx.insert(r)
            return r
        }
        let synced = route("Rysy", updated: 1000, dirty: false)
        let editedHere = route("Kriváň", updated: 5000, dirty: true)     // newer, not sent yet
        let removed = route("Gerlach", updated: 1000, dirty: false)
        let newID = UUID()
        func server(_ id: UUID, _ name: String?, updated: Int64, deleted: Bool = false) -> ServerRoute {
            ServerRoute(id: id.uuidString.lowercased(), updatedAt: updated, deleted: deleted,
                        data: name.map { RouteDTO(name: $0, createdAt: 1, allowUnmarked: false, outAndBack: false, points: point) })
        }
        let changed = AccountStore.apply([
            server(synced.uuid, "Rysy z Popradského plesa", updated: 2000),
            server(editedHere.uuid, "Kriváň (starší)", updated: 3000),
            server(removed.uuid, nil, updated: 2000, deleted: true),
            server(newID, "Svinica", updated: 2500),
        ], to: ctx)
        try ctx.save()

        #expect(changed)
        let all = try ctx.fetch(FetchDescriptor<PlannedRoute>())
        let byName = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
        #expect(Set(byName.keys) == ["Rysy z Popradského plesa", "Kriváň", "Svinica"])
        #expect(byName["Rysy z Popradského plesa"]?.needsUpload == false)
        #expect(byName["Kriváň"]?.needsUpload == true)               // goes up on the next sync
        #expect(byName["Svinica"]?.uuid == newID)
        #expect(byName["Svinica"]?.needsUpload == false)
    }
}

struct NotificationTopicsTests {
    @Test func choicesAreSentInTheServersShape() throws {
        let t = NotificationTopics(avalancheLevel: true, avalancheBulletin: false, closures: true)
        let obj = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as? [String: Bool])
        // backend/src/notify.ts reads exactly these keys
        #expect(obj == ["avalancheLevel": true, "avalancheBulletin": false, "closures": true])
        #expect(t.any && t.count == 2)
        #expect(!NotificationTopics().any)
    }
}
