import SwiftUI

/// Settings → Upozornění: what to be told about. Everything off until switched on; the first switch
/// asks iOS for permission.
struct NotificationsView: View {
    @Environment(\.scenePhase) private var scenePhase
    private var store: NotificationStore { .shared }

    var body: some View {
        Form {
            if store.status == .denied {
                Section {
                    Label("Upozornění jsou pro Taternik vypnutá v Nastavení iPhonu.", systemImage: "bell.slash")
                        .foregroundStyle(.secondary)
                    Button("Otevřít Nastavení iPhonu") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }

            Section {
                toggle(\.avalancheLevel, String(localized: "Změna lavinového stupně"),
                       String(localized: "Když HZS nebo TOPR zvýší či sníží stupeň nebezpečí."), "exclamationmark.triangle")
                toggle(\.avalancheBulletin, String(localized: "Nová lavinová předpověď"),
                       String(localized: "Když vyjde předpověď na další den (v sezóně obvykle večer)."), "doc.text")
            } header: {
                Text("Laviny")
            }

            Section {
                toggle(\.closures, String(localized: "Zimní uzávěry chodníků"),
                       String(localized: "Večer předtím, než uzávěra začne, a ráno, když skončí."), "nosign")
            } header: {
                Text("Chodníky")
            } footer: {
                Text("Upozornění chodí jen přes den, od 7 do 22 hodin. Účet k nim nepotřebuješ – server zná jen adresu tohoto iPhonu pro upozornění a to, co máš zapnuté.")
            }

            if store.topics.any && store.status == .authorized {
                Section {
                    FormActions(error: store.error) {
                        PrimaryActionButton(title: String(localized: "Poslat zkušební upozornění"), busy: store.busy, enabled: store.canTest) {
                            Task { await store.sendTest() }
                        }
                    }
                }
            } else if let error = store.error {
                Section { Label(error, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Upozornění")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.refresh() }
        .onChange(of: scenePhase) { _, p in if p == .active { Task { await store.refresh() } } }
    }

    private func toggle(_ key: WritableKeyPath<NotificationTopics, Bool>, _ title: String, _ detail: String, _ icon: String) -> some View {
        Toggle(isOn: Binding(get: { store.topics[keyPath: key] }, set: { on in Task { await store.set(key, on) } })) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                    Text(verbatim: detail).font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: icon)
            }
        }
        .disabled(store.status == .denied)
    }
}
