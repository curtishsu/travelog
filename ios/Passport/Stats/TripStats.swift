import Foundation

/// The numbers on the Stats tab. They follow the web app's rules in src/features/stats/calculate.ts.
struct TripStats: Equatable, Sendable {
    struct TripRef: Hashable, Identifiable, Sendable {
        let id: UUID
        let name: String
    }

    struct DayRef: Hashable, Identifiable, Sendable {
        let id: UUID
        let tripID: UUID
        let tripName: String
        let dayIndex: Int
        let date: String
    }

    struct Visited: Hashable, Sendable {
        let city: String?
        let country: String?
        let tripCount: Int
        let dayCount: Int

        var name: String { [city, country].compactMap { $0?.nilIfBlank }.joined(separator: ", ") }
    }

    struct TypeCount: Hashable, Identifiable, Sendable {
        let type: String
        let trips: [TripRef]
        var id: String { type }
    }

    struct HashtagCount: Hashable, Identifiable, Sendable {
        let hashtag: String
        let days: [DayRef]
        var id: String { hashtag }
    }

    /// Someone, or a group, and the finished trips they joined.
    struct CompanionCount: Hashable, Identifiable, Sendable {
        let id: UUID
        let name: String
        let trips: [TripRef]
    }

    /// A year such as "2026" or a month such as "2026-05".
    struct TripBucket: Hashable, Identifiable, Sendable {
        let id: String
        let trips: [TripRef]
    }

    struct DayBucket: Hashable, Identifiable, Sendable {
        let id: String
        let days: [DayRef]
    }

    let totalTrips: Int
    let travelDays: Int
    let countries: Int
    let locations: Int
    let mostVisitedByTrips: [Visited]
    let mostVisitedByDays: [Visited]
    let types: [TypeCount]
    let hashtags: [HashtagCount]
    let people: [CompanionCount]
    let groups: [CompanionCount]
    let tripsByYear: [TripBucket]
    let tripsByMonth: [TripBucket]
    let daysByYear: [DayBucket]
    let daysByMonth: [DayBucket]

    /// - Parameter today: Days after this date don't count as traveled yet. The web app uses the UTC date.
    init(trips: [Trip], companions: Companions, today: String) {
        let latestFirst = trips.sorted(by: Self.isLater)
        totalTrips = trips.count
        travelDays = Set(trips.flatMap(\.days).map(\.date).filter { $0 <= today }).count

        var countryNames = Set<String>()
        var places: [String: PlaceCount] = [:]
        for trip in trips {
            for day in trip.days where day.date <= today {
                for location in day.locations {
                    let city = location.city ?? "", country = location.country ?? ""
                    if !country.isEmpty { countryNames.insert(country) }
                    guard !city.isEmpty || !country.isEmpty else { continue }
                    let key = "\(city.lowercased())|\(country.lowercased())"
                    places[key, default: PlaceCount(city: location.city, country: location.country)].add(trip, day)
                }
            }
        }
        countries = countryNames.count
        locations = places.count
        mostVisitedByTrips = Self.mostVisited(places.values, by: \.trips.count)
        mostVisitedByDays = Self.mostVisited(places.values, by: \.days.count)

        // Only finished trips count toward types, hashtags and companions.
        var typeTrips: [String: [TripRef]] = [:]
        var tagDays: [String: [DayRef]] = [:]
        var groupTrips: [UUID: [TripRef]] = [:]
        var personTrips: [UUID: [TripRef]] = [:]
        let groupsByID = Dictionary(companions.groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for trip in latestFirst where trip.endDate < today {
            let groupIDs = Set(trip.companionGroupIDs)
            for id in groupIDs { groupTrips[id, default: []].append(TripRef(trip)) }
            // Everyone in a chosen group came along too.
            let members = groupIDs.flatMap { groupsByID[$0]?.members ?? [] }.map(\.id)
            for id in Set(trip.companionPersonIDs + members) { personTrips[id, default: []].append(TripRef(trip)) }
            for type in Set(trip.typeNames) { typeTrips[type, default: []].append(TripRef(trip)) }
            for day in trip.days {
                for tag in Set(day.hashtags.map(\.hashtag)) { tagDays[tag, default: []].append(DayRef(day, in: trip)) }
            }
        }
        types = typeTrips.map { TypeCount(type: $0, trips: $1) }.sorted {
            $0.trips.count == $1.trips.count ? $0.type.isBefore($1.type) : $0.trips.count > $1.trips.count
        }
        hashtags = tagDays.map { HashtagCount(hashtag: $0, days: Self.sorted($1, byDateFirst: false)) }.sorted {
            $0.days.count == $1.days.count ? $0.hashtag.isBefore($1.hashtag) : $0.days.count > $1.days.count
        }

        let names = Dictionary(companions.people.map { ($0.id, $0.fullName) }, uniquingKeysWith: { first, _ in first })
        people = Self.ranked(personTrips.map { CompanionCount(id: $0, name: names[$0] ?? "Unknown", trips: $1) }) { $0.lowercased() }
        groups = Self.ranked(groupTrips.map { CompanionCount(id: $0, name: groupsByID[$0]?.name ?? "Unknown group", trips: $1) }) { $0 }

        // A trip across New Year counts once, in the year with more of its days.
        func tripBuckets(_ length: Int) -> [TripBucket] {
            Dictionary(grouping: latestFirst) { Self.mainBucket(of: $0, length: length) }
                .map { TripBucket(id: $0, trips: $1.map { TripRef($0) }) }
                .sorted { $0.id < $1.id }
        }
        tripsByYear = tripBuckets(4)
        tripsByMonth = tripBuckets(7)

        let traveled = trips.flatMap { trip in trip.days.filter { $0.date <= today }.map { DayRef($0, in: trip) } }
        func dayBuckets(_ length: Int) -> [DayBucket] {
            Dictionary(grouping: traveled) { String($0.date.prefix(length)) }
                .map { DayBucket(id: $0, days: Self.sorted($1, byDateFirst: true)) }
                .sorted { $0.id < $1.id }
        }
        daysByYear = dayBuckets(4)
        daysByMonth = dayBuckets(7)
    }

    private static func ranked(_ counts: [CompanionCount], sortName: (String) -> String) -> [CompanionCount] {
        counts.sorted {
            $0.trips.count == $1.trips.count ? sortName($0.name).isBefore(sortName($1.name)) : $0.trips.count > $1.trips.count
        }
    }

    private struct PlaceCount {
        let city: String?
        let country: String?
        var trips = Set<UUID>()
        var days = Set<UUID>()
        var latestStart = ""

        init(city: String?, country: String?) {
            self.city = city
            self.country = country
        }

        mutating func add(_ trip: Trip, _ day: TripDay) {
            trips.insert(trip.id)
            days.insert(day.id)
            latestStart = max(latestStart, trip.startDate)
        }
    }

    /// Every place tied for the most, most recently visited first.
    private static func mostVisited(_ places: some Collection<PlaceCount>, by count: KeyPath<PlaceCount, Int>) -> [Visited] {
        let most = places.map { $0[keyPath: count] }.max() ?? 0
        return places.filter { $0[keyPath: count] == most }
            .sorted {
                if $0.latestStart != $1.latestStart { return $0.latestStart > $1.latestStart }
                return "\($0.city ?? ""),\($0.country ?? "")".lowercased().isBefore("\($1.city ?? ""),\($1.country ?? "")".lowercased())
            }
            .map { Visited(city: $0.city, country: $0.country, tripCount: $0.trips.count, dayCount: $0.days.count) }
    }

    /// The year or month with the most of the trip's days. The earlier one wins a tie.
    private static func mainBucket(of trip: Trip, length: Int) -> String {
        var counts: [String: Int] = [:]
        for day in trip.days { counts[String(day.date.prefix(length)), default: 0] += 1 }
        return counts.min { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }?.key
            ?? String(trip.startDate.prefix(length))
    }

    private static func isLater(_ a: Trip, _ b: Trip) -> Bool {
        if a.startDate != b.startDate { return a.startDate > b.startDate }
        return a.name.lowercased().isBefore(b.name.lowercased())
    }

    private static func sorted(_ days: [DayRef], byDateFirst: Bool) -> [DayRef] {
        days.sorted { a, b in
            if byDateFirst, a.date != b.date { return a.date < b.date }
            if a.tripName != b.tripName { return a.tripName.isBefore(b.tripName) }
            return a.date < b.date
        }
    }
}

private extension TripStats.TripRef {
    init(_ trip: Trip) { self.init(id: trip.id, name: trip.name) }
}

private extension TripStats.DayRef {
    init(_ day: TripDay, in trip: Trip) {
        self.init(id: day.id, tripID: trip.id, tripName: trip.name, dayIndex: day.dayIndex, date: day.date)
    }
}
