import SwiftUI

/// Every day logged at one city or country, with a link into each trip.
struct PlaceSheet: View {
    let place: Place
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(place.visits) { visit in
                NavigationLink {
                    TripDetailView(tripID: visit.trip.id, focusedDayID: visit.day.id)
                } label: {
                    VisitRow(visit: visit, isHidden: store.hides(visit.day, in: visit.trip))
                }
            }
            .task {
                await store.prepareThumbnails(
                    place.visits.filter { !store.hides($0.day, in: $0.trip) }.compactMap(\.day.photos.first)
                )
            }
            .navigationTitle(place.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }
}

private struct VisitRow: View {
    let visit: PlaceVisit
    let isHidden: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(visit.trip.name).font(.headline)
                Text("Day \(visit.day.dayIndex) · \(TripDates.day(visit.day.date))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if isHidden {
                    HiddenLabel().font(.subheadline)
                } else {
                    if let highlight = visit.day.highlight?.nilIfBlank {
                        Text(highlight).font(.subheadline).lineLimit(3)
                    }
                    if !visit.day.hashtags.isEmpty {
                        Text(visit.day.hashtags.map { "#\($0.hashtag)" }.joined(separator: " "))
                            .font(.caption)
                            .foregroundStyle(.tint)
                    }
                }
            }
            Spacer(minLength: 0)
            if !isHidden, let photo = visit.day.photos.first {
                RemotePhoto(url: photo.thumbnailURL)
                    .frame(width: 64, height: 64)
                    .clipShape(.rect(cornerRadius: 10))
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
    }
}
