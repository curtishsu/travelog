import Foundation

// What the app sends to change people and groups. Fields left nil stay as they are.

struct PersonInput: Encodable, Equatable {
    var firstName: String
    /// Left out for no last name. The server refuses null, and reads "" as removing it.
    var lastName: String?
}

struct GroupInput: Encodable, Equatable {
    struct Member: Encodable, Equatable {
        /// Nil for someone new.
        var id: String?
        var firstName: String?
        var lastName: String?
    }

    var name: String?
    /// The full list. Anyone missing from it leaves the group.
    var members: [Member]?
}

/// Someone's name while it's being edited.
struct PersonDraft: Equatable {
    var firstName = ""
    var lastName = ""

    init(_ person: Person) {
        firstName = person.firstName
        lastName = person.lastName ?? ""
    }

    /// Splits "Ana de Leon" after the first word.
    init(name: String = "") {
        let words = name.split(whereSeparator: \.isWhitespace)
        firstName = words.first.map(String.init) ?? ""
        lastName = words.dropFirst().joined(separator: " ")
    }

    var first: String { firstName.trimmingCharacters(in: .whitespacesAndNewlines) }
    var last: String { lastName.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isBlank: Bool { first.isEmpty && last.isEmpty }

    var problem: String? {
        if first.isEmpty { return "A first name is required." }
        if first.isLonger(than: Limits.personName) || last.isLonger(than: Limits.personName) {
            return "Names can be up to \(Limits.personName) characters."
        }
        return nil
    }

    var creation: PersonInput { PersonInput(firstName: first, lastName: last.isEmpty ? nil : last) }

    func changes(from person: Person) -> PersonInput? {
        first == person.firstName && last == person.lastName ?? "" ? nil : PersonInput(firstName: first, lastName: last)
    }
}

struct GroupDraft: Equatable {
    struct Member: Identifiable, Equatable {
        let id = UUID()
        /// Nil for someone new.
        var person: Person?
        var name = PersonDraft()
    }

    var name = ""
    var members: [Member] = []

    init(_ group: TripGroup? = nil) {
        name = group?.name ?? ""
        members = (group?.members ?? []).map { Member(person: $0, name: PersonDraft($0)) }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Empty rows for new people don't count.
    private var savedMembers: [Member] { members.filter { $0.person != nil || !$0.name.isBlank } }

    var problem: String? {
        if trimmedName.isEmpty { return "Give the group a name." }
        if trimmedName.isLonger(than: Limits.groupName) { return "A group name can be up to \(Limits.groupName) characters." }
        if savedMembers.count > Limits.groupMembers { return "A group can have up to \(Limits.groupMembers) people." }
        return savedMembers.lazy.compactMap(\.name.problem).first
    }

    var creation: GroupInput { GroupInput(name: trimmedName, members: savedMembers.map(Self.input)) }

    /// Only what's different, or nil if nothing is.
    func changes(from group: TripGroup) -> GroupInput? {
        var input = GroupInput()
        if trimmedName != group.name { input.name = trimmedName }
        let members = savedMembers.map(Self.input)
        if members != group.members.map({ GroupInput.Member(id: $0.id.apiValue) }) { input.members = members }
        return input == GroupInput() ? nil : input
    }

    private static func input(_ member: Member) -> GroupInput.Member {
        guard let person = member.person else {
            return .init(firstName: member.name.first, lastName: member.name.last.isEmpty ? nil : member.name.last)
        }
        let changes = member.name.changes(from: person)
        return .init(id: person.id.apiValue, firstName: changes?.firstName, lastName: changes?.lastName)
    }
}
