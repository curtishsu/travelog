import SwiftUI

struct TripDetailView: View {
    private struct EditedDay: Identifiable {
        let day: TripDay
        var id: UUID { day.id }
    }

    private let tripID: UUID
    private let focusedDayID: UUID?
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isEditingTrip = false
    @State private var editedDay: EditedDay?
    @State private var isConfirmingDelete = false
    @State private var isDeleting = false
    @State private var error: String?
    @State private var highlightedParagraph: String?

    init(tripID: UUID, focusedDayID: UUID? = nil) {
        self.tripID = tripID
        self.focusedDayID = focusedDayID
    }

    var body: some View {
        if let trip = store.trip(tripID) {
            content(trip)
        } else {
            ContentUnavailableView("This trip was deleted", systemImage: "suitcase")
        }
    }

    private func content(_ trip: Trip) -> some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(TripDates.range(trip.startDate, trip.endDate), systemImage: "calendar")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if !trip.typeNames.isEmpty { TagRow(tags: trip.typeNames.map(\.capitalized)) }
                        if let companions = companions(on: trip) {
                            Label(companions, systemImage: "person.2")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("With \(companions)")
                        }
                    }
                }

                let stories = stories(in: trip)
                if !stories.isEmpty {
                    Section("Stories") {
                        StoriesRow(stories: stories) { story in
                            withAnimation { proxy.scrollTo(story.dayID, anchor: .top) }
                            highlight(story.paragraph.id)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                }

                if store.hidesReflection(of: trip) {
                    Section("Reflection") { HiddenLabel() }
                } else if let reflection = trip.reflection?.nilIfBlank {
                    Section("Reflection") { JournalText(text: reflection) }
                }

                ForEach(trip.days) { day in
                    Section {
                        if store.hides(day, in: trip) {
                            HiddenLabel()
                        } else {
                            DayContent(day: day, highlightedParagraph: highlightedParagraph)
                        }
                    } header: {
                        DayHeader(trip: trip, day: day) { editedDay = EditedDay(day: day) }
                    }
                    .id(day.id)
                }

                if !trip.links.isEmpty, !(store.guestMode && trip.isContentLocked) {
                    Section("Links") {
                        ForEach(trip.links, id: \.self) { link in
                            if let url = URL(string: link.url), ["http", "https", "mailto"].contains(url.scheme?.lowercased()) {
                                Link(link.label, destination: url)
                            } else {
                                Text(link.label)
                            }
                        }
                    }
                }
            }
            .onAppear {
                if let focusedDayID { proxy.scrollTo(focusedDayID, anchor: .top) }
            }
        }
        .task {
            await store.prepareThumbnails(trip.days.filter { !store.hides($0, in: trip) }.flatMap(\.photos))
        }
        .navigationTitle(trip.name)
        .navigationBarTitleDisplayMode(.large)
        .disabled(isDeleting)
        .overlay { if isDeleting { ProgressView("Deleting…").padding().background(.regularMaterial, in: .rect(cornerRadius: 12)) } }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                EditingButton { isEditingTrip = true } label: { Label("Edit Trip", systemImage: "pencil") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                EditingButton(role: .destructive) { isConfirmingDelete = true } label: { Label("Delete Trip", systemImage: "trash") }
            }
        }
        .sheet(isPresented: $isEditingTrip) { TripEditor(trip: trip) }
        .sheet(item: $editedDay) { DayEditor(tripID: tripID, day: $0.day) }
        .confirmationDialog("Delete “\(trip.name)”?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete Trip", role: .destructive, action: delete)
        } message: {
            Text("This deletes every day, journal entry and photo in the trip. It can't be undone.")
        }
        .errorAlert("Couldn't delete the trip", message: $error)
    }

    private func stories(in trip: Trip) -> [TripStory] {
        trip.days.filter { !store.hides($0, in: trip) }.flatMap { day in
            day.journal.filter(\.isStory).map {
                TripStory(paragraph: $0, dayID: day.id, dayIndex: day.dayIndex, place: day.locations.first?.displayName)
            }
        }
    }

    private func companions(on trip: Trip) -> String? {
        let groups = trip.companionGroupIDs.compactMap(store.companions.group).map { group in
            group.members.isEmpty ? group.name : "\(group.name) (\(group.memberSummary))"
        }
        let names = groups + trip.companionPersonIDs.compactMap(store.companions.person).map(\.fullName)
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    private func highlight(_ paragraphID: String) {
        withAnimation { highlightedParagraph = paragraphID }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if highlightedParagraph == paragraphID { withAnimation { highlightedParagraph = nil } }
        }
    }

    private func delete() {
        guard !isDeleting else { return }
        isDeleting = true
        Task {
            do {
                try await store.deleteTrip(tripID)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                isDeleting = false
            }
        }
    }
}

private struct DayHeader: View {
    let trip: Trip
    let day: TripDay
    let onEdit: () -> Void
    @Environment(TripStore.self) private var store
    @State private var isSaving = false
    @State private var error: String?

    var body: some View {
        HStack(spacing: 16) {
            Text("Day \(day.dayIndex) · \(TripDates.day(day.date))")
            Spacer()
            EditingButton(action: toggleFavorite) {
                Image(systemName: day.isFavorite ? "star.fill" : "star").foregroundStyle(day.isFavorite ? .yellow : .secondary)
            }
            // Locked days can only be changed in the editor, the same as on the web.
            .disabled(isSaving || trip.isContentLocked || day.isLocked)
            .accessibilityLabel("Favorite day \(day.dayIndex)")
            .accessibilityAddTraits(day.isFavorite ? .isSelected : [])
            EditingButton(action: onEdit) { Image(systemName: "pencil") }
                .accessibilityLabel("Edit day \(day.dayIndex)")
        }
        .buttonStyle(.borderless)
        .textCase(nil)
        .errorAlert("Couldn't save", message: $error)
    }

    private func toggleFavorite() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await store.updateDay(day.id, of: trip.id, DayUpdate(isFavorite: !day.isFavorite))
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct DayContent: View {
    let day: TripDay
    let highlightedParagraph: String?

    var body: some View {
        let journal = day.journal
        VStack(alignment: .leading, spacing: 12) {
            if let highlight = day.highlight?.nilIfBlank {
                JournalText(text: highlight).font(.headline)
            }
            if !day.locations.isEmpty {
                Label(day.locations.map(\.displayName).joined(separator: ", "), systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(journal) { paragraph in
                JournalText(text: paragraph.text)
                    .background {
                        if paragraph.id == highlightedParagraph {
                            RoundedRectangle(cornerRadius: 8).fill(.tint.opacity(0.2)).padding(-6)
                        }
                    }
            }
            if !day.photos.isEmpty { PhotoStrip(photos: day.photos) }
            if !day.hashtags.isEmpty { TagRow(tags: day.hashtags.map { "#\($0.hashtag)" }) }
            if day.highlight?.nilIfBlank == nil, journal.isEmpty, day.locations.isEmpty, day.photos.isEmpty, day.hashtags.isEmpty {
                Text("Nothing logged for this day").foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct HiddenLabel: View {
    var body: some View {
        Label("Hidden in Guest Mode", systemImage: "lock.fill").foregroundStyle(.secondary)
    }
}
