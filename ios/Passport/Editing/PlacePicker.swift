import SwiftUI

/// Searches for a city, or picks one already used on the trip.
struct PlacePicker: View {
    let usedOnTrip: [PlaceSuggestion]
    let onPick: (PlaceSuggestion) -> Void

    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [PlaceSuggestion] = []
    @State private var searched: String?
    @State private var error: String?

    /// The web app also waits for two characters.
    private var search: String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 2 ? trimmed : nil
    }

    var body: some View {
        List {
            if search == nil {
                if !usedOnTrip.isEmpty {
                    Section("Already on this trip") { rows(usedOnTrip) }
                }
            } else {
                rows(results)
            }
        }
        .overlay {
            if let search {
                if let error {
                    ContentUnavailableView("Couldn't search", systemImage: "wifi.exclamationmark", description: Text(error))
                } else if results.isEmpty {
                    if searched == search { ContentUnavailableView.search(text: search) } else { ProgressView() }
                }
            } else if usedOnTrip.isEmpty {
                ContentUnavailableView("Search for a city or town", systemImage: "mappin.and.ellipse")
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "City or town")
        .autocorrectionDisabled()
        .navigationTitle("Add Place")
        .navigationBarTitleDisplayMode(.inline)
        // A new letter cancels this and starts over, so only the last search is sent.
        .task(id: search) {
            error = nil
            guard let search else {
                results = []
                searched = nil
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(300))
                let found = try await store.searchPlaces(search)
                try Task.checkCancellation()
                results = found
                searched = search
            } catch {
                guard !Task.isCancelled else { return }
                results = []
                self.error = error.localizedDescription
            }
        }
    }

    private func rows(_ places: [PlaceSuggestion]) -> some View {
        ForEach(places, id: \.self) { place in
            Button {
                onPick(place)
                dismiss()
            } label: {
                Label(place.displayName, systemImage: "mappin").foregroundStyle(.primary)
            }
        }
    }
}
