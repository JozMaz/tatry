import SwiftUI
@preconcurrency import CoreLocation

/// Emergency: rescue numbers, my exact position to read out, verified hut phones.
struct HelpView: View {
    @Environment(AppModel.self) private var model
    @State private var location = LocationProvider()
    private let contacts = Contacts.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(contacts.emergency) { e in EmergencyCard(item: e) }
                } header: {
                    Text("Tísňová volání")
                } footer: {
                    Text("Ověřeno na webech HZS, TOPR a TPN (\(contacts.checkedText)).")
                }

                Section {
                    PositionView(location: location)
                } header: {
                    Text("Moje poloha")
                } footer: {
                    Text("Souřadnice nadiktuj dispečerovi nebo je pošli zprávou.")
                }

                Section("Co říct dispečerovi") {
                    ForEach(Array(Self.callSteps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("\(i + 1)")
                                .font(.subheadline.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(Color(hex: 0xC62828), in: .circle)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(step.0).font(.subheadline.weight(.semibold))
                                Text(step.1).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section {
                    NavigationLink { AvalancheView() } label: { AvalancheSummary() }
                } header: {
                    Text("Lavinové nebezpečí")
                } footer: {
                    Text("Živě z předpovědí TOPR a HZS.")
                }

                if !contacts.apps.isEmpty {
                    Section {
                        ForEach(contacts.apps) { app in AppRow(app: app) }
                    } header: {
                        Text("Aplikace záchranářů")
                    } footer: {
                        Text("Nainstaluj si je předem – po stisku tlačítka pošlou záchranářům tvou polohu.")
                    }
                }

                ForEach(hutGroups, id: \.title) { group in
                    Section {
                        ForEach(group.huts) { hut in HutContactRow(hut: hut, distance: distance(to: hut)) }
                    } header: {
                        Text(group.title)
                    } footer: {
                        if group.title == hutGroups.last?.title {
                            Text("Telefony ověřeny na webech chat (\(contacts.checkedText)). Otevírací doba se mění – před cestou si ji ověř.")
                        }
                    }
                }
            }
            .navigationTitle("Pomoc")
            .onAppear { location.start() }
            .onDisappear { location.stop() }
        }
    }

    static let callSteps: [(String, String)] = [
        (String(localized: "Kde jste"), String(localized: "souřadnice nahoře, nejbližší chata, sedlo nebo vrchol")),
        (String(localized: "Co se stalo"), String(localized: "kolik je zraněných a jak vážně")),
        (String(localized: "Počasí na místě"), String(localized: "vítr, mlha, viditelnost – kvůli vrtulníku")),
        (String(localized: "Vaše číslo"), String(localized: "a nechte telefon zapnutý a dostupný")),
    ]

    /// nearest first when the position is known, otherwise by country
    private var hutGroups: [(title: String, huts: [Contacts.Hut])] {
        if location.location != nil {
            return [(String(localized: "Chaty – nejbližší první"), contacts.huts.sorted { (distance(to: $0) ?? .infinity) < (distance(to: $1) ?? .infinity) })]
        }
        return [(String(localized: "Chaty – Slovensko"), contacts.huts.filter { $0.country == "SK" }),
                (String(localized: "Chaty – Polsko"), contacts.huts.filter { $0.country == "PL" })].filter { !$0.1.isEmpty }
    }

    private func distance(to hut: Contacts.Hut) -> Double? {
        guard let me = location.location?.coordinate, let c = hut.coordinate else { return nil }
        return CLLocation(latitude: me.latitude, longitude: me.longitude).distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude))
    }
}

struct EmergencyCard: View {
    let item: Contacts.Emergency

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.title).font(.headline)
                Spacer(minLength: 8)
                Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(item.numbers, id: \.self) { n in
                if let url = n.url {
                    Link(destination: url) {
                        HStack(spacing: 10) {
                            Image(systemName: "phone.fill")
                            Text(n.number)
                                .font(.title3.weight(.bold))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Spacer(minLength: 0)
                            Text("Volat").font(.subheadline.weight(.semibold)).opacity(0.85)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Color(hex: 0xC62828), in: .rect(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(item.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
    }
}

struct AppRow: View {
    let app: Contacts.App

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "iphone.radiowaves.left.and.right")
                .font(.title3)
                .foregroundStyle(Color(hex: 0xC62828))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(app.name) \(Theme.flag(app.country))").font(.subheadline.weight(.semibold))
                Text(app.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if let url = URL(string: app.ios ?? app.url) {
                Link("Stáhnout", destination: url)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 4)
    }
}

/// A staffed hut: name, distance, note – and every phone number as its own row to tap and call.
struct HutContactRow: View {
    @Environment(AppModel.self) private var model
    let hut: Contacts.Hut
    var distance: Double? = nil
    /// in a hut's own detail the name, photo and the map button are already there
    var compact = false
    @State private var showPhoto = false
    /// Small hut photos next to the name – switched off for now; set to true to bring them back.
    static let showsPhotos = false

    var body: some View {
        let poi = mapPOI
        VStack(alignment: .leading, spacing: 8) {
            if !compact {
                HStack(alignment: .top, spacing: 12) {
                    if Self.showsPhotos { thumbnail(poi) }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(hut.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if let distance {
                                Text(distance.distanceText).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                            } else {
                                Text(Theme.flag(hut.country))
                            }
                        }
                        if !hut.note.isEmpty {
                            Text(hut.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else if !hut.note.isEmpty {
                Text(hut.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 6) {
                ForEach(hut.phones, id: \.self) { p in
                    if let url = p.url {
                        Link(destination: url) {
                            HStack(spacing: 12) {
                                Image(systemName: "phone.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                                    .frame(width: 32, height: 32)
                                    .background(Theme.spruceDeep, in: .circle)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(p.number).font(.body.weight(.medium)).monospacedDigit().foregroundStyle(.primary)
                                    if let d = p.detail {
                                        Text(d).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 10) {
                if let w = hut.website, let url = URL(string: w) {
                    Link(destination: url) { Label("Web", systemImage: "safari") }
                        .buttonStyle(.bordered)
                }
                if !compact, let poi {
                    Button { model.focus(on: poi) } label: { Label("Na mapě", systemImage: "map") }
                        .buttonStyle(.bordered)
                }
            }
            .font(.subheadline)
            .controlSize(.small)
        }
        .padding(.vertical, 6)
    }

    /// small photo of the hut (tap = full screen with author and licence) – or a quiet house icon
    @ViewBuilder
    private func thumbnail(_ poi: POI?) -> some View {
        let size: CGFloat = 52
        if let poi, let url = poi.imageURL(width: 240) {
            Button { showPhoto = true } label: {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.quaternary)
                    .frame(width: size, height: size)
                    .overlay {
                        AsyncImage(url: url) { img in img.resizable().scaledToFill() } placeholder: { Color.clear }
                    }
                    .clipShape(.rect(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fotka chaty")
            .fullScreenCover(isPresented: $showPhoto) { PhotoViewer(poi: poi) }
        } else {
            RoundedRectangle(cornerRadius: 10)
                .fill(Theme.color(for: .hut).opacity(0.12))
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: "house.fill").font(.title3).foregroundStyle(Theme.color(for: .hut).opacity(0.7))
                }
        }
    }

    private var mapPOI: POI? {
        guard let data = model.data else { return nil }
        let names = Set(([hut.name] + hut.aliases).map(\.searchFolded))
        if let p = data.pois.first(where: { names.contains($0.name.searchFolded) }) { return p }
        guard let c = hut.coordinate else { return nil }
        return data.pois.filter { $0.type == .hut }.min { Router.metres($0.coordinate, c) < Router.metres($1.coordinate, c) }
            .flatMap { Router.metres($0.coordinate, c) < 200 ? $0 : nil }
    }
}

struct PositionView: View {
    let location: LocationProvider

    var body: some View {
        if let l = location.location {
            let c = l.coordinate
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "%.5f° N", c.latitude)).font(.title2.weight(.bold)).monospacedDigit()
                    Text(String(format: "%.5f° E", c.longitude)).font(.title2.weight(.bold)).monospacedDigit()
                }
                .textSelection(.enabled)
                Text("\(Self.dms(c.latitude, "N"))   \(Self.dms(c.longitude, "E"))")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    if l.verticalAccuracy >= 0 {
                        Label("\(Int(l.altitude.rounded())) m", systemImage: "mountain.2")
                    }
                    Label("± \(Int(l.horizontalAccuracy.rounded())) m", systemImage: "scope")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button {
                        UIPasteboard.general.string = String(format: "%.5f, %.5f", c.latitude, c.longitude)
                    } label: {
                        Label("Kopírovat", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    ShareLink(item: String(format: "Moje poloha: %.5f° N, %.5f° E (± %d m) https://maps.apple.com/?ll=%.5f,%.5f",
                                           c.latitude, c.longitude, Int(l.horizontalAccuracy.rounded()), c.latitude, c.longitude)) {
                        Label("Poslat", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.vertical, 6)
        } else if location.denied {
            Label("Poloha není povolená. Zapni ji v Nastavení → Soukromí → Polohové služby → Taternik.", systemImage: "location.slash")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text("Zjišťuji polohu…").foregroundStyle(.secondary)
            }
        }
    }

    static func dms(_ v: Double, _ hemi: String) -> String {
        let a = abs(v)
        let d = Int(a), mFull = (a - Double(d)) * 60
        let m = Int(mFull), s = (mFull - Double(m)) * 60
        return String(format: "%d°%02d′%04.1f″ %@", d, m, s, hemi)
    }
}

@Observable
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var location: CLLocation?
    private(set) var denied = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func start() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: denied = true
        default: break
        }
        manager.startUpdatingLocation()
    }

    func stop() { manager.stopUpdatingLocation() }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in self.location = last }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.denied = status == .denied || status == .restricted
            if status == .authorizedWhenInUse || status == .authorizedAlways { self.manager.startUpdatingLocation() }
        }
    }
}
