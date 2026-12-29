import PhotosUI
import SwiftUI

/// Edits one day of a trip, with buttons to move to the day before or after.
struct DayEditor: View {
    let tripID: UUID

    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var day: TripDay
    @State private var draft: DayDraft
    @State private var original: DayDraft
    @State private var pendingTag = ""
    @State private var isSaving = false
    @State private var isConfirmingDiscard = false
    @State private var dayAfterConfirming: TripDay?
    @State private var error: String?
    @FocusState private var focusedParagraph: UUID?

    init(tripID: UUID, day: TripDay) {
        self.tripID = tripID
        let draft = DayDraft(day)
        _day = State(initialValue: day)
        _draft = State(initialValue: draft)
        _original = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("The best part of the day", text: $draft.highlight, axis: .vertical)
                } header: {
                    Text("Highlight")
                } footer: {
                    if let problem = draft.problem { Text(problem).foregroundStyle(.red) }
                }
                journal
                places
                Section("Hashtags") {
                    TagEditor(prompt: "Add a hashtag", prefix: "#", tags: $draft.hashtags, pending: $pendingTag, suggestions: store.knownHashtags)
                }
                DayPhotosSection(tripID: tripID, dayID: day.id)
                Section {
                    Toggle("Favorite Day", systemImage: "star", isOn: $draft.isFavorite)
                    Toggle("Lock Day", systemImage: "lock", isOn: $draft.isLocked).disabled(isTripLocked)
                } footer: {
                    Text(isTripLocked ? "The whole trip is locked, so this day is too." : "Locked days are hidden while Guest Mode is on.")
                }
            }
            .id(day.id)
            .disabled(isSaving)
            .navigationTitle("Day \(day.dayIndex)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .interactiveDismissDisabled(isDirty || isSaving)
        .errorAlert("Couldn't save", message: $error)
        .confirmationDialog(
            "Save changes to Day \(day.dayIndex)?",
            isPresented: Binding(get: { dayAfterConfirming != nil }, set: { if !$0 { dayAfterConfirming = nil } }),
            titleVisibility: .visible,
            presenting: dayAfterConfirming
        ) { next in
            Button("Save and Continue") { save { open(next) } }
            Button("Discard Changes", role: .destructive) { open(next) }
            Button("Keep Editing", role: .cancel) {}
        }
    }

    // MARK: Sections

    private var journal: some View {
        Section {
            ForEach($draft.paragraphs) { $paragraph in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        if paragraph.isStory {
                            Label("Story", systemImage: "book.pages").font(.caption.weight(.semibold)).foregroundStyle(.tint)
                        }
                        TextField("Write what you want to remember", text: $paragraph.text, axis: .vertical)
                            .focused($focusedParagraph, equals: paragraph.id)
                    }
                    paragraphMenu(paragraph)
                }
            }
            Button("Add Paragraph", systemImage: "plus") { addParagraph(at: draft.paragraphs.endIndex) }
        } header: {
            Text("Journal")
        } footer: {
            Text("A blank line also starts a new paragraph. Stories are featured at the top of the trip.")
        }
    }

    private func paragraphMenu(_ paragraph: DayDraft.Paragraph) -> some View {
        let index = draft.paragraphs.firstIndex { $0.id == paragraph.id } ?? 0
        return Menu("Paragraph \(index + 1) options", systemImage: "ellipsis.circle") {
            Button(paragraph.isStory ? "Remove from Stories" : "Mark as Story", systemImage: "book.pages") {
                draft.paragraphs[index].isStory.toggle()
            }
            Button("Move Up", systemImage: "arrow.up") { draft.paragraphs.swapAt(index, index - 1) }.disabled(index == 0)
            Button("Move Down", systemImage: "arrow.down") { draft.paragraphs.swapAt(index, index + 1) }
                .disabled(index >= draft.paragraphs.count - 1)
            Button("Add Paragraph Below", systemImage: "plus") { addParagraph(at: index + 1) }
            Button("Delete Paragraph", systemImage: "trash", role: .destructive) {
                draft.paragraphs.removeAll { $0.id == paragraph.id }
            }
        }
        .labelStyle(.iconOnly)
    }

    private var places: some View {
        Section("Places") {
            ForEach(day.locations.filter { !draft.removedPlaceIDs.contains($0.id) }) { location in
                placeRow(location.displayName) { draft.removedPlaceIDs.insert(location.id) }
            }
            ForEach(draft.newPlaces) { new in
                placeRow(new.place.displayName) { draft.newPlaces.removeAll { $0.id == new.id } }
            }
            NavigationLink {
                PlacePicker(usedOnTrip: placesUsedOnTrip) { draft.newPlaces.append(.init(place: $0)) }
            } label: {
                Label("Add Place", systemImage: "plus").foregroundStyle(.tint)
            }
        }
    }

    private func placeRow(_ name: String, remove: @escaping () -> Void) -> some View {
        HStack {
            Label(name, systemImage: "mappin")
            Spacer()
            Button("Remove \(name)", systemImage: "xmark.circle.fill", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(isDirty ? "Cancel" : "Close") { if isDirty { isConfirmingDiscard = true } else { dismiss() } }
                .disabled(isSaving)
                .confirmationDialog("Discard your changes?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                    Button("Discard Changes", role: .destructive) { dismiss() }
                    Button("Keep Editing", role: .cancel) {}
                }
        }
        ToolbarItem(placement: .confirmationAction) {
            if isSaving {
                ProgressView()
            } else {
                Button("Save") { save { dismiss() } }.disabled(!isDirty || draft.problem != nil)
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Previous Day", systemImage: "chevron.left") { move(to: neighbor(-1)) }
                .disabled(neighbor(-1) == nil || isSaving)
            Spacer()
            Text(TripDates.day(day.date)).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Button("Next Day", systemImage: "chevron.right") { move(to: neighbor(1)) }
                .disabled(neighbor(1) == nil || isSaving)
        }
    }

    // MARK: Actions

    private var isDirty: Bool { draft != original || pendingTag.nilIfBlank != nil }
    private var isTripLocked: Bool { store.trip(tripID)?.isContentLocked ?? false }

    private func neighbor(_ offset: Int) -> TripDay? {
        store.trip(tripID)?.days.first { $0.dayIndex == day.dayIndex + offset }
    }

    private func move(to next: TripDay?) {
        guard let next else { return }
        if isDirty { dayAfterConfirming = next } else { open(next) }
    }

    private func open(_ next: TripDay) {
        day = store.trip(tripID)?.days.first { $0.id == next.id } ?? next
        draft = DayDraft(day)
        original = draft
        pendingTag = ""
    }

    private func addParagraph(at index: Int) {
        let paragraph = DayDraft.Paragraph()
        draft.paragraphs.insert(paragraph, at: index)
        focusedParagraph = paragraph.id
    }

    private func save(then finish: @escaping () -> Void) {
        TagEditor.add(&pendingTag, to: &draft.hashtags)
        guard !isSaving else { return }
        if let problem = draft.problem {
            error = problem
            return
        }
        guard let update = draft.changes(from: day) else { return finish() }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await store.updateDay(day.id, of: tripID, update)
                finish()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// Places from the trip's other days, latest first, without the ones already on this day.
    private var placesUsedOnTrip: [PlaceSuggestion] {
        func key(_ city: String?, _ country: String?) -> String { "\(city ?? "")|\(country ?? "")".lowercased() }
        var seen = Set(day.locations.filter { !draft.removedPlaceIDs.contains($0.id) }.map { key($0.city, $0.country) })
        seen.formUnion(draft.newPlaces.map { key($0.place.city, $0.place.country) })
        return (store.trip(tripID)?.days.reversed() ?? []).flatMap(\.locations).compactMap { location in
            guard location.city?.nilIfBlank != nil, let lat = location.lat, let lng = location.lng,
                  seen.insert(key(location.city, location.country)).inserted else { return nil }
            return PlaceSuggestion(
                displayName: location.displayName, city: location.city, region: location.region,
                country: location.country, lat: lat, lng: lng
            )
        }
    }
}

/// Photos are added and deleted right away, separately from the rest of the day.
private struct DayPhotosSection: View {
    let tripID: UUID
    let dayID: UUID
    @Environment(TripStore.self) private var store
    @Environment(PhotoUploads.self) private var uploads
    @State private var picked: [PhotosPickerItem] = []
    @State private var photoToDelete: TripPhoto?
    @State private var deleting: Set<UUID> = []
    @State private var error: String?

    var body: some View {
        Section {
            if !photos.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], spacing: 8) {
                    ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                        RemotePhoto(url: photo.thumbnailURL)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(.rect(cornerRadius: 12))
                            .opacity(deleting.contains(photo.id) ? 0.4 : 1)
                            .accessibilityElement()
                            .accessibilityLabel("Photo \(index + 1)")
                            .overlay(alignment: .topTrailing) {
                                Button("Delete photo \(index + 1)", systemImage: "trash.circle.fill") { photoToDelete = photo }
                                    .labelStyle(.iconOnly)
                                    .buttonStyle(.borderless)
                                    .font(.title2)
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.6))
                                    .padding(4)
                                    .disabled(deleting.contains(photo.id))
                            }
                    }
                }
            }
            ForEach(uploads.uploads(for: dayID)) { UploadRow(upload: $0) }
            PhotosPicker(selection: $picked, maxSelectionCount: 30, matching: .images, preferredItemEncoding: .current) {
                Label("Add Photos", systemImage: "photo.badge.plus")
            }
        } header: {
            Text("Photos")
        } footer: {
            Text("Photos save right away, even if you cancel other changes.")
        }
        .onChange(of: picked) {
            guard !picked.isEmpty else { return }
            uploads.add(picked, to: dayID, of: tripID)
            picked = []
        }
        .confirmationDialog(
            "Delete this photo?",
            isPresented: Binding(get: { photoToDelete != nil }, set: { if !$0 { photoToDelete = nil } }),
            titleVisibility: .visible,
            presenting: photoToDelete
        ) { photo in
            Button("Delete Photo", role: .destructive) { delete(photo) }
        } message: { _ in
            Text("This can't be undone.")
        }
        .errorAlert("Couldn't delete the photo", message: $error)
    }

    private var photos: [TripPhoto] { store.trip(tripID)?.days.first { $0.id == dayID }?.photos ?? [] }

    private func delete(_ photo: TripPhoto) {
        guard deleting.insert(photo.id).inserted else { return }
        Task {
            defer { deleting.remove(photo.id) }
            do {
                try await store.deletePhoto(photo.id, from: dayID, of: tripID)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct UploadRow: View {
    let upload: PhotoUploads.Upload
    @Environment(PhotoUploads.self) private var uploads

    var body: some View {
        switch upload.status {
        case .waiting:
            Label("Waiting to upload", systemImage: "clock").foregroundStyle(.secondary)
        case .uploading(let fraction):
            ProgressView(value: fraction) { Text(fraction < 1 ? "Uploading photo" : "Finishing up").font(.subheadline) }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                Label(message, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.red)
                HStack(spacing: 20) {
                    Button("Try Again") { uploads.retry(upload.id) }
                    Button("Remove", role: .destructive) { uploads.remove(upload.id) }
                }
                .buttonStyle(.borderless)
            }
        }
    }
}
