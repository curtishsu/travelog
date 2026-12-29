import SwiftUI

/// Adds someone, or changes their name and groups.
struct PersonEditor: View {
    /// Nil when adding.
    private let person: Person?
    private let onCreate: (Person) -> Void

    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PersonDraft
    @State private var original: PersonDraft
    @State private var groupIDs: Set<UUID> = []
    @State private var originalGroupIDs: Set<UUID> = []
    @State private var isBusy = false
    @State private var isConfirmingDelete = false
    @State private var isConfirmingDiscard = false
    @State private var error: String?

    init(person: Person? = nil, name: String = "", onCreate: @escaping (Person) -> Void = { _ in }) {
        self.person = person
        self.onCreate = onCreate
        let draft = person.map { PersonDraft($0) } ?? PersonDraft(name: name)
        _draft = State(initialValue: draft)
        _original = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("First name", text: $draft.firstName).textContentType(.givenName)
                    TextField("Last name (optional)", text: $draft.lastName).textContentType(.familyName)
                } footer: {
                    if !draft.isBlank, let problem = draft.problem { Text(problem).foregroundStyle(.red) }
                }
                if person != nil {
                    if !store.companions.groups.isEmpty {
                        Section("Groups") {
                            ForEach(store.companions.groups) { group in
                                Toggle(group.name, isOn: Binding(
                                    get: { groupIDs.contains(group.id) },
                                    set: { if $0 { groupIDs.insert(group.id) } else { groupIDs.remove(group.id) } }
                                ))
                            }
                        }
                    }
                    Section { Button("Delete Person", role: .destructive) { isConfirmingDelete = true } }
                }
            }
            .disabled(isBusy)
            .navigationTitle(person == nil ? "New Person" : "Edit Person")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if isDirty { isConfirmingDiscard = true } else { dismiss() } }
                        .disabled(isBusy)
                        .confirmationDialog("Discard your changes?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                            Button("Discard Changes", role: .destructive) { dismiss() }
                            Button("Keep Editing", role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isBusy {
                        ProgressView()
                    } else {
                        Button(person == nil ? "Add" : "Save") { run(save) }
                            .disabled(draft.problem != nil || (person != nil && !isDirty))
                    }
                }
            }
        }
        .interactiveDismissDisabled(isDirty || isBusy)
        .onAppear {
            guard let person, originalGroupIDs.isEmpty, groupIDs.isEmpty else { return }
            originalGroupIDs = Set(store.companions.groups(with: person).map(\.id))
            groupIDs = originalGroupIDs
        }
        .confirmationDialog("Delete \(person?.fullName ?? "this person")?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete Person", role: .destructive) { run { if let person { try await store.deletePerson(person.id) } } }
        } message: {
            Text("This removes them from every group and trip. It can't be undone.")
        }
        .errorAlert("Something went wrong", message: $error)
    }

    private var isDirty: Bool { draft != original || groupIDs != originalGroupIDs }

    private func save() async throws {
        guard let person else {
            onCreate(try await store.createPerson(draft.creation))
            return
        }
        // Compared with what's saved now, so trying again after a failure only sends the rest.
        let current = store.companions.person(person.id) ?? person
        if let changes = draft.changes(from: current) { try await store.updatePerson(person.id, changes) }
        for group in store.companions.groups {
            var members = group.members.map(\.id)
            let isMember = members.contains(person.id)
            guard isMember != groupIDs.contains(group.id), groupIDs.contains(group.id) != originalGroupIDs.contains(group.id) else { continue }
            if isMember { members.removeAll { $0 == person.id } } else { members.append(person.id) }
            try await store.updateGroup(group.id, GroupInput(members: members.map { .init(id: $0.apiValue) }))
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                try await action()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
