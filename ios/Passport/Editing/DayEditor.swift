import PhotosUI
import SwiftUI

/// Edits one day of a trip, with buttons to move to the day before or after.
struct DayEditor: View {
    private let tripID: UUID
    private let firstDay: TripDay

    @Environment(TripStore.self) private var store
    @State private var model: DayEditing?

    init(tripID: UUID, day: TripDay) {
        self.tripID = tripID
        firstDay = day
    }

    var body: some View {
        ZStack {
            Color.clear
            if let model { DayForm(model: model) }
        }
        .onAppear { if model == nil { model = DayEditing(store: store, tripID: tripID, day: firstDay) } }
        // Also covers signing out.
        .onDisappear { model?.close() }
    }
}

private struct DayForm: View {
    @Bindable var model: DayEditing

    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingDiscard = false
    @State private var isConfirmingDelete = false
    @State private var dayAfterConfirming: TripDay?
    @FocusState private var focusedParagraph: UUID?

    private var day: TripDay { model.day }
    private var draft: DayDraft {
        get { model.draft }
        nonmutating set { model.draft = newValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("The best part of the day", text: $model.draft.highlight, axis: .vertical)
                } header: {
                    Text("Highlight")
                } footer: {
                    if let problem = draft.problem { Text(problem).foregroundStyle(.red) }
                }
                journal
                places
                Section("Hashtags") {
                    TagEditor(prompt: "Add a hashtag", prefix: "#", tags: $model.draft.hashtags, pending: $model.pendingTag, suggestions: store.knownHashtags)
                }
                DayPhotosSection(model: model)
                Section {
                    Toggle("Favorite Day", systemImage: "star", isOn: $model.draft.isFavorite)
                    Toggle("Lock Day", systemImage: "lock", isOn: $model.draft.isLocked).disabled(model.isTripLocked)
                } footer: {
                    Text(model.isTripLocked ? "The whole trip is locked, so this day is too." : "Locked days are hidden while Guest Mode is on.")
                }
            }
            .id(day.id)
            .disabled(model.isSaving)
            .navigationTitle("Day \(day.dayIndex)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { progress }
        }
        .interactiveDismissDisabled(model.isDirty || model.isSaving)
        .errorAlert("Not everything was saved", message: $model.error)
        .onChange(of: store.guestMode) {
            guard store.guestMode else { return }
            model.close()
            dismiss()
        }
        .confirmationDialog(
            "Save changes to Day \(day.dayIndex)?",
            isPresented: Binding(get: { dayAfterConfirming != nil }, set: { if !$0 { dayAfterConfirming = nil } }),
            titleVisibility: .visible,
            presenting: dayAfterConfirming
        ) { next in
            Button("Save and Continue") { save { open(next) } }
            Button("Discard Changes", role: .destructive) { open(next) }
            Button("Keep Editing", role: .cancel) {}
        } message: { _ in
            if let note = [deleteNote, savedNote].compactMap({ $0 }).joined(separator: " ").nilIfBlank { Text(note) }
        }
    }

    /// Saved photos can't come back after a save deletes them.
    private var deleteNote: String? {
        model.removedPhotoIDs.isEmpty ? nil : "Saving permanently deletes \(DayEditing.count(model.removedPhotoIDs.count))."
    }

    /// After a save that only partly worked.
    private var savedNote: String? {
        model.mayHaveSavedPart ? "Photos and changes that were already saved will stay saved." : nil
    }

    @ViewBuilder
    private var progress: some View {
        if let progress = model.progress {
            VStack(alignment: .leading, spacing: 6) {
                Text(progress.label).font(.subheadline)
                ProgressView(value: progress.fraction)
            }
            .padding()
            .background(.regularMaterial, in: .rect(cornerRadius: 16))
            .padding(.horizontal)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Sections

    private var journal: some View {
        Section {
            ForEach($model.draft.paragraphs) { $paragraph in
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
            Button(model.isDirty ? "Cancel" : "Close") { if model.isDirty { isConfirmingDiscard = true } else { dismiss() } }
                .disabled(model.isSaving)
                .confirmationDialog("Discard your changes?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                    Button("Discard Changes", role: .destructive) { dismiss() }
                    Button("Keep Editing", role: .cancel) {}
                } message: {
                    if let savedNote { Text(savedNote) }
                }
        }
        ToolbarItem(placement: .confirmationAction) {
            if model.isSaving {
                ProgressView()
            } else {
                Button("Save") { if model.removedPhotoIDs.isEmpty { save { dismiss() } } else { isConfirmingDelete = true } }
                    .disabled(!model.isDirty || draft.problem != nil)
                    .confirmationDialog(
                        "Delete \(DayEditing.count(model.removedPhotoIDs.count))?", isPresented: $isConfirmingDelete, titleVisibility: .visible
                    ) {
                        Button("Save and Delete", role: .destructive) { save { dismiss() } }
                        Button("Keep Editing", role: .cancel) {}
                    } message: {
                        Text("Saving permanently deletes the photos you removed.")
                    }
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Previous Day", systemImage: "chevron.left") { move(to: neighbor(-1)) }
                .disabled(neighbor(-1) == nil || model.isSaving)
            Spacer()
            Text(TripDates.day(day.date)).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Button("Next Day", systemImage: "chevron.right") { move(to: neighbor(1)) }
                .disabled(neighbor(1) == nil || model.isSaving)
        }
    }

    // MARK: Actions

    private func neighbor(_ offset: Int) -> TripDay? {
        store.trip(model.tripID)?.days.first { $0.dayIndex == day.dayIndex + offset }
    }

    private func move(to next: TripDay?) {
        guard let next else { return }
        if model.isDirty { dayAfterConfirming = next } else { open(next) }
    }

    private func open(_ next: TripDay) { model.open(next) }

    private func addParagraph(at index: Int) {
        let paragraph = DayDraft.Paragraph()
        draft.paragraphs.insert(paragraph, at: index)
        focusedParagraph = paragraph.id
    }

    private func save(then finish: @escaping () -> Void) {
        model.save(then: finish)
    }

    /// Places from the trip's other days, latest first, without the ones already on this day.
    private var placesUsedOnTrip: [PlaceSuggestion] {
        func key(_ city: String?, _ country: String?) -> String { "\(city ?? "")|\(country ?? "")".lowercased() }
        var seen = Set(day.locations.filter { !draft.removedPlaceIDs.contains($0.id) }.map { key($0.city, $0.country) })
        seen.formUnion(draft.newPlaces.map { key($0.place.city, $0.place.country) })
        return (store.trip(model.tripID)?.days.reversed() ?? []).flatMap(\.locations).compactMap { location in
            guard location.city?.nilIfBlank != nil, let lat = location.lat, let lng = location.lng,
                  seen.insert(key(location.city, location.country)).inserted else { return nil }
            return PlaceSuggestion(
                displayName: location.displayName, city: location.city, region: location.region,
                country: location.country, lat: lat, lng: lng
            )
        }
    }
}

/// Photos to add or delete when the day is saved.
private struct DayPhotosSection: View {
    let model: DayEditing
    @State private var picked: [PhotosPickerItem] = []

    var body: some View {
        Section {
            if !model.savedPhotos.isEmpty || !model.newPhotos.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], spacing: 8) {
                    ForEach(Array(model.savedPhotos.enumerated()), id: \.element.id) { index, photo in
                        RemotePhoto(url: photo.thumbnailURL)
                            .photoTile(label: "Photo \(index + 1)", removeLabel: "Remove photo \(index + 1)") { model.removeSaved(photo.id) }
                    }
                    ForEach(Array(model.newPhotos.enumerated()), id: \.element.id) { index, photo in
                        NewPhotoTile(photo: photo)
                            .photoTile(label: "New photo \(index + 1), not saved yet", removeLabel: "Remove new photo \(index + 1)") {
                                model.removeNew(photo.id)
                            }
                    }
                }
            }
            PhotosPicker(selection: $picked, maxSelectionCount: 30, matching: .images, preferredItemEncoding: .current) {
                Label("Add Photos", systemImage: "photo.badge.plus")
            }
        } header: {
            Text("Photos")
        } footer: {
            if let summary { Text(summary) }
        }
        .onChange(of: picked) {
            guard !picked.isEmpty else { return }
            model.addPhotos(picked.map { item in { try await item.loadTransferable(type: Data.self) } })
            picked = []
        }
    }

    private var summary: String? {
        var parts: [String] = []
        if !model.newPhotos.isEmpty { parts.append("\(DayEditing.count(model.newPhotos.count)) to add") }
        if !model.removedPhotoIDs.isEmpty { parts.append("\(DayEditing.count(model.removedPhotoIDs.count)) to delete") }
        return parts.isEmpty ? nil : parts.joined(separator: " and ") + " when you save."
    }
}

private struct NewPhotoTile: View {
    let photo: DayEditing.NewPhoto

    var body: some View {
        Color.clear
            .overlay {
                switch photo.preview {
                case .loading: Rectangle().fill(.quaternary).overlay { ProgressView() }
                case .ready(let image): Image(decorative: image, scale: 1).resizable().scaledToFill()
                case .unreadable: Rectangle().fill(.quaternary).overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
                }
            }
            .clipped()
            .overlay(alignment: .bottom) {
                Text(photo.hasFailed ? "Not saved" : "New")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
                    .background(photo.hasFailed ? AnyShapeStyle(.red) : AnyShapeStyle(.black.opacity(0.6)))
            }
    }
}

private extension View {
    func photoTile(label: String, removeLabel: String, remove: @escaping () -> Void) -> some View {
        aspectRatio(1, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 12))
            .accessibilityElement()
            .accessibilityLabel(label)
            .overlay(alignment: .topTrailing) {
                Button(removeLabel, systemImage: "xmark.circle.fill", action: remove)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.title2)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.6))
                    .padding(4)
            }
    }
}
