import Foundation

// What the app sends to the web app. Anything left nil is left out, and the server keeps what it has.
// Leaving out companions matters most: sending an empty list would remove them.

struct TripCreate: Encodable, Equatable {
    var name: String
    var startDate: String
    var endDate: String
    var timezone: String
    var reflection: String?
    var links: [TripLink]
    var tripTypes: [String]
    var companionGroupIds: [String]?
    var companionPersonIds: [String]?
}

extension TripCreate {
    /// Names are unique, so the same name and dates mean the same trip.
    func matches(_ trip: Trip) -> Bool {
        trip.name.lowercased() == name.lowercased() && trip.startDate == startDate && trip.endDate == endDate
    }

    /// The details a partly created trip still needs, or nil if it has them all.
    func missing(from trip: Trip) -> TripUpdate? {
        var update = TripUpdate()
        if Set(tripTypes) != Set(trip.typeNames) { update.tripTypes = tripTypes }
        if links != trip.links { update.links = links }
        if let companionGroupIds, Set(companionGroupIds) != Set(trip.companionGroupIDs.map(\.apiValue)) {
            update.companionGroupIds = companionGroupIds
        }
        if let companionPersonIds, Set(companionPersonIds) != Set(trip.companionPersonIDs.map(\.apiValue)) {
            update.companionPersonIds = companionPersonIds
        }
        return update == TripUpdate() ? nil : update
    }
}

struct TripUpdate: Encodable, Equatable {
    var name: String?
    var startDate: String?
    var endDate: String?
    var reflection: String?
    var links: [TripLink]?
    var tripTypes: [String]?
    var isTripContentLocked: Bool?
    var isReflectionLocked: Bool?
    var companionGroupIds: [String]?
    var companionPersonIds: [String]?
}

struct DayUpdate: Encodable, Equatable {
    struct Paragraph: Encodable, Equatable {
        let id: String
        let text: String
        let isStory: Bool
    }

    var highlight: String?
    var paragraphs: [Paragraph]?
    var hashtags: [String]?
    var isFavorite: Bool?
    var isLocked: Bool?
    var locationsToAdd: [PlaceSuggestion]?
    var locationIdsToRemove: [String]?
}

/// A place from search, or one already used on the trip.
struct PlaceSuggestion: Codable, Hashable {
    let displayName: String
    let city: String?
    let region: String?
    let country: String?
    let lat: Double
    let lng: Double
}

struct OverlapWarning: Decodable, Equatable {
    struct Overlap: Decodable, Equatable { let name: String }
    let message: String
    let overlaps: [Overlap]
}

// MARK: Drafts

/// The limits the web app's server enforces.
enum Limits {
    static let name = 120, reflection = 7000, links = 20, linkLabel = 120, types = 10, tag = 50
    static let companionGroups = 50, companionPeople = 200, groupName = 16, personName = 40, groupMembers = 100
    static let days = 365, highlight = 240, paragraph = 7000, paragraphs = 300, hashtags = 30, placeName = 180

    /// Lowercase without a leading "#", or nil if nothing is left.
    static func tag(_ text: String) -> String? {
        var tag = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if tag.hasPrefix("#") { tag.removeFirst() }
        return tag.nilIfBlank?.lowercased()
    }
}

extension String {
    /// The server counts characters the way JavaScript does.
    func isLonger(than limit: Int) -> Bool { utf16.count > limit }
}

/// A trip's details while they're being edited.
struct TripDraft: Equatable {
    struct Link: Identifiable, Equatable {
        let id = UUID()
        var label = ""
        var url = ""

        var isBlank: Bool { label.nilIfBlank == nil && url.nilIfBlank == nil }

        /// Adds https:// when it's missing.
        var normalized: TripLink {
            let url = url.trimmingCharacters(in: .whitespacesAndNewlines)
            return TripLink(
                label: label.trimmingCharacters(in: .whitespacesAndNewlines),
                url: url.contains("://") || url.lowercased().hasPrefix("mailto:") ? url : "https://\(url)"
            )
        }

        var isValid: Bool {
            let link = normalized
            guard !link.label.isEmpty, !link.label.isLonger(than: Limits.linkLabel),
                  !link.url.contains(where: \.isWhitespace), let url = URL(string: link.url)
            else { return false }
            return url.scheme == "mailto" || url.host()?.isEmpty == false
        }
    }

    var name = ""
    var startDate: String
    var endDate: String
    var reflection = ""
    var types: [String] = []
    var links: [Link] = []
    var isContentLocked = false
    var isReflectionLocked = false
    var companionGroupIDs: [UUID] = []
    var companionPersonIDs: [UUID] = []

    init(today: String) {
        startDate = today
        endDate = today
    }

    init(_ trip: Trip) {
        name = trip.name
        startDate = trip.startDate
        endDate = trip.endDate
        reflection = trip.reflection ?? ""
        types = trip.typeNames
        links = trip.links.map { Link(label: $0.label, url: $0.url) }
        isContentLocked = trip.isContentLocked
        isReflectionLocked = trip.isReflectionLocked
        companionGroupIDs = trip.companionGroupIDs
        companionPersonIDs = trip.companionPersonIDs
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var savedLinks: [TripLink] { links.filter { !$0.isBlank }.map(\.normalized) }

    /// Why this can't be saved yet, in words for the person.
    var problem: String? {
        if trimmedName.isEmpty { return "Give the trip a name." }
        if trimmedName.isLonger(than: Limits.name) { return "The name can be up to \(Limits.name) characters." }
        let length = TripDates.length(from: startDate, to: endDate) ?? 0
        if length < 1 { return "The trip can't end before it starts." }
        if length > Limits.days { return "A trip can be up to \(Limits.days) days." }
        if reflection.isLonger(than: Limits.reflection) { return "The reflection can be up to \(Limits.reflection) characters." }
        if types.count > Limits.types { return "A trip can have up to \(Limits.types) types." }
        if types.contains(where: { $0.isLonger(than: Limits.tag) }) { return "A trip type can be up to \(Limits.tag) characters." }
        if companionGroupIDs.count > Limits.companionGroups || companionPersonIDs.count > Limits.companionPeople {
            return "A trip can have up to \(Limits.companionGroups) groups and \(Limits.companionPeople) people."
        }
        if savedLinks.count > Limits.links { return "A trip can have up to \(Limits.links) links." }
        if links.contains(where: { !$0.isBlank && !$0.isValid }) { return "Each link needs a name and a web address." }
        return nil
    }

    func creation(timeZone: TimeZone) -> TripCreate {
        TripCreate(
            name: trimmedName, startDate: startDate, endDate: endDate, timezone: timeZone.identifier,
            reflection: reflection.nilIfBlank == nil ? nil : reflection, links: savedLinks, tripTypes: types,
            companionGroupIds: companionGroupIDs.isEmpty ? nil : companionGroupIDs.map(\.apiValue),
            companionPersonIds: companionPersonIDs.isEmpty ? nil : companionPersonIDs.map(\.apiValue)
        )
    }

    /// Only what's different from the saved trip, or nil if nothing is.
    func changes(from trip: Trip) -> TripUpdate? {
        var update = TripUpdate()
        if trimmedName != trip.name { update.name = trimmedName }
        if startDate != trip.startDate || endDate != trip.endDate {
            update.startDate = startDate
            update.endDate = endDate
        }
        if types != trip.typeNames { update.tripTypes = types }
        if savedLinks != trip.links { update.links = savedLinks }
        if isContentLocked != trip.isContentLocked { update.isTripContentLocked = isContentLocked }
        if isReflectionLocked != trip.isReflectionLocked { update.isReflectionLocked = isReflectionLocked }
        if Set(companionGroupIDs) != Set(trip.companionGroupIDs) { update.companionGroupIds = companionGroupIDs.map(\.apiValue) }
        if Set(companionPersonIDs) != Set(trip.companionPersonIDs) { update.companionPersonIds = companionPersonIDs.map(\.apiValue) }
        if reflection != trip.reflection ?? "" {
            update.reflection = reflection
            // The server ignores an empty reflection when it's the only field, so the lock goes along unchanged.
            update.isReflectionLocked = isReflectionLocked
        }
        return update == TripUpdate() ? nil : update
    }
}

/// A day while it's being edited.
struct DayDraft: Equatable {
    struct Paragraph: Identifiable, Equatable {
        var id = UUID()
        var text = ""
        var isStory = false
    }

    struct NewPlace: Identifiable, Equatable {
        let id = UUID()
        let place: PlaceSuggestion
    }

    var highlight: String
    var paragraphs: [Paragraph]
    var hashtags: [String]
    var isFavorite: Bool
    var isLocked: Bool
    var newPlaces: [NewPlace] = []
    var removedPlaceIDs: Set<UUID> = []

    init(_ day: TripDay) {
        highlight = day.highlight ?? ""
        paragraphs = day.journal.map { Paragraph(id: UUID(uuidString: $0.id) ?? UUID(), text: $0.text, isStory: $0.isStory) }
        hashtags = day.hashtags.map(\.hashtag)
        isFavorite = day.isFavorite
        isLocked = day.isLocked
    }

    /// Blank lines typed inside a paragraph split it, the same as on the web.
    private var savedParagraphs: [Paragraph] {
        paragraphs.flatMap { paragraph in
            JournalParagraph.split(paragraph.text).enumerated().map { index, text in
                Paragraph(id: index == 0 ? paragraph.id : UUID(), text: text, isStory: paragraph.isStory)
            }
        }
    }

    var problem: String? {
        if highlight.isLonger(than: Limits.highlight) { return "The highlight can be up to \(Limits.highlight) characters." }
        let saved = savedParagraphs
        if saved.contains(where: { $0.text.isLonger(than: Limits.paragraph) }) { return "A paragraph can be up to \(Limits.paragraph) characters." }
        if saved.count > Limits.paragraphs { return "A day can have up to \(Limits.paragraphs) paragraphs." }
        if hashtags.count > Limits.hashtags { return "A day can have up to \(Limits.hashtags) hashtags." }
        if hashtags.contains(where: { $0.isLonger(than: Limits.tag) }) { return "A hashtag can be up to \(Limits.tag) characters." }
        return nil
    }

    /// These edits on top of a newer copy of the day. Anything that's saved already drops out, so
    /// saving again can't repeat it.
    func rebased(from old: TripDay, onto new: TripDay) -> DayDraft {
        let before = DayDraft(old)
        var draft = self
        let after = DayDraft(new)
        if highlight == before.highlight { draft.highlight = after.highlight }
        if savedParagraphs.map(\.text) == before.savedParagraphs.map(\.text), savedParagraphs.map(\.isStory) == before.savedParagraphs.map(\.isStory) {
            draft.paragraphs = after.paragraphs
        }
        if hashtags == before.hashtags { draft.hashtags = after.hashtags }
        if isFavorite == before.isFavorite { draft.isFavorite = after.isFavorite }
        if isLocked == before.isLocked { draft.isLocked = after.isLocked }
        var added = new.locations.filter { location in !old.locations.contains { $0.id == location.id } }
        draft.newPlaces = newPlaces.filter { new in
            guard let index = added.firstIndex(where: {
                $0.displayName == new.place.displayName && $0.city == new.place.city && $0.country == new.place.country
            }) else { return true }
            added.remove(at: index)
            return false
        }
        draft.removedPlaceIDs = removedPlaceIDs.intersection(new.locations.map(\.id))
        return draft
    }

    /// Only what's different from the saved day, or nil if nothing is.
    func changes(from day: TripDay) -> DayUpdate? {
        let original = DayDraft(day)
        var update = DayUpdate()
        if highlight != original.highlight { update.highlight = highlight }
        let saved = savedParagraphs
        let before = original.savedParagraphs
        if saved.map(\.text) != before.map(\.text) || saved.map(\.isStory) != before.map(\.isStory) {
            update.paragraphs = saved.map { .init(id: $0.id.apiValue, text: $0.text, isStory: $0.isStory) }
        }
        if hashtags != original.hashtags { update.hashtags = hashtags }
        if isFavorite != original.isFavorite { update.isFavorite = isFavorite }
        if isLocked != original.isLocked { update.isLocked = isLocked }
        if !newPlaces.isEmpty { update.locationsToAdd = newPlaces.map(\.place) }
        let removed = day.locations.map(\.id).filter(removedPlaceIDs.contains)
        if !removed.isEmpty { update.locationIdsToRemove = removed.map(\.apiValue) }
        return update == DayUpdate() ? nil : update
    }
}
