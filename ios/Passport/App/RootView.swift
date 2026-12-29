import SwiftUI

struct RootView: View {
    @State private var auth: AuthStore
    private let repository: TripRepository

    init(backend: Backend) {
        _auth = State(initialValue: AuthStore(backend: backend))
        repository = TripRepository(backend: backend)
    }

    var body: some View {
        Group {
            switch auth.state {
            case .loading:
                ProgressView()
            case .signedOut:
                AuthView()
            case .signedIn(let userID):
                // The id gives each account its own store, so one person's trips never show for another.
                SignedInView(repository: repository, userID: userID)
                    .id(userID)
            }
        }
        .environment(auth)
        .task { await auth.observe() }
    }
}

private struct SignedInView: View {
    private enum Screen { case journal, globe, stats, settings }

    @State private var store: TripStore
    @State private var uploads: PhotoUploads
    @State private var screen: Screen = .journal
    @State private var hasOpenedGlobe = false

    init(repository: TripRepository, userID: UUID) {
        let store = TripStore(repository: repository, userID: userID)
        _store = State(initialValue: store)
        _uploads = State(initialValue: PhotoUploads(store: store))
    }

    var body: some View {
        TabView(selection: $screen) {
            Tab("Journal", systemImage: "book.closed", value: Screen.journal) { JournalView() }
            Tab("Globe", systemImage: "globe.americas.fill", value: Screen.globe) {
                // The map is costly to start, so it waits for the first visit and then stays.
                if hasOpenedGlobe { GlobeScreen() } else { Color.black.ignoresSafeArea() }
            }
            Tab("Stats", systemImage: "chart.bar.xaxis", value: Screen.stats) { StatsView() }
            Tab("Settings", systemImage: "gearshape", value: Screen.settings) { SettingsView() }
        }
        .onChange(of: screen) { if screen == .globe { hasOpenedGlobe = true } }
        .environment(store)
        .environment(uploads)
        .task { await store.load() }
    }
}
