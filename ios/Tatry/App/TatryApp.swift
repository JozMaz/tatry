import SwiftUI
import SwiftData

@main
struct TatryApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    let container: ModelContainer
    @State private var model: AppModel

    init() {
        OfflineMaps.install()   // before any map view: downloaded tiles are served from the phone
        let container: ModelContainer
        do {
            container = try ModelContainer(for: Hike.self, PlannedRoute.self, PeakVisit.self)
        } catch {
            // Schema changed during prototyping – fall back to a fresh in-memory store rather than crash.
            container = try! ModelContainer(for: Hike.self, PlannedRoute.self, PeakVisit.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        }
        self.container = container
        _model = State(initialValue: AppModel(context: container.mainContext))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Theme.spruce)
                .task { await model.load() }
                .onOpenURL { url in
                    if url.pathExtension.lowercased() == "gpx" { model.importGPX(url) }
                }
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            Tab("Mapa", systemImage: "map.fill", value: AppTab.map) {
                MapScreen()
            }
            Tab("Trasy", systemImage: "point.topright.arrow.triangle.backward.to.point.bottomleft.scurvepath", value: AppTab.routes) {
                RoutesView()
            }
            Tab("Pomoc", systemImage: "cross.case.fill", value: AppTab.help) {
                HelpView()
            }
        }
        #if DEBUG
        .sheet(item: $model.debugScreen) { $0.view }
        #endif
        .overlay {
            if model.data == nil {
                LoadingView(error: model.loadError)
            }
        }
        // avalanche bulletins: live while the app is open (every 15 min) and on return to the app
        .task {
            while !Task.isCancelled {
                await model.avalanche.refresh(ifOlderThan: 600)
                try? await Task.sleep(for: .seconds(900))
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.avalanche.refresh(ifOlderThan: 600) }
                Task { await NotificationStore.shared.refresh() }   // still allowed? current push address?
                model.account.scheduleSync()        // routes edited on another device
            }
        }
        // back online → send what was saved without signal
        .onChange(of: model.offline.online) { _, online in
            if online { model.account.scheduleSync() }
        }
    }
}

struct LoadingView: View {
    let error: String?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.spruceDeep, Color(hex: 0x0E2F25)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "mountain.2.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.white)
                Text(verbatim: "Taternik")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                if let error {
                    Text("Data se nepodařilo načíst: \(error)")
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding()
                } else {
                    ProgressView().tint(.white)
                }
            }
        }
    }
}
