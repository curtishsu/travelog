import Foundation

struct Person: Codable, Identifiable, Hashable {
    let id: UUID
    var firstName: String
    var lastName: String?

    enum CodingKeys: String, CodingKey {
        case id
        case firstName = "first_name"
        case lastName = "last_name"
    }

    var fullName: String { [firstName, lastName].compactMap { $0?.nilIfBlank }.joined(separator: " ") }

    /// Such as "Ana B."
    var shortName: String {
        guard let initial = lastName?.first else { return firstName }
        return "\(firstName) \(initial.uppercased())."
    }
}

struct TripGroup: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var members: [Person]

    var memberSummary: String { members.map(\.shortName).joined(separator: ", ") }
}

/// Everyone the person has traveled with, and the groups they've made.
struct Companions: Codable, Equatable {
    private(set) var people: [Person] = []
    private(set) var groups: [TripGroup] = []

    init(people: [Person] = [], groups: [TripGroup] = []) {
        self.people = people
        self.groups = groups
        sort()
    }

    func person(_ id: UUID) -> Person? { people.first { $0.id == id } }
    func group(_ id: UUID) -> TripGroup? { groups.first { $0.id == id } }
    func groups(with person: Person) -> [TripGroup] { groups.filter { $0.members.contains { $0.id == person.id } } }

    /// Adds or renames someone, in their groups too.
    mutating func save(_ person: Person) {
        people.removeAll { $0.id == person.id }
        people.append(person)
        for group in groups.indices {
            for member in groups[group].members.indices where groups[group].members[member].id == person.id {
                groups[group].members[member] = person
            }
        }
        sort()
    }

    mutating func save(_ group: TripGroup) {
        groups.removeAll { $0.id == group.id }
        groups.append(group)
        // Saving a group can also add or rename its members.
        group.members.forEach { save($0) }
        sort()
    }

    mutating func removePerson(_ id: UUID) {
        people.removeAll { $0.id == id }
        for group in groups.indices { groups[group].members.removeAll { $0.id == id } }
    }

    mutating func removeGroup(_ id: UUID) { groups.removeAll { $0.id == id } }

    private mutating func sort() {
        people.sort {
            let first = $0.firstName.alphabeticalOrder($1.firstName)
            return first == .orderedSame ? ($0.lastName ?? "").isBefore($1.lastName ?? "") : first == .orderedAscending
        }
        groups.sort { $0.name.isBefore($1.name) }
    }
}
