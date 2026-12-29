import SwiftUI

struct FilterEditor: View {
    let title: String
    /// On the globe, Favorites can't be combined with anything else, the same as on the web.
    var favoritesStandAlone = false
    @Binding var filter: TripFilter
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TripFilter

    init(title: String, favoritesStandAlone: Bool = false, filter: Binding<TripFilter>) {
        self.title = title
        self.favoritesStandAlone = favoritesStandAlone
        _filter = filter
        var draft = filter.wrappedValue
        if draft.clauses.isEmpty { draft.clauses = [TripFilterClause(kind: .dateRange)] }
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                ForEach($draft.clauses) { $clause in
                    Section {
                        Picker("Filter by", selection: kind(of: $clause)) {
                            ForEach(TripFilterKind.allCases) { Text($0.rawValue).tag($0) }
                        }
                        ClauseFields(clause: $clause)
                        if draft.clauses.count > 1 {
                            Button("Remove", role: .destructive) { draft.clauses.removeAll { $0.id == clause.id } }
                        }
                    }
                }
                Section {
                    Button("Add Another Filter", systemImage: "plus") { draft.clauses.append(TripFilterClause(kind: .dateRange)) }
                        .disabled(hasExclusiveClause)
                } footer: {
                    Text(hasExclusiveClause ? "Favorites can't be combined with other filters here." : "Trips have to match every filter.")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        filter = TripFilter(clauses: draft.clauses.filter(\.isActive))
                        dismiss()
                    }
                }
            }
        }
    }

    private var hasExclusiveClause: Bool {
        favoritesStandAlone && draft.clauses.contains { $0.kind == .favorites }
    }

    private func kind(of clause: Binding<TripFilterClause>) -> Binding<TripFilterKind> {
        Binding {
            clause.wrappedValue.kind
        } set: { kind in
            let new = TripFilterClause(kind: kind)
            if favoritesStandAlone, kind == .favorites {
                draft.clauses = [new]
            } else {
                clause.wrappedValue = new
            }
        }
    }
}

private struct ClauseFields: View {
    @Binding var clause: TripFilterClause
    @Environment(TripStore.self) private var store

    var body: some View {
        switch clause.kind {
        case .dateRange:
            Group {
                date("From", $clause.start)
                date("To", $clause.end)
            }
            .environment(\.calendar, TripDates.calendar)
            .environment(\.timeZone, TripDates.calendar.timeZone)
        case .tripType:
            choices("Types", store.knownTypes.sorted { $0.isBefore($1) }.map { ($0, $0.capitalized) }, $clause.types)
        case .tripGroup:
            choices("Groups", store.companions.groups.map { ($0.id, $0.name) }, $clause.groupIDs)
        case .tripPeople:
            choices("People", store.companions.people.map { ($0.id, $0.fullName) }, $clause.personIDs)
        case .favorites:
            Text("Trips with at least one favorite day.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func date(_ label: LocalizedStringKey, _ value: Binding<String?>) -> some View {
        Toggle(label, isOn: Binding {
            value.wrappedValue != nil
        } set: {
            value.wrappedValue = $0 ? TripDates.today() : nil
        })
        if let current = value.wrappedValue {
            DatePicker(label, selection: Binding {
                TripDates.date(current) ?? .now
            } set: {
                value.wrappedValue = TripDates.string($0)
            }, displayedComponents: .date)
            .labelsHidden()
        }
    }

    private func choices<ID: Hashable>(_ title: String, _ options: [(ID, String)], _ chosen: Binding<Set<ID>>) -> some View {
        NavigationLink {
            List {
                ForEach(options, id: \.0) { id, name in
                    ChoiceRow(title: name, isChosen: chosen.wrappedValue.contains(id)) {
                        if chosen.wrappedValue.remove(id) == nil { chosen.wrappedValue.insert(id) }
                    }
                }
            }
            .overlay { if options.isEmpty { ContentUnavailableView("Nothing to choose yet", systemImage: "line.3.horizontal.decrease") } }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        } label: {
            LabeledContent(title, value: summary(options, chosen.wrappedValue))
        }
    }

    private func summary<ID: Hashable>(_ options: [(ID, String)], _ chosen: Set<ID>) -> String {
        chosen.isEmpty ? "Any" : options.filter { chosen.contains($0.0) }.map(\.1).joined(separator: ", ")
    }
}

/// Shows that a filter is on. Tapping it clears the filter.
struct FilterChip: View {
    @Binding var filter: TripFilter

    var body: some View {
        if filter.isActive {
            Button { withAnimation { filter = TripFilter() } } label: {
                HStack(spacing: 6) {
                    Text("Filtered")
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear filter")
        }
    }
}
