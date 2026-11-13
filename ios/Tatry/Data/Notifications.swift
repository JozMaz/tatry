import SwiftUI
import UIKit
import UserNotifications

// Push notifications the user turns on in Settings (all off by default; iOS asks for permission only
// when the first one is switched on): avalanche level changed, new avalanche bulletin, winter trail
// closures. No account needed – the server gets only this device's push address and the choices.

nonisolated struct NotificationTopics: Codable, Equatable, Sendable {
    var avalancheLevel = false
    var avalancheBulletin = false
    var closures = false

    var any: Bool { avalancheLevel || avalancheBulletin || closures }
    var count: Int { [avalancheLevel, avalancheBulletin, closures].filter { $0 }.count }
}

extension TatryAPI {
    func registerDevice(token: String, topics: NotificationTopics, environment: String) async throws {
        struct Body: Encodable { let token: String; let platform = "ios"; let environment: String; let lang: String; let topics: NotificationTopics }
        try await sendNoContent("PUT", "v1/devices", Body(token: token, environment: environment, lang: AppLanguage.code, topics: topics))
    }

    func testNotification(token: String, environment: String) async throws {
        struct Body: Encodable { let token: String; let environment: String; let lang: String }
        try await sendNoContent("POST", "v1/devices/test", Body(token: token, environment: environment, lang: AppLanguage.code))
    }
}

@Observable
final class NotificationStore {
    static let shared = NotificationStore()

    private(set) var topics: NotificationTopics
    private(set) var status: UNAuthorizationStatus = .notDetermined
    private(set) var busy = false
    var error: String?
    /// the user tapped a notification – "avalanche" / "closures" (the map screen opens what fits)
    var opened: String?

    private var token: String? {
        didSet { UserDefaults.standard.set(token, forKey: "notify.token") }
    }
    /// the server does not know the current choice yet (no signal when it changed)
    private var pending = false

    /// development builds get pushes from Apple's sandbox, App Store builds from production
    private static var environment: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    private init() {
        if let d = UserDefaults.standard.data(forKey: "notify.topics"), let t = try? JSONDecoder().decode(NotificationTopics.self, from: d) {
            topics = t
        } else {
            topics = NotificationTopics()
        }
        token = UserDefaults.standard.string(forKey: "notify.token")
        pending = UserDefaults.standard.bool(forKey: "notify.pending")
    }

    var canTest: Bool { topics.any && token != nil && status == .authorized }

    /// at launch and on return to the app: is it still allowed, is the push address current
    func refresh() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if topics.any && status == .authorized {
            UIApplication.shared.registerForRemoteNotifications()   // the address can change – iOS hands it over again
        }
        // the app's language changed (Settings → Taternik → Jazyk) – the messages should follow it
        if topics.any && UserDefaults.standard.string(forKey: "notify.lang") != AppLanguage.code { markPending() }
        if pending { await upload() }
    }

    func set(_ keyPath: WritableKeyPath<NotificationTopics, Bool>, _ on: Bool) async {
        error = nil
        var t = topics
        t[keyPath: keyPath] = on
        if on && status != .authorized {
            let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            guard granted else { return }    // not allowed: the switch stays off (the screen explains why)
        }
        topics = t
        if let d = try? JSONEncoder().encode(t) { UserDefaults.standard.set(d, forKey: "notify.topics") }
        if t.any { UIApplication.shared.registerForRemoteNotifications() }
        markPending()
        await upload()
    }

    /// AppDelegate: iOS handed over the push address
    func didRegister(_ deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        guard hex != token else { return }
        token = hex
        markPending()
        Task { await upload() }
    }

    func sendTest() async {
        guard let token, let url = ServerConfig.apiURL else { return }
        busy = true
        error = nil
        do {
            try await TatryAPI(base: url).testNotification(token: token, environment: Self.environment)
        } catch {
            self.error = NotificationText.message(for: error)
        }
        busy = false
    }

    private func markPending() {
        pending = true
        UserDefaults.standard.set(true, forKey: "notify.pending")
    }

    private func upload() async {
        guard pending, let token, let url = ServerConfig.apiURL else { return }
        do {
            try await TatryAPI(base: url).registerDevice(token: token, topics: topics, environment: Self.environment)
            UserDefaults.standard.set(AppLanguage.code, forKey: "notify.lang")
            pending = false
            UserDefaults.standard.set(false, forKey: "notify.pending")
        } catch {
            // offline: stays pending, sent on the next start / return to the app
            if !(error is CancellationError) && (error as? APIError) != .offline { self.error = NotificationText.message(for: error) }
        }
    }
}

enum NotificationText {
    static func message(for error: Error) -> String {
        if case APIError.server(_, let code) = error {
            switch code {
            case "push_not_configured": return String(localized: "Server zatím upozornění neposílá.")
            case "push_token_invalid", "push_failed": return String(localized: "Upozornění se nepodařilo doručit. Zkus to za chvíli znovu.")
            default: break
            }
        }
        return AccountText.message(for: error)
    }
}

/// Receives the push address from iOS and decides how notifications show while the app is open.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        NotificationStore.shared.didRegister(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NotificationStore.shared.error = String(localized: "iPhone se nepodařilo přihlásit k upozorněním. Zkus to později znovu.")
    }

    /// shown as a banner even when the app is open
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let kind = response.notification.request.content.userInfo["kind"] as? String
        await MainActor.run { NotificationStore.shared.opened = kind ?? "avalanche" }
    }
}
