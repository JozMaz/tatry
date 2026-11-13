import AuthenticationServices
import SwiftUI

// MARK: - Settings → Účet

struct AccountSection: View {
    @Environment(AppModel.self) private var model
    @State private var askSignOut = false
    @State private var askDelete = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        let store = model.account
        Section {
            if let a = store.account {
                LabeledContent {
                    Text(verbatim: a.email ?? "Apple ID").lineLimit(1).truncationMode(.middle)
                } label: {
                    Label(AccountViewsText.provider(a.provider), systemImage: a.provider == "apple" ? "apple.logo" : a.provider == "google" ? "g.circle" : "envelope")
                }
                SyncStatusRow()
                Button("Odhlásit se") { askSignOut = true }
                Button("Smazat účet", role: .destructive) { askDelete = true }
                    .disabled(working)
            } else {
                NavigationLink(value: SettingsRoute.signIn) {
                    Label("Přihlásit se", systemImage: "person.crop.circle")
                }
            }
            if let notice = store.notice, store.account == nil {
                Label(notice, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Účet")
        } footer: {
            if store.account == nil {
                Text("Uložené trasy se pak zálohují a uvidíš je i na dalším telefonu. Bez přihlášení zůstávají jen v tomto iPhonu.")
            }
        }
        .confirmationDialog("Odhlásit se?", isPresented: $askSignOut, titleVisibility: .visible) {
            Button("Odhlásit, trasy nechat v iPhonu") { Task { await store.signOut(keepRoutes: true) } }
            Button("Odhlásit a smazat trasy z iPhonu", role: .destructive) { Task { await store.signOut(keepRoutes: false) } }
            Button("Zrušit", role: .cancel) {}
        } message: {
            Text("Na účtu trasy zůstanou a po přihlášení se vrátí.")
        }
        .alert("Smazat účet?", isPresented: $askDelete) {
            Button("Smazat účet", role: .destructive) {
                working = true
                error = nil
                Task {
                    do { try await store.deleteAccount() } catch { self.error = AccountText.message(for: error) }
                    working = false
                }
            }
            Button("Zrušit", role: .cancel) {}
        } message: {
            Text("Smaže se účet a všechny trasy uložené na serveru. Nejde to vrátit. Trasy v tomto iPhonu zůstanou.")
        }
    }
}

private struct SyncStatusRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.account
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.syncing ? "Zálohuji trasy…" : store.syncError == nil ? "Trasy jsou zálohované" : "Trasy se nepodařilo zálohovat")
                    if let e = store.syncError {
                        Text(e).font(.caption).foregroundStyle(.secondary)
                    } else if let d = store.lastSync {
                        Text("Naposledy \(d.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: store.syncError == nil ? "checkmark.arrow.trianglehead.counterclockwise" : "exclamationmark.arrow.trianglehead.counterclockwise")
                    .foregroundStyle(store.syncError == nil ? Color.primary : .orange)
            }
            Spacer()
            if store.syncing {
                ProgressView()
            } else {
                Button {
                    Task { await store.sync() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Zálohovat teď")
            }
        }
    }
}

enum AccountViewsText {
    static func provider(_ p: String) -> String {
        switch p {
        case "apple": String(localized: "Přihlášení přes Apple")
        case "google": String(localized: "Přihlášení přes Google")
        default: String(localized: "Přihlášení e-mailem")
        }
    }
}

// MARK: - Signing in

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.webAuthenticationSession) private var webAuth

    enum Mode: Hashable { case login, register }

    @State private var mode: Mode
    @State private var email: String
    @State private var password: String
    @State private var password2: String
    @State private var busy = false
    @State private var error: String?
    @State private var appleNonce = ""
    @State private var code: CodeRequest?
    @State private var forgot = false
    @FocusState private var focus: Field?

    enum Field { case email, password, password2 }

    init(mode: Mode = .login, email: String = "", password: String = "", password2: String = "") {
        _mode = State(initialValue: mode)
        _email = State(initialValue: email)
        _password = State(initialValue: password)
        _password2 = State(initialValue: password2)
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "point.topright.arrow.triangle.backward.to.point.bottomleft.scurvepath")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 64, height: 64)
                        .background(Theme.spruceDeep, in: .rect(cornerRadius: 16))
                    Text("Tvoje trasy v bezpečí")
                        .font(.title3.bold())
                    Text("Uložené trasy se zálohují na server a uvidíš je i na dalším telefonu. Mapa a vše ostatní funguje i bez účtu.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            // one transparent row: the list would clip the outer corners of the two buttons with its own,
            // larger radius – capsules look the same either way (and match the app's other big buttons)
            Section {
                VStack(spacing: 12) {
                    SignInWithAppleButton(.continue) { request in
                        appleNonce = GoogleOAuth.randomString(16)
                        request.requestedScopes = [.email]
                        request.nonce = sha256hex(appleNonce)
                    } onCompletion: { result in
                        switch result {
                        case .success(let auth): run { try await model.account.signInWithApple(auth, nonce: appleNonce) }
                        case .failure(let e): if !AccountText.isCancel(e) { error = AccountText.message(for: e) }
                        }
                    }
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(height: 50)
                    .clipShape(.capsule)

                    Button {
                        run { try await model.account.signInWithGoogle(using: webAuth) }
                    } label: {
                        HStack(spacing: 10) {
                            Image("GoogleG").resizable().frame(width: 18, height: 18)
                            Text("Pokračovat přes Google").font(.system(size: 17, weight: .medium))
                        }
                        .foregroundStyle(Color(.label))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color(.secondarySystemGroupedBackground), in: .capsule)
                        .overlay(Capsule().strokeBorder(Color(.separator), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: {
                Text("Jedním ťuknutím, bez hesla. Apple ani Google nám nepředají nic kromě e-mailu.")
            }

            // the switch in its own transparent section – inside the fields' section it took their rounded top
            Section {
                Picker("Účet", selection: $mode) {
                    Text("Přihlásit se").tag(Mode.login)
                    Text("Nový účet").tag(Mode.register)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } header: {
                Text("E-mailem")
            }
            .listSectionSpacing(12)

            Section {
                TextField("E-mail", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .email)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
                SecureField("Heslo", text: $password)
                    .textContentType(mode == .register ? .newPassword : .password)
                    .focused($focus, equals: .password)
                    .submitLabel(mode == .register ? .next : .go)
                    .onSubmit { if mode == .register { focus = .password2 } else { submit() } }
                if mode == .register {
                    SecureField("Heslo znovu", text: $password2)
                        .textContentType(.newPassword)
                        .focused($focus, equals: .password2)
                        .submitLabel(.go)
                        .onSubmit(submit)
                    PasswordChecklist(password: password, again: password2)
                }
            } footer: {
                if mode == .register {
                    Text("Na e-mail ti přijde kód, kterým adresu ověříš.")
                }
            }

            Section {
                FormActions(error: error) {
                    PrimaryActionButton(title: mode == .login ? String(localized: "Přihlásit se") : String(localized: "Vytvořit účet"),
                                        busy: busy, enabled: canSubmit, action: submit)
                    if mode == .login {
                        Button("Zapomenuté heslo?") { forgot = true }
                            .font(.subheadline)
                    }
                }
            }
        }
        .navigationTitle("Účet")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .onChange(of: mode) { error = nil }
        .navigationDestination(item: $code) { req in CodeView(request: req) }
        .navigationDestination(isPresented: $forgot) { ForgotPasswordView(email: email) }
    }

    private var canSubmit: Bool {
        guard EmailFormat.isValid(email), !password.isEmpty else { return false }
        return mode == .login || (PasswordRule.missing(in: password).isEmpty && password == password2)
    }

    private func submit() {
        guard canSubmit else { return }
        let e = email, p = password
        run {
            if mode == .register {
                try await model.account.register(email: e, password: p)
                code = CodeRequest(email: e, reset: false)
            } else if try await model.account.login(email: e, password: p) == .needsVerification {
                code = CodeRequest(email: e, reset: false)
            }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        error = nil
        Task {
            do { try await work() } catch { if !AccountText.isCancel(error) { self.error = AccountText.message(for: error) } }
            busy = false
        }
    }
}

/// Big capsule action under a form – the same size and shape as the Apple / Google buttons.
struct PrimaryActionButton: View {
    let title: String
    var busy = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(verbatim: title).font(.system(size: 17, weight: .semibold)).opacity(busy ? 0 : 1)
                if busy { ProgressView().tint(.white) }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.spruceDeep.opacity(enabled ? 1 : 0.4), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .disabled(!enabled || busy)
    }
}

/// The transparent row under a form: error (if any), the main action, small secondary actions.
struct FormActions<Content: View>: View {
    var error: String?
    var info: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 14) {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
            } else if let info {
                Label(info, systemImage: "envelope")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
            }
            content
        }
        // the buttons span the whole width; a little room at the top and bottom so nothing touches the edges
        .padding(.vertical, 2)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }
}

struct CodeRequest: Hashable, Identifiable {
    let email: String
    /// the code is for a new password (otherwise it verifies the e-mail)
    let reset: Bool
    var id: String { email + (reset ? "#reset" : "") }
}

/// at least 8 characters, a capital letter, a digit (+ both entries the same)
struct PasswordChecklist: View {
    let password: String
    let again: String

    var body: some View {
        let missing = PasswordRule.missing(in: password)
        VStack(alignment: .leading, spacing: 4) {
            row(!missing.contains(.length), String(localized: "Aspoň 8 znaků"))
            row(!missing.contains(.uppercase), String(localized: "Velké písmeno"))
            row(!missing.contains(.digit), String(localized: "Číslice"))
            row(!password.isEmpty && password == again, String(localized: "Obě hesla jsou stejná"))
        }
        .font(.footnote)
        .padding(.vertical, 2)
    }

    private func row(_ ok: Bool, _ text: String) -> some View {
        Label {
            Text(text).foregroundStyle(ok ? .primary : .secondary)
        } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? Theme.spruce : .secondary)
        }
    }
}

// MARK: - Code from the e-mail

struct CodeView: View {
    @Environment(AppModel.self) private var model
    let request: CodeRequest

    @State private var code = ""
    @State private var password = ""
    @State private var password2 = ""
    @State private var busy = false
    /// the code was accepted – the screen closes, nothing may be sent again
    @State private var done = false
    @State private var error: String?
    @State private var info: String?
    @State private var resendAt = Date.now.addingTimeInterval(60)
    @FocusState private var codeFocused: Bool

    init(request: CodeRequest, error: String? = nil) {
        self.request = request
        _error = State(initialValue: error)
    }

    var body: some View {
        Form {
            Section {
                Text("Poslali jsme kód na **\(request.email)**. Zadej ho sem:")
                TextField(text: $code, prompt: Text(verbatim: "000000")) { Text("Kód") }
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .font(.system(size: 30, weight: .semibold, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .focused($codeFocused)
                    .onChange(of: code) { _, v in
                        let digits = String(v.filter(\.isASCII).filter(\.isNumber).prefix(6))
                        if digits != v { code = digits }
                        if digits.count == 6, !request.reset, !done { submit() }
                    }
            } footer: {
                Text("Kód platí 15 minut. Nepřišel? Mrkni i do spamu.")
            }

            if request.reset {
                Section("Nové heslo") {
                    SecureField("Nové heslo", text: $password).textContentType(.newPassword)
                    SecureField("Heslo znovu", text: $password2).textContentType(.newPassword)
                    PasswordChecklist(password: password, again: password2)
                }
            }

            Section {
                FormActions(error: error, info: info) {
                    PrimaryActionButton(title: request.reset ? String(localized: "Nastavit heslo") : String(localized: "Ověřit"),
                                        busy: busy, enabled: canSubmit, action: submit)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let wait = Int(resendAt.timeIntervalSince(ctx.date).rounded(.up))
                        Button(wait > 0 ? String(localized: "Poslat kód znovu (\(wait) s)") : String(localized: "Poslat kód znovu")) { resend() }
                            .font(.subheadline)
                            .monospacedDigit()
                            .disabled(wait > 0 || busy)
                    }
                }
            }
        }
        .navigationTitle(request.reset ? "Nové heslo" : "Ověření e-mailu")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { codeFocused = true }
    }

    private var canSubmit: Bool {
        !done && code.count == 6 && (!request.reset || (PasswordRule.missing(in: password).isEmpty && password == password2))
    }

    private func submit() {
        guard canSubmit, !busy, !done else { return }
        busy = true
        error = nil
        let c = code, p = password
        Task {
            do {
                if request.reset {
                    try await model.account.resetPassword(email: request.email, code: c, password: p)
                } else {
                    try await model.account.verify(email: request.email, code: c)
                }
                done = true
            } catch {
                self.error = AccountText.message(for: error)
            }
            busy = false
        }
    }

    private func resend() {
        busy = true
        error = nil
        Task {
            do {
                try await model.account.resendCode(email: request.email, reset: request.reset)
                resendAt = .now.addingTimeInterval(60)
                info = String(localized: "Nový kód je na cestě.")
                code = ""
            } catch {
                self.error = AccountText.message(for: error)
            }
            busy = false
        }
    }
}

struct ForgotPasswordView: View {
    @Environment(AppModel.self) private var model
    @State var email: String
    @State private var busy = false
    @State private var error: String?
    @State private var code: CodeRequest?

    var body: some View {
        Form {
            Section {
                TextField("E-mail", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text("Pošleme ti kód, se kterým si nastavíš nové heslo. Funguje i pro účet založený přes Apple nebo Google – pak se půjde přihlásit i heslem.")
            }
            Section {
                FormActions(error: error) {
                    PrimaryActionButton(title: String(localized: "Poslat kód"), busy: busy, enabled: EmailFormat.isValid(email)) {
                        busy = true
                        error = nil
                        let e = email
                        Task {
                            do {
                                try await model.account.resendCode(email: e, reset: true)
                                code = CodeRequest(email: e, reset: true)
                            } catch {
                                self.error = AccountText.message(for: error)
                            }
                            busy = false
                        }
                    }
                }
            }
        }
        .navigationTitle("Zapomenuté heslo")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $code) { req in CodeView(request: req) }
    }
}
