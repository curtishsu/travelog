import Foundation

enum TripFilterKind: String, CaseIterable, Identifiable {
    case dateRange = "Dates"
    case tripType = "Trip Types"
    case tripGroup = "Groups"
    case tripPeople = "People"
    case favorites = "Favorites"
    var id: Self { self }
}

/// One condition. The rules match the web app's src/features/trips/filtering.ts.
struct TripFilterClause: Identifiable, Hashable {
    let id = UUID()
    var kind: TripFilterKind
    var start: String?
    var end: String?
    var types: Set<String> = []
    var groupIDs: Set<UUID> = []
    var personIDs: Set<UUID> = []

    /// A condition with nothing chosen yet doesn't filter anything.
    var isActive: Bool {
        switch kind {
        case .dateRange: start != nil || end != nil
        case .tripType: !types.isEmpty
        case .tripGroup: !groupIDs.isEmpty
        case .tripPeople: !personIDs.isEmpty
        case .favorites: true
        }
    }

    fileprivate func matches(_ trip: Trip, membersByGroup: [UUID: [UUID]]) -> Bool {
        guard isActive else { return true }
        switch kind {
        case .dateRange:
            // Any overlap counts.
            return (end.map { trip.startDate <= $0 } ?? true) && (start.map { trip.endDate >= $0 } ?? true)
        case .tripType:
            return !Set(types.map(Self.normalized)).isDisjoint(with: trip.typeNames.map(Self.normalized))
        case .tripGroup:
            return !groupIDs.isDisjoint(with: trip.companionGroupIDs)
        case .tripPeople:
            let viaGroups = trip.companionGroupIDs.flatMap { membersByGroup[$0] ?? [] }
            return !personIDs.isDisjoint(with: trip.companionPersonIDs + viaGroups)
        case .favorites:
            return trip.days.contains(where: \.isFavorite)
        }
    }

    private static func normalized(_ type: String) -> String {
        type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

struct TripFilter: Hashable {
    /// A trip has to match all of them.
    var clauses: [TripFilterClause] = []

    var isActive: Bool { clauses.contains(where: \.isActive) }

    func apply(to trips: [Trip], companions: Companions) -> [Trip] {
        guard isActive else { return trips }
        let members = Dictionary(companions.groups.map { ($0.id, $0.members.map(\.id)) }, uniquingKeysWith: { first, _ in first })
        return trips.filter { trip in clauses.allSatisfy { $0.matches(trip, membersByGroup: members) } }
    }

    /// For the globe and timeline, where filtering by favorites also leaves out the other days.
    func applyToDays(of trips: [Trip], companions: Companions) -> [Trip] {
        let matching = apply(to: trips, companions: companions)
        guard clauses.contains(where: { $0.kind == .favorites }) else { return matching }
        return matching.map { trip in
            var trip = trip
            trip.days.removeAll { !$0.isFavorite }
            return trip
        }
    }
}
