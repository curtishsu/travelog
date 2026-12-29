import Observation
import SwiftUI

/// Adds several past trips at once. Remembers how far each one got, so trying again never adds a trip twice.
@MainActor
@Observable
final class QuickAdd {
    enum Status: Equatable {
        case editing
        case saving(Double)
        case saved
        case failed(String)
    }

    struct Entry: Identifiable {
        var trip: QuickTrip
        var status: Status = .editing
        /// Set once the trip exists on the server.
        var tripID: UUID?
        var id: UUID { trip.id }
        var isSaved: Bool { status == .saved }
        /// The trip exists, so its name, dates and types can't change here anymore.
        var isLocked: Bool { tripID != nil }
    }

    var entries: [Entry] = [Entry(trip: QuickAdd.blankTrip())]
    private(set) var isSaving = false

    static func blankTrip() -> QuickTrip { QuickTrip(month: String(TripDates.today().prefix(7))) }

    private var unsaved: [Entry] { entries.filter { !$0.isSaved } }
    var hasUnsavedWork: Bool { unsaved.contains { !$0.trip.isBlank } }
    var savedCount: Int { entries.count(where: \.isSaved) }

    func problem(with entry: Entry, trips: [Trip]) -> String? {
        guard !entry.isLocked else { return nil }
        return entry.trip.problem(takenNames: names(trips: trips, except: entry.id))
    }

    /// Every trip that's been started has to be complete. Blank ones are skipped.
    func canSave(trips: [Trip]) -> Bool {
        let started = unsaved.filter { !$0.trip.isBlank }
        return !isSaving && !started.isEmpty && started.allSatisfy { problem(with: $0, trips: trips) == nil }
    }

    func add() { entries.append(Entry(trip: Self.blankTrip())) }
    func remove(_ id: UUID) { entries.removeAll { $0.id == id } }

    func duplicate(_ id: UUID, trips: [Trip]) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let source = entries[index].trip
        var copy = QuickTrip(month: source.month)
        copy.name = QuickTrip.copyName(of: source.name, takenNames: names(trips: trips))
        copy.days = source.days
        copy.places = source.places
        copy.hashtags = source.hashtags
        copy.types = source.types
        entries.insert(Entry(trip: copy), at: index + 1)
    }

    /// Saves one trip after another. A failure doesn't stop the rest.
    func save(to store: TripStore) async {
        guard canSave(trips: store.tripsWithTakenNames) else { return }
        isSaving = true
        defer { isSaving = false }
        for entry in unsaved where !entry.trip.isBlank {
            update(entry.id) { $0.status = .saving(0) }
            do {
                let id: UUID
                if let created = entry.tripID { id = created } else { id = try await store.createPastTrip(entry.trip) }
                update(entry.id) { $0.tripID = id }
                try await store.fillPastTrip(id, from: entry.trip) { fraction in
                    update(entry.id) { $0.status = .saving(fraction) }
                }
                update(entry.id) { $0.status = .saved }
            } catch {
                update(entry.id) { $0.status = .failed(error.localizedDescription) }
            }
        }
        // A trip that was added but not filled in should still show up in the Journal.
        if entries.contains(where: { $0.isLocked && !$0.isSaved }) { await store.load() }
    }

    private func update(_ id: UUID, _ change: (inout Entry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[index])
    }

    /// Lowercase names already used. Trips created here are in both lists, and count only once.
    private func names(trips: [Trip], except id: UUID? = nil) -> Set<String> {
        let created = Set(entries.compactMap(\.tripID))
        return Set(
            trips.filter { !created.contains($0.id) }.map { $0.name.lowercased() }
                + entries.filter { $0.id != id }.map { $0.trip.trimmedName.lowercased() }.filter { !$0.isEmpty }
        )
    }
}

struct QuickAddView: View {
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var model = QuickAdd()
    @State private var isConfirmingDiscard = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($model.entries) { $entry in
                        if entry.isSaved {
                            Label(entry.trip.trimmedName, systemImage: "checkmark.circle.fill")
                                .accessibilityLabel("\(entry.trip.trimmedName), added")
                        } else {
                            NavigationLink {
                                QuickTripForm(entry: $entry)
                            } label: {
                                EntryRow(entry: entry, problem: model.problem(with: entry, trips: store.tripsWithTakenNames))
                            }
                            .swipeActions {
                                Button("Remove", role: .destructive) { model.remove(entry.id) }
                                Button("Duplicate") { model.duplicate(entry.id, trips: store.tripsWithTakenNames) }
                            }
                            .contextMenu {
                                Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicate(entry.id, trips: store.tripsWithTakenNames) }
                                Button("Remove", systemImage: "trash", role: .destructive) { model.remove(entry.id) }
                            }
                        }
                    }
                    Button("Add Another Trip", systemImage: "plus") { model.add() }
                } footer: {
                    Text("Add the basics now, and fill in the days later. Places are spread over the days in order.")
                }
                .disabled(model.isSaving)
            }
            .navigationTitle("Add Past Trips")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.hasUnsavedWork || model.savedCount == 0 ? "Cancel" : "Done") {
                        if model.hasUnsavedWork { isConfirmingDiscard = true } else { dismiss() }
                    }
                    .disabled(model.isSaving)
                    .confirmationDialog("Discard the trips that aren't saved?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                        Button("Discard Trips", role: .destructive) { dismiss() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.isSaving {
                        ProgressView()
                    } else {
                        Button("Save", action: save).disabled(!model.canSave(trips: store.tripsWithTakenNames))
                    }
                }
            }
        }
        .interactiveDismissDisabled(model.hasUnsavedWork || model.isSaving)
    }

    private func save() {
        Task {
            await model.save(to: store)
            if !model.hasUnsavedWork { dismiss() }
        }
    }
}

private struct EntryRow: View {
    let entry: QuickAdd.Entry
    let problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.trip.trimmedName.isEmpty ? "Untitled trip" : entry.trip.trimmedName)
                .foregroundStyle(entry.trip.trimmedName.isEmpty ? .secondary : .primary)
            switch entry.status {
            case .saving(let fraction):
                ProgressView(value: fraction)
            case .failed(let message):
                Text(message).font(.subheadline).foregroundStyle(.red)
                if entry.isLocked { Text("The trip was added. Save again to add the rest.").font(.subheadline).foregroundStyle(.secondary) }
            case .editing, .saved:
                if !entry.trip.isBlank, let problem {
                    Text(problem).font(.subheadline).foregroundStyle(.red)
                } else if let days = entry.trip.days {
                    Text("\(TripDates.month(entry.trip.month)) · \(days) day\(days == 1 ? "" : "s")")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct QuickTripForm: View {
    @Binding var entry: QuickAdd.Entry
    @Environment(TripStore.self) private var store
    @State private var pendingHashtag = ""
    @State private var pendingType = ""

    var body: some View {
        Form {
            Section {
                TextField("Trip name", text: $entry.trip.name)
                Picker("Month", selection: month) {
                    ForEach(Array(TripDates.calendar.monthSymbols.enumerated()), id: \.offset) { Text($1).tag($0 + 1) }
                }
                Picker("Year", selection: year) {
                    ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                }
                LabeledContent("Days") {
                    TextField("Such as 7", value: $entry.trip.days, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                Text("The trip starts on the 1st of the month. You can change the dates later.")
            }
            .disabled(entry.isLocked)

            Section("Places") {
                ForEach(entry.trip.places, id: \.self) { place in
                    HStack {
                        Label(place.displayName, systemImage: "mappin")
                        Spacer()
                        Button("Remove \(place.displayName)", systemImage: "xmark.circle.fill") {
                            entry.trip.places.removeAll { $0 == place }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                    }
                }
                NavigationLink {
                    PlacePicker(usedOnTrip: []) { place in
                        if !entry.trip.places.contains(place) { entry.trip.places.append(place) }
                    }
                } label: {
                    Label("Add Place", systemImage: "plus").foregroundStyle(.tint)
                }
            }
            // Part of these may be saved already, and changing the list would move places to other days.
            .disabled(entry.isLocked)
            Section("Hashtags for every day") {
                TagEditor(prompt: "Add a hashtag", prefix: "#", tags: $entry.trip.hashtags, pending: $pendingHashtag, suggestions: store.knownHashtags)
            }
            .disabled(entry.isLocked)
            Section("Trip types") {
                TagEditor(prompt: "Add a type, such as hiking", tags: $entry.trip.types, pending: $pendingType, suggestions: store.knownTypes)
            }
            .disabled(entry.isLocked)
        }
        .navigationTitle(entry.trip.trimmedName.isEmpty ? "New Trip" : entry.trip.trimmedName)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            TagEditor.add(&pendingHashtag, to: &entry.trip.hashtags)
            TagEditor.add(&pendingType, to: &entry.trip.types)
        }
    }

    private var years: [Int] {
        let current = Int(TripDates.today().prefix(4)) ?? 2026
        return Array((1900...current + 1).reversed())
    }

    private var year: Binding<Int> {
        Binding { Int(entry.trip.month.prefix(4)) ?? 2026 } set: {
            entry.trip.month = String(format: "%04d", $0) + entry.trip.month.dropFirst(4)
        }
    }

    private var month: Binding<Int> {
        Binding { Int(entry.trip.month.suffix(2)) ?? 1 } set: {
            entry.trip.month = entry.trip.month.prefix(5) + String(format: "%02d", $0)
        }
    }
}
