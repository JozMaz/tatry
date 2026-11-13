import SwiftUI

// MARK: - Search

/// Search by name; with an empty query a list of all peaks / saddles / lakes / huts… (highest first).
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var browse: POIType = .peak

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    let places = (model.data?.pois(of: browse) ?? []).filter { !$0.name.isEmpty }
                    Section {
                        Picker("Procházet", selection: $browse) {
                            ForEach(POIType.browsable) { t in Label(t.pluralTitle, systemImage: t.symbol).tag(t) }
                        }
                    }
                    Section {
                        ForEach(places) { row($0, showType: false) }
                    } header: {
                        Text(verbatim: browse.countText(places.count))
                    }
                } else {
                    let results = model.data?.search(query) ?? []
                    if results.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                    ForEach(results) { row($0, showType: true) }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Vrchol, sedlo, pleso, chata…")
            .navigationTitle("Hledat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } }
            }
        }
    }

    private func row(_ poi: POI, showType: Bool) -> some View {
        Button {
            dismiss()
            model.focus(on: poi)
        } label: {
            HStack {
                POIRow(poi: poi)
                if showType {
                    Text(poi.type.title).font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
        .foregroundStyle(.primary)
    }
}
