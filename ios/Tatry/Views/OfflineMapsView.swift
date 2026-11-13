import SwiftUI

/// Settings → Offline mapy: download / update / delete the map and the satellite imagery.
struct OfflineMapsView: View {
    @Environment(AppModel.self) private var model
    @State private var askCellular: OfflineMaps.Pack?
    @State private var askDelete: OfflineMaps.Pack?

    var body: some View {
        @Bindable var offline = model.offline
        Form {
            Section {
                PackRow(pack: .base, onStart: start, onDelete: { askDelete = .base })
            } header: {
                Text("Mapa Tater")
            } footer: {
                Text("Lesy, louky, voda, obce, silnice a přehledový reliéf. Cestičky, vrcholy, vrstevnice a podrobný reliéf Tater jsou v appce vždy, i bez stažení.")
            }

            Section {
                if offline.manifests[.satellite] == nil, !offline.isDownloading(.satellite) {
                    Picker("Podrobnost", selection: $offline.satelliteZoom) {
                        Text("Základní").tag(16)
                        Text("Podrobná").tag(17)
                    }
                    .pickerStyle(.segmented)
                }
                PackRow(pack: .satellite, onStart: start, onDelete: { askDelete = .satellite })
            } header: {
                Text("Satelit")
            } footer: {
                Text("Ortofoto ZBGIS (Slovensko) a GUGiK (Polsko), jen území Tater. Základní stačí na přehled, podrobná ukáže i jednotlivé balvany a stopy v suti.")
            }

            Section {
                HStack {
                    Text("Zabráno v iPhonu")
                    Spacer()
                    Text(verbatim: OfflineFormat.bytes(offline.totalBytes)).foregroundStyle(.secondary).monospacedDigit()
                }
            } footer: {
                Text("Stažené mapy zůstanou v iPhonu, dokud je nesmažeš. Stahuje se jen s otevřenou appkou – displej mezitím nezhasne. Přerušené stahování příště naváže.")
            }
        }
        .navigationTitle("Offline mapy")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Stahovat přes mobilní data?", isPresented: Binding(get: { askCellular != nil }, set: { if !$0 { askCellular = nil } }),
               presenting: askCellular) { p in
            Button("Stáhnout") { model.offline.start(p) }
            Button("Zrušit", role: .cancel) {}
        } message: { p in
            Text("Nejsi na Wi-Fi. Stáhne se asi \(OfflineFormat.bytes(model.offline.estimate(p))).")
        }
        .confirmationDialog("Smazat staženou mapu?", isPresented: Binding(get: { askDelete != nil }, set: { if !$0 { askDelete = nil } }),
                            titleVisibility: .visible, presenting: askDelete) { p in
            Button("Smazat", role: .destructive) { model.offline.delete(p) }
            Button("Zrušit", role: .cancel) {}
        } message: { _ in
            Text("Bez internetu pak tahle část mapy nebude vidět.")
        }
    }

    private func start(_ p: OfflineMaps.Pack) {
        if model.offline.expensive { askCellular = p } else { model.offline.start(p) }
    }
}

private struct PackRow: View {
    @Environment(AppModel.self) private var model
    let pack: OfflineMaps.Pack
    let onStart: (OfflineMaps.Pack) -> Void
    let onDelete: () -> Void

    var body: some View {
        let offline = model.offline
        if let pr = offline.progress[pack] {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: pr.fraction)
                HStack {
                    Text(verbatim: "\(Int((pr.fraction * 100).rounded(.down))) % · \(OfflineFormat.bytes(pr.bytes))")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Zastavit") { offline.cancel(pack) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                if !offline.online {
                    Label("Bez připojení – stahování čeká", systemImage: "wifi.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        } else if let m = offline.manifests[pack] {
            VStack(alignment: .leading, spacing: 10) {
                if m.complete {
                    Label {
                        Text("Staženo \(OfflineFormat.date(m.date)) · \(OfflineFormat.bytes(m.bytes))")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    if pack == .satellite, let z = m.maxZoom {
                        Text(verbatim: z >= 17 ? String(localized: "Podrobnost: podrobná") : String(localized: "Podrobnost: základní"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Label {
                        Text("Nedokončeno · \(OfflineFormat.bytes(m.bytes))")
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    }
                }
                HStack(spacing: 10) {
                    if m.complete {
                        Button { model.offline.start(pack, refresh: true) } label: { Label("Aktualizovat", systemImage: "arrow.clockwise") }
                    } else {
                        Button { onStart(pack) } label: { Label("Dokončit", systemImage: "arrow.down.circle") }
                    }
                    Button(role: .destructive, action: onDelete) { Label("Smazat", systemImage: "trash") }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.vertical, 4)
        } else {
            Button { onStart(pack) } label: {
                HStack {
                    Label("Stáhnout", systemImage: "arrow.down.circle.fill")
                    Spacer()
                    Text("asi \(OfflineFormat.bytes(offline.estimate(pack)))").foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .disabled(!offline.online)
        }
    }
}

enum OfflineFormat {
    static func bytes(_ n: Int64) -> String {
        n.formatted(.byteCount(style: .file).locale(Locale(identifier: AppLanguage.code)))
    }

    static func date(_ d: Date) -> String {
        d.formatted(Date.FormatStyle(date: .numeric, time: .omitted).locale(Locale(identifier: AppLanguage.code)))
    }
}

/// One line for the Settings list: what is downloaded.
struct OfflineStatusText: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let o = model.offline
        let downloading = OfflineMaps.Pack.allCases.compactMap { o.progress[$0] }.first
        if let pr = downloading {
            Text(verbatim: "\(Int((pr.fraction * 100).rounded(.down))) %").monospacedDigit()
        } else if o.isReady(.base), o.isReady(.satellite) {
            Text("Mapa i satelit")
        } else if o.isReady(.base) {
            Text("Mapa")
        } else if o.isReady(.satellite) {
            Text("Satelit")
        } else {
            Text("Nestaženo")
        }
    }
}
