import SwiftUI

/// The people and groups on a trip, inside the trip editor's form.
struct CompanionsSection: View {
    @Binding var groupIDs: [UUID]
    @Binding var personIDs: [UUID]
    @Environment(TripStore.self) private var store

    var body: some View {
        Section("Who came along") {
            ForEach(groupIDs, id: \.self) { id in
                row(store.companions.group(id)?.name ?? "Unknown group", systemImage: "person.2") { groupIDs.removeAll { $0 == id } }
            }
            ForEach(personIDs, id: \.self) { id in
                row(store.companions.person(id)?.fullName ?? "Unknown", systemImage: "person") { personIDs.removeAll { $0 == id } }
            }
            NavigationLink {
                CompanionPicker(groupIDs: $groupIDs, personIDs: $personIDs)
            } label: {
                Label("Add People or Groups", systemImage: "plus").foregroundStyle(.tint)
            }
        }
    }

    private func row(_ name: String, systemImage: String, remove: @escaping () -> Void) -> some View {
        HStack {
            Label(name, systemImage: systemImage)
            Spacer()
            Button("Remove \(name)", systemImage: "xmark.circle.fill", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
    }
}

private struct CompanionPicker: View {
    private enum Creating: String, Identifiable {
        case person, group
        var id: Self { self }
    }

    @Binding var groupIDs: [UUID]
    @Binding var personIDs: [UUID]
    @Environment(TripStore.self) private var store
    @State private var search = ""
    @State private var creating: Creating?

    var body: some View {
        let groups = store.companions.groups.filter { matches($0.name) }
        let people = store.companions.people.filter { matches($0.fullName) }
        List {
            if !groups.isEmpty {
                Section("Groups") {
                    ForEach(groups) { group in
                        ChoiceRow(title: group.name, detail: group.memberSummary, isChosen: groupIDs.contains(group.id)) {
                            toggle(group.id, in: $groupIDs)
                        }
                    }
                }
            }
            if !people.isEmpty {
                Section("People") {
                    ForEach(people) { person in
                        ChoiceRow(title: person.fullName, isChosen: personIDs.contains(person.id)) {
                            toggle(person.id, in: $personIDs)
                        }
                    }
                }
            }
            Section {
                Button(query.map { "Add “\($0)”" } ?? "New Person", systemImage: "person.badge.plus") { creating = .person }
                Button("New Group", systemImage: "person.2.badge.plus") { creating = .group }
            } footer: {
                if let error = store.companionsError { Text("Couldn't refresh this list. \(error)") }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "People and groups")
        .navigationTitle("Who Came Along")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $creating) { kind in
            switch kind {
            case .person:
                PersonEditor(name: query ?? "") { person in
                    if !personIDs.contains(person.id) { personIDs.append(person.id) }
                    search = ""
                }
            case .group:
                GroupEditor(name: query ?? "") { group in
                    if !groupIDs.contains(group.id) { groupIDs.append(group.id) }
                    search = ""
                }
            }
        }
    }

    private var query: String? { search.nilIfBlank?.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func matches(_ name: String) -> Bool { query.map(name.localizedStandardContains) ?? true }

    private func toggle(_ id: UUID, in ids: Binding<[UUID]>) {
        if ids.wrappedValue.contains(id) { ids.wrappedValue.removeAll { $0 == id } } else { ids.wrappedValue.append(id) }
    }
}

/// A row with a checkmark when it's chosen.
struct ChoiceRow: View {
    let title: String
    var detail = ""
    let isChosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.primary)
                    if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer()
                if isChosen { Image(systemName: "checkmark").fontWeight(.semibold) }
            }
            .contentShape(.rect)
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
