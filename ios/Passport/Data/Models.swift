import Foundation

struct Trip: Codable, Identifiable, Hashable {
    let id: UUID
    let name: String
    /// Calendar dates such as "2026-05-01". They stay strings so a time zone can't shift the day.
    let startDate: String
    let endDate: String
    let timezone: String?
    var reflection: String?
    let isContentLocked: Bool
    let isReflectionLocked: Bool
    var types: [TripType]
    var links: [TripLink]
    var days: [TripDay]
    /// Missing in trips saved by an older version of the app.
    private var companionGroups: [CompanionGroupRow]?
    private var companionPeople: [CompanionPersonRow]?

    enum CodingKeys: String, CodingKey {
        case id, name, timezone, reflection
        case startDate = "start_date"
        case endDate = "end_date"
        case isContentLocked = "is_trip_content_locked"
        case isReflectionLocked = "is_reflection_locked"
        case types = "trip_types"
        case links = "trip_links"
        case days = "trip_days"
        case companionGroups = "trip_companion_groups"
        case companionPeople = "trip_companion_people"
    }

    var typeNames: [String] { types.map(\.type) }

    var companionGroupIDs: [UUID] {
        get { (companionGroups ?? []).map(\.id) }
        set { companionGroups = newValue.map(CompanionGroupRow.init(id:)) }
    }

    var companionPersonIDs: [UUID] {
        get { (companionPeople ?? []).map(\.id) }
        set { companionPeople = newValue.map(CompanionPersonRow.init(id:)) }
    }

    /// The trip without anything locked. Screens only ever get this version in Guest Mode, so
    /// search, stats, the globe and the timeline can't show what's missing here.
    var maskedForGuests: Trip {
        var trip = self
        if isContentLocked || isReflectionLocked { trip.reflection = nil }
        if isContentLocked {
            trip.types = []
            trip.links = []
            trip.companionGroups = []
            trip.companionPeople = []
        }
        trip.days = days.map { isContentLocked || $0.isLocked ? $0.masked : $0 }
        return trip
    }

    /// The id is enough, and hashing every day and photo is slow.
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

private struct CompanionGroupRow: Codable, Hashable {
    let id: UUID
    enum CodingKeys: String, CodingKey { case id = "trip_group_id" }
}

private struct CompanionPersonRow: Codable, Hashable {
    let id: UUID
    enum CodingKeys: String, CodingKey { case id = "person_id" }
}

struct TripType: Codable, Hashable {
    let type: String
}

struct TripLink: Codable, Hashable {
    let label: String
    let url: String
}

struct TripDay: Codable, Identifiable, Hashable {
    let id: UUID
    let dayIndex: Int
    let date: String
    var highlight: String?
    var journalEntry: String?
    var isFavorite: Bool
    let isLocked: Bool
    var locations: [TripLocation]
    var photos: [TripPhoto]
    var hashtags: [TripHashtag]
    var paragraphs: [TripParagraph]

    enum CodingKeys: String, CodingKey {
        case id, date, highlight, photos
        case dayIndex = "day_index"
        case journalEntry = "journal_entry"
        case isFavorite = "is_favorite"
        case isLocked = "is_locked"
        case locations = "trip_locations"
        case hashtags = "trip_day_hashtags"
        case paragraphs = "trip_day_paragraphs"
    }

    /// Only the date and number, for Guest Mode.
    fileprivate var masked: TripDay {
        var day = self
        day.highlight = nil
        day.journalEntry = nil
        day.isFavorite = false
        day.locations = []
        day.photos = []
        day.hashtags = []
        day.paragraphs = []
        return day
    }

    /// The journal in order. Older entries have no saved paragraphs, only one long text.
    var journal: [JournalParagraph] {
        guard paragraphs.isEmpty else {
            return paragraphs.sorted { $0.position < $1.position }.map {
                JournalParagraph(id: $0.id.uuidString, savedText: $0.text, isStory: $0.isStory)
            }
        }
        return JournalParagraph.split(journalEntry ?? "").enumerated().map { index, text in
            JournalParagraph(id: "\(id)-\(index)", savedText: text, isStory: false)
        }
    }
}

/// One paragraph as it's shown. Stories are the ones featured at the top of a trip.
struct JournalParagraph: Identifiable, Hashable {
    /// Stories used to be marked with this at the start of the text, which isn't part of the text.
    private static let storyMarker = #"^\s*(/story\b[ .]*|\[story\]\s+)"#

    let id: String
    let text: String
    let isStory: Bool

    init(id: String, savedText: String, isStory: Bool) {
        let unmarked = savedText.replacingOccurrences(
            of: Self.storyMarker, with: "", options: [.regularExpression, .caseInsensitive]
        )
        self.id = id
        self.isStory = isStory || unmarked != savedText
        text = unmarked.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Blank lines separate paragraphs.
    static func split(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: #"\n{2,}"#, with: "\u{0}", options: .regularExpression)
            .components(separatedBy: "\u{0}")
            .compactMap(\.nilIfBlank)
    }
}

struct TripLocation: Codable, Identifiable, Hashable {
    let id: UUID
    let displayName: String
    let city: String?
    let region: String?
    let country: String?
    /// Missing when the saved coordinates are encrypted.
    let lat: Double?
    let lng: Double?

    enum CodingKeys: String, CodingKey {
        case id, city, region, country, lat, lng
        case displayName = "display_name"
    }

    var hasCoordinates: Bool { lat != nil && lng != nil }
}

struct TripPhoto: Codable, Identifiable, Hashable {
    let id: UUID
    let thumbnailURL: String
    let fullURL: String
    /// The full photo's size in pixels.
    let width: Int?
    let height: Int?

    enum CodingKeys: String, CodingKey {
        case id, width, height
        case thumbnailURL = "thumbnail_url"
        case fullURL = "full_url"
    }
}

struct TripHashtag: Codable, Hashable {
    let hashtag: String
}

struct TripParagraph: Codable, Identifiable, Hashable {
    let id: UUID
    let position: Int
    let text: String
    let isStory: Bool

    enum CodingKeys: String, CodingKey {
        case id, position, text
        case isStory = "is_story"
    }
}

extension UUID {
    /// The server compares ids as text, in lowercase.
    var apiValue: String { uuidString.lowercased() }
}

extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
