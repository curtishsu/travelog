import Foundation

/// A past trip with only the basics. The rules match the web app's quick-add-trips.tsx.
struct QuickTrip: Identifiable, Equatable {
    struct DayChange: Equatable {
        let dayIndex: Int
        let changes: DayUpdate
    }

    let id = UUID()
    var name = ""
    /// Such as "2026-05". The trip starts on the 1st.
    var month: String
    var days: Int?
    var places: [PlaceSuggestion] = []
    var hashtags: [String] = []
    var types: [String] = []

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isBlank: Bool { trimmedName.isEmpty && days == nil && places.isEmpty && hashtags.isEmpty && types.isEmpty }

    /// Why this can't be saved yet. `takenNames` are lowercase names of other trips.
    func problem(takenNames: Set<String>) -> String? {
        if trimmedName.isEmpty { return "Give the trip a name." }
        if trimmedName.isLonger(than: Limits.name) { return "The name can be up to \(Limits.name) characters." }
        if takenNames.contains(trimmedName.lowercased()) { return "Another trip already has this name." }
        guard let days else { return "Add how many days it lasted." }
        if days < 1 { return "A trip lasts at least 1 day." }
        if days > Limits.days { return "A trip can be up to \(Limits.days) days." }
        if types.count > Limits.types { return "A trip can have up to \(Limits.types) types." }
        if hashtags.count > Limits.hashtags { return "A trip can have up to \(Limits.hashtags) hashtags here." }
        if (types + hashtags).contains(where: { $0.isLonger(than: Limits.tag) }) { return "Tags can be up to \(Limits.tag) characters." }
        return nil
    }

    func creation(timeZone: TimeZone) -> TripCreate {
        let start = "\(month)-01"
        let end = TripDates.date(start).map { TripDates.string($0.addingTimeInterval(Double(max(days ?? 1, 1) - 1) * 86_400)) }
        return TripCreate(
            name: trimmedName, startDate: start, endDate: end ?? start, timezone: timeZone.identifier, links: [], tripTypes: types
        )
    }

    /// Spreads the places over the days in order, earlier ones getting the extra days, or earlier
    /// days getting the extra places when there are more places than days.
    static func assign<Place>(_ places: [Place], toDays days: Int) -> [Int: [Place]] {
        guard days > 0, !places.isEmpty else { return [:] }
        var result: [Int: [Place]] = [:]
        if places.count <= days {
            var day = 1
            for (index, place) in places.enumerated() {
                for _ in 0..<(days / places.count + (index < days % places.count ? 1 : 0)) {
                    result[day] = [place]
                    day += 1
                }
            }
        } else {
            var next = 0
            for day in 1...days {
                let count = places.count / days + (day <= places.count % days ? 1 : 0)
                result[day] = Array(places[next..<next + count])
                next += count
            }
        }
        return result
    }

    /// What the trip's days still need. After a failed save, days that already have everything are left out.
    func updates(for trip: Trip) -> [DayChange] {
        let assigned = Self.assign(places, toDays: trip.days.count)
        return trip.days.compactMap { day in
            var update = DayUpdate()
            let missing = (assigned[day.dayIndex] ?? []).filter { place in
                !day.locations.contains { $0.displayName == place.displayName && $0.city == place.city && $0.country == place.country }
            }
            if !missing.isEmpty { update.locationsToAdd = missing }
            let saved = day.hashtags.map(\.hashtag)
            let newTags = hashtags.filter { !saved.contains($0) }
            // The server replaces the whole list.
            if !newTags.isEmpty { update.hashtags = saved + newTags }
            return update == DayUpdate() ? nil : DayChange(dayIndex: day.dayIndex, changes: update)
        }
    }

    /// Such as "Japan (1)", with the first number that's free.
    static func copyName(of name: String, takenNames: Set<String>) -> String {
        let root = name.replacingOccurrences(of: #"\s*\(\d+\)\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var number = 1
        while takenNames.contains("\(root) (\(number))".lowercased()) { number += 1 }
        return "\(root) (\(number))"
    }
}
