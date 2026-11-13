import AuthenticationServices
import CryptoKit
import Foundation
import Security
import SwiftData
import SwiftUI

// Account (Sign in with Apple / Google / e-mail + password) and backup + sync of saved routes through
// the app's server (backend/). Without an account the routes stay only on this iPhone, as before.

// MARK: - Configuration

nonisolated enum ServerConfig {
    /// Config/Tatry.xcconfig → Info.plist (TatryAPIURL); a local server through Config/Local.xcconfig
    static var apiURL: URL? {
        guard let s = Bundle.main.object(forInfoDictionaryKey: "TatryAPIURL") as? String, !s.isEmpty else { return nil }
        return URL(string: s)
    }

    /// iOS OAuth client of the Google Cloud project, e.g. 1234-abc.apps.googleusercontent.com
    static var googleClientID: String? {
        guard let s = Bundle.main.object(forInfoDictionaryKey: "TatryGoogleClientID") as? String, !s.isEmpty else { return nil }
        return s
    }
}

// MARK: - API

nonisolated struct SignInResult: Decodable, Sendable {
    let token: String
    let userId: String
    let provider: String
    let email: String?
}

nonisolated enum APIError: Error, Equatable {
    case notConfigured
    case offline
    case server(status: Int, code: String)
    case invalidResponse
}

/// The route as the server keeps it (the same JSON on iOS and Android).
nonisolated struct RouteDTO: Codable, Sendable, Equatable {
    var v = 1
    var name: String
    var createdAt: Int64
    var allowUnmarked: Bool
    var outAndBack: Bool
    var points: [RoutePoint]
}

nonisolated struct SyncChange: Encodable, Sendable {
    let id: String
    let updatedAt: Int64
    let deleted: Bool
    let data: RouteDTO?
}

nonisolated struct ServerRoute: Decodable, Sendable {
    let id: String
    let updatedAt: Int64
    let deleted: Bool
    /// nil also when another app version sent something this one does not understand – then it is skipped
    let data: RouteDTO?

    private enum CodingKeys: String, CodingKey { case id, updatedAt, deleted, data }

    init(id: String, updatedAt: Int64, deleted: Bool, data: RouteDTO?) {
        self.id = id; self.updatedAt = updatedAt; self.deleted = deleted; self.data = data
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        updatedAt = try c.decode(Int64.self, forKey: .updatedAt)
        deleted = try c.decode(Bool.self, forKey: .deleted)
        data = try? c.decodeIfPresent(RouteDTO.self, forKey: .data)
    }
}

nonisolated struct SyncResponse: Decodable, Sendable {
    let cursor: Int
    let more: Bool
    let routes: [ServerRoute]
}

nonisolated struct TatryAPI: Sendable {
    let base: URL

    private struct Empty: Codable {}
    private struct ErrorBody: Decodable { let error: String }

    func appleSignIn(identityToken: String, authorizationCode: String?, nonce: String) async throws -> SignInResult {
        var body = ["identityToken": identityToken, "nonce": nonce]
        if let authorizationCode { body["authorizationCode"] = authorizationCode }
        return try await send("POST", "v1/auth/apple", body)
    }

    func googleSignIn(idToken: String, nonce: String) async throws -> SignInResult {
        try await send("POST", "v1/auth/google", ["idToken": idToken, "nonce": nonce])
    }

    func register(email: String, password: String) async throws {
        let _: Empty = try await send("POST", "v1/auth/register", ["email": email, "password": password, "lang": AppLanguage.code])
    }

    func verify(email: String, code: String) async throws -> SignInResult {
        try await send("POST", "v1/auth/verify", ["email": email, "code": code])
    }

    func login(email: String, password: String) async throws -> SignInResult {
        try await send("POST", "v1/auth/login", ["email": email, "password": password, "lang": AppLanguage.code])
    }

    func resend(email: String) async throws {
        let _: Empty = try await send("POST", "v1/auth/resend", ["email": email, "lang": AppLanguage.code])
    }

    func forgotPassword(email: String) async throws {
        let _: Empty = try await send("POST", "v1/auth/password/forgot", ["email": email, "lang": AppLanguage.code])
    }

    func resetPassword(email: String, code: String, password: String) async throws -> SignInResult {
        try await send("POST", "v1/auth/password/reset", ["email": email, "code": code, "password": password])
    }

    func logout(token: String) async throws {
        let _: Empty = try await send("POST", "v1/auth/logout", Optional<Empty>.none, token: token)
    }

    func deleteAccount(token: String) async throws {
        let _: Empty = try await send("DELETE", "v1/account", Optional<Empty>.none, token: token)
    }

    func sync(token: String, cursor: Int, changes: [SyncChange]) async throws -> SyncResponse {
        struct Body: Encodable { let cursor: Int; let changes: [SyncChange] }
        return try await send("POST", "v1/routes/sync", Body(cursor: cursor, changes: changes), token: token)
    }

    /// a request answered with no content (204 / 202)
    func sendNoContent<B: Encodable>(_ method: String, _ path: String, _ body: B, token: String? = nil) async throws {
        let _: Empty = try await send(method, path, body, token: token)
    }

    private func send<B: Encodable, T: Decodable>(_ method: String, _ path: String, _ body: B?, token: String? = nil) async throws -> T {
        var req = URLRequest(url: base.appending(path: path))
        req.httpMethod = method
        req.timeoutInterval = 30
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch let e as URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dataNotAllowed, .internationalRoamingOff:
                throw APIError.offline
            default:
                throw e
            }
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let code = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error ?? "http_\(http.statusCode)"
            throw APIError.server(status: http.statusCode, code: code)
        }
        if http.statusCode == 204 || data.isEmpty, let empty = Empty() as? T { return empty }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            if let empty = Empty() as? T { return empty }
            throw APIError.invalidResponse
        }
    }
}

// MARK: - Keychain (the session token)

nonisolated enum Keychain {
    private static let service = "app.tatry.account"

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String?, for key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
        guard let value else { return }
        var add = q
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

// MARK: - Passwords (the same rules as the server)

nonisolated enum PasswordRule: CaseIterable, Hashable, Sendable {
    case length, uppercase, digit

    /// what the password still lacks: at least 8 characters, one capital letter, one digit
    static func missing(in p: String) -> Set<PasswordRule> {
        var out: Set<PasswordRule> = []
        if p.unicodeScalars.count < 8 { out.insert(.length) }
        if !p.unicodeScalars.contains(where: { $0.properties.generalCategory == .uppercaseLetter }) { out.insert(.uppercase) }
        if !p.unicodeScalars.contains(where: { $0.properties.generalCategory == .decimalNumber }) { out.insert(.digit) }
        return out
    }
}

nonisolated enum EmailFormat {
    static func isValid(_ s: String) -> Bool {
        s.trimmingCharacters(in: .whitespaces).wholeMatch(of: /[^\s@]+@[^\s@]+\.[^\s@]+/) != nil
    }
}

// MARK: - Sign in with Google (OAuth 2.0 + PKCE in the system browser sheet, no Google SDK)

nonisolated enum GoogleOAuth {
    static func randomString(_ bytes: Int = 32) -> String {
        var b = [UInt8](repeating: 0, count: bytes)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes, &b)
        return base64url(Data(b))
    }

    /// RFC 7636: BASE64URL(SHA256(verifier))
    static func challenge(for verifier: String) -> String {
        base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// 1234-abc.apps.googleusercontent.com → com.googleusercontent.apps.1234-abc
    static func redirectScheme(clientID: String) -> String {
        "com.googleusercontent.apps." + clientID.replacingOccurrences(of: ".apps.googleusercontent.com", with: "")
    }

    static func authURL(clientID: String, challenge: String, state: String, nonce: String) -> URL {
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirectScheme(clientID: clientID) + ":/oauthredirect"),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: "openid email"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
            .init(name: "nonce", value: nonce),
            .init(name: "prompt", value: "select_account"),
        ]
        return c.url!
    }

    /// code → ID token (an iOS client has no secret; PKCE proves it is the same app)
    static func idToken(code: String, verifier: String, clientID: String) async throws -> String {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            .init(name: "code", value: code), .init(name: "client_id", value: clientID), .init(name: "code_verifier", value: verifier),
            .init(name: "redirect_uri", value: redirectScheme(clientID: clientID) + ":/oauthredirect"), .init(name: "grant_type", value: "authorization_code"),
        ]
        req.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
        struct Token: Decodable { let id_token: String }
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let t = try? JSONDecoder().decode(Token.self, from: data) else {
            throw APIError.server(status: 401, code: "invalid_token")
        }
        return t.id_token
    }

    static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

nonisolated func sha256hex(_ s: String) -> String {
    SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
}

// MARK: - Account + route sync

@Observable
final class AccountStore {
    struct Account: Codable, Equatable {
        var userId: String
        var provider: String        // apple | google | email
        var email: String?
    }

    private(set) var account: Account?
    private(set) var syncing = false
    private(set) var lastSync: Date?
    private(set) var syncError: String?
    /// shown once in Settings (e.g. the session ended on the server)
    var notice: String?
    /// the routes in the store changed (pulled from the server)
    var onRoutesChanged: (() -> Void)?

    private let context: ModelContext
    private var scheduled: Task<Void, Never>?
    private var syncAgain = false

    init(context: ModelContext) {
        self.context = context
        if Keychain.get("session") != nil, let d = UserDefaults.standard.data(forKey: "account"),
           let a = try? JSONDecoder().decode(Account.self, from: d) {
            account = a
            lastSync = UserDefaults.standard.object(forKey: "sync.last") as? Date
        }
    }

    var isConfigured: Bool { ServerConfig.apiURL != nil }

    #if DEBUG
    /// screenshot tour only: shows the signed-in state without a server (nothing is stored)
    func debugPretend(_ a: Account?) {
        account = a
        lastSync = a == nil ? nil : .now.addingTimeInterval(-120)
    }
    #endif

    private func api() throws -> TatryAPI {
        guard let url = ServerConfig.apiURL else { throw APIError.notConfigured }
        return TatryAPI(base: url)
    }

    // MARK: Signing in

    func signInWithApple(_ authorization: ASAuthorization, nonce: String) async throws {
        guard let c = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = c.identityToken, let token = String(data: tokenData, encoding: .utf8) else {
            throw APIError.invalidResponse
        }
        let code = c.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        finish(try await api().appleSignIn(identityToken: token, authorizationCode: code, nonce: nonce))
    }

    func signInWithGoogle(using session: WebAuthenticationSession) async throws {
        guard let clientID = ServerConfig.googleClientID else { throw APIError.server(status: 503, code: "google_not_configured") }
        let api = try api()
        let verifier = GoogleOAuth.randomString(), state = GoogleOAuth.randomString(16), nonce = GoogleOAuth.randomString(16)
        let url = GoogleOAuth.authURL(clientID: clientID, challenge: GoogleOAuth.challenge(for: verifier), state: state, nonce: nonce)
        let callback = try await session.authenticate(using: url, callback: .customScheme(GoogleOAuth.redirectScheme(clientID: clientID)),
                                                      preferredBrowserSession: nil, additionalHeaderFields: [:])
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state, let code = items.first(where: { $0.name == "code" })?.value else {
            throw APIError.server(status: 401, code: "invalid_token")
        }
        let idToken = try await GoogleOAuth.idToken(code: code, verifier: verifier, clientID: clientID)
        finish(try await api.googleSignIn(idToken: idToken, nonce: nonce))
    }

    /// a code is sent to the e-mail
    func register(email: String, password: String) async throws {
        try await api().register(email: email.trimmingCharacters(in: .whitespaces), password: password)
    }

    enum LoginOutcome { case signedIn, needsVerification }

    func login(email: String, password: String) async throws -> LoginOutcome {
        do {
            finish(try await api().login(email: email.trimmingCharacters(in: .whitespaces), password: password))
            return .signedIn
        } catch APIError.server(_, "email_not_verified") {
            return .needsVerification
        }
    }

    func verify(email: String, code: String) async throws {
        finish(try await api().verify(email: email.trimmingCharacters(in: .whitespaces), code: code))
    }

    func resendCode(email: String, reset: Bool) async throws {
        let e = email.trimmingCharacters(in: .whitespaces)
        if reset { try await api().forgotPassword(email: e) } else { try await api().resend(email: e) }
    }

    func resetPassword(email: String, code: String, password: String) async throws {
        finish(try await api().resetPassword(email: email.trimmingCharacters(in: .whitespaces), code: code, password: password))
    }

    private func finish(_ r: SignInResult) {
        Keychain.set(r.token, for: "session")
        let a = Account(userId: r.userId, provider: r.provider, email: r.email)
        account = a
        notice = nil
        syncError = nil
        if let d = try? JSONEncoder().encode(a) { UserDefaults.standard.set(d, forKey: "account") }
        Task { await sync() }
    }

    // MARK: Signing out, deleting

    /// keepRoutes: the routes stay on this iPhone (and go to whichever account signs in next)
    func signOut(keepRoutes: Bool) async {
        if let token = Keychain.get("session"), let api = try? api() {
            try? await api.logout(token: token)
        }
        endSession(keepRoutes: keepRoutes)
    }

    /// Deletes the account and all its routes on the server; the routes on this iPhone stay.
    func deleteAccount() async throws {
        guard let token = Keychain.get("session") else { return }
        try await api().deleteAccount(token: token)
        endSession(keepRoutes: true)
    }

    private func endSession(keepRoutes: Bool) {
        scheduled?.cancel()
        Keychain.set(nil, for: "session")
        if let id = account?.userId { UserDefaults.standard.removeObject(forKey: "sync.cursor.\(id)") }
        UserDefaults.standard.removeObject(forKey: "account")
        UserDefaults.standard.removeObject(forKey: "sync.last")
        account = nil
        lastSync = nil
        syncError = nil
        let routes = (try? context.fetch(FetchDescriptor<PlannedRoute>())) ?? []
        for r in routes {
            if keepRoutes { r.needsUpload = true } else { context.delete(r) }
        }
        pendingDeletes = [:]
        try? context.save()
        onRoutesChanged?()
    }

    // MARK: Sync

    /// routes deleted on this iPhone that the server does not know about yet (id → ms)
    private var pendingDeletes: [String: Int64] {
        get { (UserDefaults.standard.dictionary(forKey: "sync.pendingDeletes") as? [String: Int64]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "sync.pendingDeletes") }
    }

    func noteDeleted(_ id: UUID) {
        var d = pendingDeletes
        d[id.uuidString.lowercased()] = Self.ms(.now)
        pendingDeletes = d
    }

    /// after a local change: sync shortly after (several quick edits → one request)
    func scheduleSync() {
        guard account != nil else { return }
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    func sync() async {
        guard let account, let token = Keychain.get("session"), let api = try? api() else { return }
        if syncing { syncAgain = true; return }
        syncing = true
        defer { syncing = false }
        let cursorKey = "sync.cursor.\(account.userId)"
        var cursor = UserDefaults.standard.integer(forKey: cursorKey)
        do {
            var rounds = 0
            repeat {
                syncAgain = false
                rounds += 1
                let dirty = try context.fetch(FetchDescriptor<PlannedRoute>(predicate: #Predicate { $0.needsUpload }))
                let upload = Array(dirty.prefix(100))
                let deletes = Array(pendingDeletes.prefix(100 - upload.count))
                let changes = upload.map { SyncChange(id: $0.uuid.uuidString.lowercased(), updatedAt: Self.ms($0.updatedAt), deleted: false, data: RouteDTO($0)) }
                    + deletes.map { SyncChange(id: $0.key, updatedAt: $0.value, deleted: true, data: nil) }
                let sentAt = Dictionary(upload.map { ($0.uuid, $0.updatedAt) }, uniquingKeysWith: { a, _ in a })

                let res = try await api.sync(token: token, cursor: cursor, changes: changes)
                guard self.account?.userId == account.userId else { return }   // signed out meanwhile

                // pushed and not edited again while the request ran → in sync
                for r in upload where sentAt[r.uuid] == r.updatedAt { r.needsUpload = false }
                var pd = pendingDeletes
                for d in deletes where pd[d.key] == d.value { pd[d.key] = nil }
                pendingDeletes = pd
                let changed = Self.apply(res.routes, to: context)
                try context.save()
                cursor = res.cursor
                UserDefaults.standard.set(cursor, forKey: cursorKey)
                if changed { onRoutesChanged?() }
                let left = dirty.count > upload.count || pendingDeletes.count > deletes.count
                if !(res.more || left || syncAgain) || rounds > 50 { break }
            } while true
            lastSync = .now
            UserDefaults.standard.set(lastSync, forKey: "sync.last")
            syncError = nil
        } catch APIError.server(401, _) {
            // the session ended on the server (signed out elsewhere, new password, deleted account)
            endSession(keepRoutes: true)
            notice = String(localized: "Přihlášení vypršelo. Přihlas se znovu – trasy v iPhonu zůstaly.")
        } catch {
            syncError = AccountText.message(for: error)
        }
    }

    /// Server versions → local store. A local edit that is newer and not yet sent wins (it goes up next time).
    /// Returns whether anything changed.
    @discardableResult
    static func apply(_ routes: [ServerRoute], to context: ModelContext) -> Bool {
        var changed = false
        for s in routes {
            guard let id = UUID(uuidString: s.id) else { continue }
            let local = try? context.fetch(FetchDescriptor<PlannedRoute>(predicate: #Predicate { $0.uuid == id })).first
            let serverDate = Date(timeIntervalSince1970: Double(s.updatedAt) / 1000)
            if let local, local.needsUpload, ms(local.updatedAt) > s.updatedAt { continue }
            if s.deleted {
                if let local { context.delete(local); changed = true }
                continue
            }
            guard let dto = s.data else { continue }
            let r = local ?? {
                let n = PlannedRoute(uuid: id, name: dto.name, points: dto.points, allowUnmarked: dto.allowUnmarked)
                context.insert(n)
                return n
            }()
            r.name = dto.name
            r.points = dto.points
            r.allowUnmarked = dto.allowUnmarked
            r.outAndBack = dto.outAndBack
            r.createdAt = Date(timeIntervalSince1970: Double(dto.createdAt) / 1000)
            r.updatedAt = serverDate
            r.needsUpload = false
            changed = true
        }
        return changed
    }

    nonisolated static func ms(_ d: Date) -> Int64 { Int64((d.timeIntervalSince1970 * 1000).rounded()) }
}

extension RouteDTO {
    init(_ r: PlannedRoute) {
        self.init(name: r.name, createdAt: AccountStore.ms(r.createdAt), allowUnmarked: r.allowUnmarked, outAndBack: r.outAndBack, points: r.points)
    }
}

// MARK: - Messages

enum AccountText {
    static func message(for error: Error) -> String {
        switch error {
        case APIError.notConfigured:
            return String(localized: "Server pro účty zatím není nastavený.")
        case APIError.offline:
            return String(localized: "Bez připojení k internetu. Zkus to, až budeš mít signál.")
        case APIError.server(_, let code):
            switch code {
            case "invalid_credentials": return String(localized: "Špatný e-mail nebo heslo.")
            case "email_taken": return String(localized: "Účet s tímto e-mailem už existuje. Přihlas se, nebo si nastav nové heslo přes „Zapomenuté heslo“.")
            case "weak_password": return String(localized: "Heslo musí mít aspoň 8 znaků, jedno velké písmeno a jednu číslici.")
            case "invalid_email": return String(localized: "Zkontroluj e-mailovou adresu.")
            case "invalid_code": return String(localized: "Kód nesedí. Zkontroluj ho v e-mailu.")
            case "code_expired": return String(localized: "Platnost kódu vypršela. Nech si poslat nový.")
            case "already_verified": return String(localized: "Tenhle e-mail už je ověřený. Přihlas se heslem.")
            case "too_many_attempts": return String(localized: "Příliš mnoho pokusů. Nech si poslat nový kód.")
            case "too_many_requests": return String(localized: "Příliš mnoho pokusů. Zkus to za chvíli znovu.")
            case "invalid_token": return String(localized: "Přihlášení se nepodařilo ověřit. Zkus to znovu.")
            case "google_not_configured", "not_configured": return String(localized: "Tohle přihlášení zatím není nastavené.")
            case "mail_failed", "mail_not_configured": return String(localized: "E-mail se nepodařilo odeslat. Zkus to za chvíli.")
            default: return String(localized: "Něco se nepovedlo (\(code)). Zkus to znovu.")
            }
        default:
            return String(localized: "Něco se nepovedlo. Zkus to znovu.")
        }
    }

    /// the user closed the Apple / Google sheet – no message
    static func isCancel(_ error: Error) -> Bool {
        if let e = error as? ASAuthorizationError, e.code == .canceled { return true }
        if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin { return true }
        return error is CancellationError
    }
}
