import CoreLocation
import SwiftUI

struct GlobeScreen: View {
    private enum Panel { case filter, timeline }

    @Environment(TripStore.self) private var store
    @Environment(PhotoUploads.self) private var uploads
    @State private var mode: PlaceMode = .country
    @State private var colorMode: ColorMode = .none
    @State private var selected: Place?
    @State private var computed: GlobeContent?
    @State private var filter = TripFilter()
    @State private var isFiltering = false
    @State private var isShowingTimeline = false
    /// Opens once the place sheet has closed, because only one can show at a time.
    @State private var nextPanel: Panel?

    private let hasToken = AppConfig.current?.hasMapboxToken ?? false

    var body: some View {
        NavigationStack {
            Group {
                if hasToken {
                    globe
                } else {
                    ContentUnavailableView(
                        "Mapbox token missing",
                        systemImage: "globe",
                        description: Text("Add MAPBOX_PUBLIC_TOKEN to Config/Secrets.xcconfig and build again.")
                    )
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Show", selection: $mode) {
                        ForEach(PlaceMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Timeline", systemImage: "play.circle") { open(.timeline) }
                    .disabled(!store.hasLoaded || !hasToken)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Filter", systemImage: "line.3.horizontal.decrease") { open(.filter) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Color by", systemImage: "paintpalette") {
                        Picker("Color by", selection: $colorMode) {
                            ForEach(ColorMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                    }
                }
            }
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        }
        .environment(\.colorScheme, .dark)
        .sheet(item: $selected, onDismiss: showNextPanel) { place in
            PlaceSheet(place: place)
                .environment(store)
                .environment(uploads)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationContentInteraction(.scrolls)
        }
        .sheet(isPresented: $isFiltering) { FilterEditor(title: "Filter Globe", favoritesStandAlone: true, filter: $filter) }
        .fullScreenCover(isPresented: $isShowingTimeline) { TimelineScreen(filter: filter) }
        .sensoryFeedback(.selection, trigger: selected?.id) { _, new in new != nil }
        .onChange(of: mode) { selected = nil }
        .onChange(of: store.guestMode) { selected = nil }
    }

    private func open(_ panel: Panel) {
        nextPanel = panel
        if selected == nil { showNextPanel() } else { selected = nil }
    }

    private func showNextPanel() {
        switch nextPanel {
        case .filter: isFiltering = true
        case .timeline: isShowingTimeline = true
        case nil: break
        }
        nextPanel = nil
    }

    private var globe: some View {
        GlobeMap(content: content, selected: selected) { selected = $0 }
            .equatable()
            .ignoresSafeArea()
            .overlay(alignment: .top) { FilterChip(filter: $filter).padding(.top, 8) }
            .overlay(alignment: .bottom) { footer }
            .task(id: request) {
                guard store.hasLoaded else { return }
                let content = await GlobeContent.make(trips: store.trips, companions: store.companions, request: request)
                guard !Task.isCancelled else { return }
                computed = content
                // The open place may have changed, or be filtered out now.
                if let selected { self.selected = content.place(id: selected.id) }
            }
    }

    /// Never places from before Guest Mode was turned on.
    private var content: GlobeContent? { computed?.request.guestMode == store.guestMode ? computed : nil }

    private var request: GlobeContent.Request {
        GlobeContent.Request(
            tripsVersion: store.tripsVersion, companionsVersion: store.companionsVersion, guestMode: store.guestMode,
            filter: filter, mode: mode, colorMode: colorMode
        )
    }

    private var isEmpty: Bool { content?.places.isEmpty ?? false }

    @ViewBuilder
    private var footer: some View {
        Group {
            if !store.hasLoaded {
                if let error = store.errorMessage { Text(error) } else { ProgressView() }
            } else if isEmpty {
                Text(filter.isActive ? "No places match the filter" : "Places you log appear here")
            } else if colorMode != .none {
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(content?.legend ?? []) { entry in
                            Label {
                                Text(entry.label)
                            } icon: {
                                Circle().fill(Color(hex: entry.hex)).frame(width: 10, height: 10)
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
        }
        .font(.footnote.weight(.medium))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: .capsule)
        .padding(.horizontal)
        .padding(.bottom, 36)
        .opacity(!store.hasLoaded || isEmpty || colorMode != .none ? 1 : 0)
    }
}

extension Place {
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
}

extension Color {
    init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
