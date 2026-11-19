import SwiftUI

/// screens pushed by value – signing in has to be closed as a whole once the account exists
enum SettingsRoute: Hashable { case signIn }

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var path: [SettingsRoute] = []

    /// a page of the website in the app's language, e.g. https://taternik.app/sk/privacy/
    static func web(_ page: String) -> URL {
        URL(string: "https://taternik.app/\(AppLanguage.code)/\(page)/")!
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// what the difficulty badges along the trails mean (SAC scale)
    static func difficultyText(_ n: Int) -> String {
        switch n {
        case 1: String(localized: "T1 – turistika, pohodlná cesta")
        case 2: String(localized: "T2 – horská turistika, místy strmě a kamenitě")
        case 3: String(localized: "T3 – náročná horská turistika, místy pomoc rukou")
        case 4: String(localized: "T4 – vysokohorská turistika: exponované úseky, řetězy")
        case 5: String(localized: "T5 – náročný vysokohorský terén, lehké lezení – jen pro zkušené")
        default: String(localized: "T6 – obtížný vysokohorský terén, exponované lezení")
        }
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
            Form {
                AccountSection()

                Section("Podkladová mapa") {
                    Picker("Podklad", selection: $model.baseMap) {
                        ForEach(BaseMap.allCases) { b in Text(b.title).tag(b) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section {
                    NavigationLink {
                        NotificationsView()
                    } label: {
                        LabeledContent {
                            Text(NotificationStore.shared.topics.any ? "Zapnuto (\(NotificationStore.shared.topics.count))" : "Vypnuto")
                        } label: {
                            Label("Upozornění", systemImage: "bell")
                        }
                    }
                } footer: {
                    Text("Laviny a zimní uzávěry chodníků. Ve výchozím stavu vypnuté.")
                }

                Section {
                    NavigationLink {
                        OfflineMapsView()
                    } label: {
                        LabeledContent {
                            OfflineStatusText()
                        } label: {
                            Label("Offline mapy", systemImage: "arrow.down.circle")
                        }
                    }
                } footer: {
                    Text("Stáhni si mapu a satelit do iPhonu, ať fungují i bez signálu.")
                }

                Section {
                    HStack {
                        Text("Jazyk aplikace")
                        Spacer()
                        Text(verbatim: ["sk": "Slovenčina", "pl": "Polski"][AppLanguage.code] ?? "Čeština")
                            .foregroundStyle(.secondary)
                    }
                    Button("Změnit v Nastavení iPhonu") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                } footer: {
                    Text("Appka je česky, slovensky a polsky. Jazyk se bere z jazyků iPhonu; jen pro tuto appku ho změníš v Nastavení → Taternik → Jazyk. Názvy míst jsou vždy slovenské a polské.")
                }

                Section("Legenda") {
                    LegendRow(color: Theme.trail("red"), dash: nil, title: String(localized: "Značený chodník (barva značky)"))
                    LegendRow(color: Color(hex: 0x7A4E2D), dash: [5, 3], title: String(localized: "Neznačená cestička"))
                    LegendRow(color: Color(hex: 0xA0529A), dash: [2, 3], title: String(localized: "Horolezecký přístup / zákaz vstupu"))
                    LegendRow(color: Color(hex: 0x8B8985), dash: nil, title: String(localized: "Vrstevnice po 10 m (silnější po 50 a 100 m)"), thin: true)
                    LegendRow(color: .gray, dash: [6, 4], title: String(localized: "Lesní a svážná cesta"))
                    LegendRow(color: Color(hex: 0x7A4E2D), dash: [1.5, 5], title: String(localized: "Málo chozená cestička (stopa sotva patrná)"))
                    LegendRow(color: Color(hex: 0x8C7A66), dash: [1, 4], title: String(localized: "Zaniklý / starý chodník"))
                    LegendRow(color: Color(hex: 0xB03A2E), dash: [6, 3, 1, 3], title: String(localized: "Horolezecký výstup"))
                    ForEach(TrailAid.allCases, id: \.self) { aid in
                        HStack(spacing: 14) {
                            Image(uiImage: aid.image).frame(width: 44)
                            Text(aid.title).font(.subheadline)
                        }
                    }
                    ForEach(1...6, id: \.self) { n in
                        HStack(spacing: 14) {
                            Image(uiImage: MapIcons.difficultyBadge(n)).frame(width: 44)
                            Text(verbatim: Self.difficultyText(n)).font(.subheadline)
                        }
                    }
                    Text("Obtížnost podle stupnice SAC, kde ji data uvádějí. Cesta bez štítku má obtížnost neznámou – nemusí být lehká.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    LegendRow(color: Theme.routeFill, dash: nil, title: String(localized: "Naplánovaná trasa"), wide: true)
                    LegendRow(color: Theme.routeFill, dash: [3, 2.2], title: String(localized: "Trasa mimo značené chodníky"), wide: true)
                }

                if let meta = model.data?.meta {
                    Section("Data") {
                        LabeledContent("Verze dat", value: meta.version)
                        LabeledContent("Úseků cestiček", value: "\(meta.segments)")
                        LabeledContent("Celkem", value: (meta.km * 1000).distanceText)
                        LabeledContent("Vrcholů", value: "\(meta.pois["peak"] ?? 0)")
                        LabeledContent("Sedel", value: "\(meta.pois["saddle"] ?? 0)")
                        LabeledContent("Ples", value: "\(meta.pois["lake"] ?? 0)")
                    }
                    Section("Zdroje a licence") {
                        ForEach(meta.sources, id: \.self) { s in
                            VStack(alignment: .leading) {
                                Text(s.name)
                                Text("\(s.attribution) · \(s.license)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        VStack(alignment: .leading) {
                            Text("Lavinové předpovědi")
                            Text("TOPR (lawiny.topr.pl) a Stredisko lavínovej prevencie HZS (avalanches.sk), formát EAWS").font(.caption).foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading) {
                            Text("Podkladová mapa")
                            Text("Vlastní styl · reliéf a vrstevnice z LIDARu: © ÚGKK SR (DMR 5.0), © GUGiK (NMT) · les a voda © OpenMapTiles / OpenFreeMap, © OpenStreetMap · přehledový reliéf Terrain Tiles (Mapzen) · satelit: ortofoto © GKÚ Bratislava, NLC (CC BY 4.0), © GUGiK").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Pravidla v parcích") {
                    Text("V TANAPu i TPN se smí chodit jen po značených chodnících. Neznačené a horolezecké cestičky jsou v appce kvůli úplnosti – vstup jen s horským vůdcem nebo jako člen horolezecké organizace. Vysokohorské chodníky jsou v zimě uzavřené (většinou 1. 11. – 31. 5., u každého úseku je přesné období v detailu; na mapě se uzávěra ukazuje ikonkou s vločkou, jen když právě platí).")
                        .font(.footnote)
                }

                // the pages on taternik.app (web/, Next.js) – App Store requires the privacy policy in the app
                Section("O appce") {
                    Link(destination: Self.web("privacy")) { Label("Ochrana osobních údajů", systemImage: "hand.raised") }
                    Link(destination: Self.web("terms")) { Label("Podmínky použití", systemImage: "doc.text") }
                    Link(destination: Self.web("support")) { Label("Podpora", systemImage: "questionmark.circle") }
                    LabeledContent("Verze appky", value: Self.appVersion)
                }
            }
            .navigationDestination(for: SettingsRoute.self) { _ in SignInView() }
            // signed in (Apple, Google, the code from the e-mail, a new password) → back to Settings from any step
            .onChange(of: model.account.account) { _, a in if a != nil { path = [] } }
            .navigationTitle("Nastavení")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
    }
}

struct LegendRow: View {
    let color: Color
    let dash: [CGFloat]?
    let title: String
    var wide = false
    var thin = false

    var body: some View {
        HStack(spacing: 14) {
            Canvas { ctx, size in
                var p = Path()
                p.move(to: CGPoint(x: 2, y: size.height / 2))
                p.addLine(to: CGPoint(x: size.width - 2, y: size.height / 2))
                ctx.stroke(p, with: .color(wide ? color.opacity(0.6) : color),
                           style: StrokeStyle(lineWidth: wide ? 8 : (thin ? 1.2 : 3), lineCap: .round, dash: dash ?? []))
            }
            .frame(width: 44, height: 14)
            Text(title).font(.subheadline)
        }
    }
}
