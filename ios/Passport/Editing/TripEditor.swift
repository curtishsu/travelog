import SwiftUI

/// Creates a trip, or edits the details of one. Days are edited separately.
struct TripEditor: View {
    /// Called with the new trip's id.
    private let onCreate: (UUID) -> Void

    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// The trip as it was when editing began, or nil when creating. A refresh doesn't change it.
    @State private var trip: Trip?
    @State private var draft: TripDraft
    @State private var original: TripDraft
    @State private var pendingType = ""
    @State private var isSaving = false
    @State private var isConfirmingDiscard = false
    @State private var error: String?
    @State private var overlapWarning: String?

    init(trip: Trip? = nil, onCreate: @escaping (UUID) -> Void = { _ in }) {
        _trip = State(initialValue: trip)
        self.onCreate = onCreate
        let draft = trip.map(TripDraft.init) ?? TripDraft(today: TripDates.today())
        _draft = State(initialValue: draft)
        _original = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $draft.name).font(.headline)
                    DatePicker("Starts", selection: startDate, displayedComponents: .date)
                    DatePicker("Ends", selection: endDate, displayedComponents: .date)
                } footer: {
                    if let problem = draft.problem, isDirty { Text(problem).foregroundStyle(.red) }
                }
                .environment(\.calendar, TripDates.calendar)
                .environment(\.timeZone, TripDates.calendar.timeZone)

                Section("Trip types") {
                    TagEditor(prompt: "Add a type, such as hiking", tags: $draft.types, pending: $pendingType, suggestions: store.knownTypes)
                }

                CompanionsSection(groupIDs: $draft.companionGroupIDs, personIDs: $draft.companionPersonIDs)

                Section("Links") {
                    ForEach($draft.links) { $link in
                        VStack {
                            TextField("Name", text: $link.label)
                            Divider()
                            TextField("Web address", text: $link.url)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    }
                    .onDelete { draft.links.remove(atOffsets: $0) }
                    Button("Add Link", systemImage: "plus") { draft.links.append(.init()) }
                        .disabled(draft.links.count >= Limits.links)
                }

                Section("Reflection") {
                    TextField("What did this trip mean to you?", text: $draft.reflection, axis: .vertical)
                        .lineLimit(4...)
                }

                // The server only accepts these for a trip that already exists.
                if trip != nil {
                    Section {
                        Toggle("Lock Whole Trip", systemImage: "lock", isOn: $draft.isContentLocked)
                        Toggle("Lock Reflection", systemImage: "text.quote", isOn: $draft.isReflectionLocked)
                            .disabled(draft.isContentLocked)
                    } footer: {
                        Text("Locked parts are hidden while Guest Mode is on. Locking the whole trip also hides its reflection.")
                    }
                }
            }
            .navigationTitle(trip == nil ? "New Trip" : "Edit Trip")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isSaving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if isDirty { isConfirmingDiscard = true } else { dismiss() } }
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
                        Button(trip == nil ? "Create" : "Save", action: save).disabled(!isDirty || draft.problem != nil)
                    }
                }
            }
        }
        .interactiveDismissDisabled(isDirty || isSaving)
        .errorAlert("Couldn't save", message: $error)
        .alert("Saved, but check the dates", isPresented: Binding(get: { overlapWarning != nil }, set: { _ in })) {
            Button("OK") { dismiss() }
        } message: {
            Text(overlapWarning ?? "")
        }
    }

    private var isDirty: Bool { draft != original || pendingType.nilIfBlank != nil }

    /// Choosing a start after the end moves the end along, and the other way around.
    private var startDate: Binding<Date> {
        Binding { TripDates.date(draft.startDate) ?? .now } set: {
            draft.startDate = TripDates.string($0)
            draft.endDate = max(draft.startDate, draft.endDate)
        }
    }

    private var endDate: Binding<Date> {
        Binding { TripDates.date(draft.endDate) ?? .now } set: {
            draft.endDate = TripDates.string($0)
            draft.startDate = min(draft.startDate, draft.endDate)
        }
    }

    private func save() {
        TagEditor.add(&pendingType, to: &draft.types)
        guard !isSaving, draft.problem == nil else { return }
        isSaving = true
        Task {
            do {
                if let trip {
                    if let update = draft.changes(from: trip) { overlapWarning = try await store.updateTrip(trip.id, update) }
                } else {
                    let created = try await store.createTrip(draft)
                    overlapWarning = created.warning
                    onCreate(created.id)
                }
                // Stays busy while the warning shows, so the same trip can't be created twice.
                if overlapWarning == nil { dismiss() }
            } catch {
                self.error = error.localizedDescription
                isSaving = false
            }
        }
    }
}
