import SwiftUI

struct GroupEditor: View {
    /// Nil when creating.
    private let group: TripGroup?
    private let onCreate: (TripGroup) -> Void

    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: GroupDraft
    @State private var original: GroupDraft
    @State private var isBusy = false
    @State private var isConfirmingDelete = false
    @State private var isConfirmingDiscard = false
    @State private var error: String?
    @FocusState private var focusedMember: UUID?

    init(group: TripGroup? = nil, name: String = "", onCreate: @escaping (TripGroup) -> Void = { _ in }) {
        self.group = group
        self.onCreate = onCreate
        var draft = GroupDraft(group)
        if group == nil { draft.name = name }
        _draft = State(initialValue: draft)
        _original = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Group name", text: $draft.name)
                } footer: {
                    if draft != original, let problem = draft.problem {
                        Text(problem).foregroundStyle(.red)
                    } else {
                        Text("Up to \(Limits.groupName) characters.")
                    }
                }
                Section {
                    ForEach($draft.members) { $member in
                        HStack {
                            VStack {
                                TextField("First name", text: $member.name.firstName)
                                    .focused($focusedMember, equals: member.id)
                                Divider()
                                TextField("Last name (optional)", text: $member.name.lastName)
                            }
                            Button("Remove \(member.name.first)", systemImage: "xmark.circle.fill") {
                                draft.members.removeAll { $0.id == member.id }
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                        }
                    }
                    Button("Add Someone New", systemImage: "plus") {
                        let member = GroupDraft.Member()
                        draft.members.append(member)
                        focusedMember = member.id
                    }
                    if !otherPeople.isEmpty {
                        Menu {
                            ForEach(otherPeople) { person in
                                Button(person.fullName) { draft.members.append(.init(person: person, name: PersonDraft(person))) }
                            }
                        } label: {
                            Label("Add Someone You Know", systemImage: "person.badge.plus")
                        }
                    }
                } header: {
                    Text("Members")
                } footer: {
                    if group != nil { Text("Changes also apply to past trips with this group. Renaming someone renames them everywhere.") }
                }
                if group != nil {
                    Section { Button("Delete Group", role: .destructive) { isConfirmingDelete = true } }
                }
            }
            .disabled(isBusy)
            .navigationTitle(group == nil ? "New Group" : "Edit Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if draft != original { isConfirmingDiscard = true } else { dismiss() } }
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
                        Button(group == nil ? "Create" : "Save") { run(save) }
                            .disabled(draft.problem != nil || (group != nil && draft == original))
                    }
                }
            }
        }
        .interactiveDismissDisabled(draft != original || isBusy)
        .confirmationDialog("Delete “\(group?.name ?? "")”?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete Group", role: .destructive) { run { if let group { try await store.deleteGroup(group.id) } } }
        } message: {
            Text("This removes the group from every trip. The people in it stay. It can't be undone.")
        }
        .errorAlert("Something went wrong", message: $error)
    }

    private var otherPeople: [Person] {
        let members = Set(draft.members.compactMap(\.person?.id))
        return store.companions.people.filter { !members.contains($0.id) }
    }

    private func save() async throws {
        if let group {
            if let changes = draft.changes(from: group) { try await store.updateGroup(group.id, changes) }
        } else {
            onCreate(try await store.createGroup(draft.creation))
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
