import SwiftUI

struct JournalView: View {
    private struct Query: Hashable {
        let tripsVersion: Int
        let companionsVersion: Int
        let guestMode: Bool
        let search: String?
        let filter: TripFilter
    }

    @Environment(TripStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var search = ""
    @State private var path: [UUID] = []
    @State private var isCreating = false
    @State private var isAddingPastTrips = false
    @State private var isFiltering = false
    @State private var filter = TripFilter()
    @State private var matches: (query: Query, tripIDs: Set<UUID>)?
    @State private var createdTripID: UUID?
    @State private var isEditingToday = false
    @State private var now = Date.now
    @State private var editingBlock: String?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(spacing: 16) {
                    if store.hasLoaded, store.errorMessage != nil {
                        Label("Couldn't refresh. Pull down to try again.", systemImage: "wifi.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if search.isEmpty { todayCard }
                    FilterChip(filter: $filter)
                    ForEach(visibleTrips ?? []) { trip in
                        NavigationLink(value: trip.id) { TripCard(trip: trip) }
                            .buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .overlay { placeholder }
            .navigationTitle("Journal")
            .navigationDestination(for: UUID.self) { TripDetailView(tripID: $0) }
            .searchable(text: $search, prompt: "Trips, places, tags")
            .refreshable { await store.load() }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Add", systemImage: "plus") {
                        Button("New Trip", systemImage: "suitcase") { startEditing { isCreating = true } }
                        Button("Add Past Trips", systemImage: "clock.arrow.circlepath") { startEditing { isAddingPastTrips = true } }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Filter", systemImage: "line.3.horizontal.decrease") { isFiltering = true }
                }
            }
        }
        .task(id: query) {
            guard needsMatching else { return }
            let (trips, companions, query) = (store.trips, store.companions, query)
            let tripIDs = await Task.detached(priority: .userInitiated) {
                Self.match(query.filter.apply(to: trips, companions: companions), search: query.search)
            }.value
            if !Task.isCancelled { matches = (query, tripIDs) }
        }
        .errorAlert("Can't edit right now", message: $editingBlock)
        .sheet(isPresented: $isFiltering) { FilterEditor(title: "Filter Journal", filter: $filter) }
        .sheet(isPresented: $isAddingPastTrips) { QuickAddView() }
        .sheet(isPresented: $isCreating, onDismiss: openCreatedTrip) {
            TripEditor { createdTripID = $0 }
        }
        .sheet(isPresented: $isEditingToday) {
            if let current = store.current(at: now) { DayEditor(tripID: current.trip.id, day: current.day) }
        }
        .onChange(of: scenePhase) {
            // The editor stays on the day it opened with, even past midnight.
            if scenePhase == .active, !isEditingToday { now = .now }
        }
    }

    /// A shortcut during a trip. It waits for the latest trips, so writing never starts from an old entry.
    @ViewBuilder
    private var todayCard: some View {
        if store.canEdit, !store.guestMode, let current = store.current(at: now) {
            Button { isEditingToday = true } label: {
                HStack(spacing: 14) {
                    Image(systemName: "square.and.pencil").font(.title2).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Write about today").font(.headline)
                        Text("\(current.trip.name) · Day \(current.day.dayIndex)").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if store.isUpToDate {
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    } else if store.isLoading {
                        ProgressView()
                    }
                }
                .padding()
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
                .contentShape(.rect(cornerRadius: 20))
            }
            .buttonStyle(.plain)
            .disabled(!store.isUpToDate)
        }
    }

    private func openCreatedTrip() {
        if let createdTripID, store.trip(createdTripID) != nil { path = [createdTripID] }
        createdTripID = nil
    }

    private func startEditing(_ action: () -> Void) {
        if let block = store.editingBlock { editingBlock = block } else { action() }
    }

    // MARK: Search and filter

    private var query: Query {
        Query(
            tripsVersion: store.tripsVersion, companionsVersion: store.companionsVersion, guestMode: store.guestMode,
            search: search.nilIfBlank, filter: filter
        )
    }

    private var needsMatching: Bool { search.nilIfBlank != nil || filter.isActive }

    /// Nil while the first matches are being worked out. Later ones replace the last ones when ready.
    private var visibleTrips: [Trip]? {
        guard needsMatching else { return store.trips }
        guard let matches, matches.query.guestMode == store.guestMode else { return nil }
        return store.trips.filter { matches.tripIDs.contains($0.id) }
    }

    nonisolated private static func match(_ trips: [Trip], search: String?) -> Set<UUID> {
        guard let search else { return Set(trips.map(\.id)) }
        return Set(trips.filter { trip in
            var terms = [trip.name] + trip.typeNames
            for day in trip.days {
                terms += day.hashtags.map(\.hashtag)
                terms += day.locations.flatMap { [$0.displayName, $0.country ?? ""] }
            }
            return terms.contains { $0.localizedStandardContains(search) }
        }.map(\.id))
    }

    @ViewBuilder
    private var placeholder: some View {
        if let error = store.errorMessage, !store.hasLoaded {
            ContentUnavailableView {
                Label("Couldn't load your trips", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Try Again") { Task { await store.load() } }
            }
        } else if !store.hasLoaded {
            ProgressView()
        } else if store.trips.isEmpty {
            ContentUnavailableView(
                "No trips yet",
                systemImage: "suitcase",
                description: Text("Tap + to add your first one, or several past trips at once.")
            )
        } else if visibleTrips?.isEmpty == true {
            if filter.isActive {
                ContentUnavailableView("No trips match", systemImage: "line.3.horizontal.decrease", description: Text("Change or clear the filter to see more."))
            } else {
                ContentUnavailableView.search(text: search)
            }
        }
    }
}

private struct TripCard: View {
    let trip: Trip
    @Environment(TripStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let cover = store.cover(of: trip) {
                RemotePhoto(url: cover.fullURL, previewURL: cover.thumbnailURL)
                    .frame(height: 170)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(trip.name).font(.title3.bold())
                Text(TripDates.range(trip.startDate, trip.endDate))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if !trip.typeNames.isEmpty {
                    Text(trip.typeNames.map(\.capitalized).joined(separator: " · "))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.tint)
                }
                if !hashtags.isEmpty {
                    Text(hashtags).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 20))
        .contentShape(.rect(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }

    /// The first six different hashtags, the same as on the web.
    private var hashtags: String {
        var tags: [String] = []
        for day in trip.days {
            for tag in day.hashtags where !tags.contains(tag.hashtag) { tags.append(tag.hashtag) }
        }
        let shown = tags.prefix(6).map { "#\($0)" }.joined(separator: " ")
        return tags.count > 6 ? "\(shown) +\(tags.count - 6)" : shown
    }
}
