import SwiftUI

/// Every group and person, from Settings.
struct TripGroupsView: View {
    private enum Editing: Identifiable {
        case newGroup, group(TripGroup), newPerson, person(Person)

        var id: String {
            switch self {
            case .newGroup: "new-group"
            case .group(let group): group.id.uuidString
            case .newPerson: "new-person"
            case .person(let person): person.id.uuidString
            }
        }
    }

    @Environment(TripStore.self) private var store
    @State private var editing: Editing?

    var body: some View {
        List {
            if let error = store.companionsError {
                Label("Couldn't refresh. \(error)", systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Groups") {
                ForEach(store.companions.groups) { group in
                    row(group.name, detail: group.memberSummary) { editing = .group(group) }
                }
                EditingButton { editing = .newGroup } label: { Label("New Group", systemImage: "plus") }
            }
            Section("People") {
                ForEach(store.companions.people) { person in
                    row(person.fullName, detail: store.companions.groups(with: person).map(\.name).joined(separator: ", ")) {
                        editing = .person(person)
                    }
                }
                EditingButton { editing = .newPerson } label: { Label("New Person", systemImage: "plus") }
            }
        }
        .navigationTitle("Trip Groups")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.refreshCompanions() }
        .sheet(item: $editing) { item in
            switch item {
            case .newGroup: GroupEditor()
            case .group(let group): GroupEditor(group: group)
            case .newPerson: PersonEditor()
            case .person(let person): PersonEditor(person: person)
            }
        }
    }

    private func row(_ title: String, detail: String, action: @escaping () -> Void) -> some View {
        EditingButton(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Edits \(title)")
    }
}
