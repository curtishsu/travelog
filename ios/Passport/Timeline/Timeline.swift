import Foundation

/// Travels in order, one city at a time. The rules match buildTimeline in the web app's timeline-player.tsx.
struct Timeline {
    struct Totals: Equatable {
        var travelDays = 0
        var cities = 0
        var countries = 0
    }

    struct Pin: Equatable {
        /// Its place among all the pins, so the map can show the first ones only.
        let order: Int
        let label: String
        let lat: Double
        let lng: Double
        /// True the first time this city appears in any trip.
        let isFirstVisit: Bool
    }

    /// Arriving in a city, or a favorite day in a city that already has its pin.
    struct Step {
        let id: String
        let tripName: String
        let date: String
        let dayIndex: Int
        let pin: Pin?
        /// Only on favorite days.
        let highlight: String?
        let photo: TripPhoto?
        /// Everything up to and including this step.
        let totals: Totals
        let pinCount: Int
    }

    struct Month: Equatable {
        /// Such as "2026-05".
        let key: String
        let steps: Range<Int>
    }

    let months: [Month]
    let steps: [Step]
    let pins: [Pin]

    private struct City {
        let key: String
        let name: String
        let location: TripLocation
        let lat: Double
        let lng: Double
    }

    init(trips: [Trip]) {
        var days: [(trip: Trip, day: TripDay, cities: [City])] = []
        for trip in trips {
            for day in trip.days {
                let cities = Self.cities(of: day)
                if !cities.isEmpty { days.append((trip, day, cities)) }
            }
        }
        days.sort { a, b in
            if a.day.date != b.day.date { return a.day.date < b.day.date }
            if a.trip.startDate != b.trip.startDate { return a.trip.startDate < b.trip.startDate }
            if a.trip.id != b.trip.id { return a.trip.id.apiValue < b.trip.id.apiValue }
            return a.day.dayIndex < b.day.dayIndex
        }

        // A day counts toward its first city, and is added when that city's pin appears.
        var daysByTripCity: [String: Int] = [:]
        for (trip, _, cities) in days { daysByTripCity["\(trip.id)|\(cities[0].key)", default: 0] += 1 }

        var steps: [Step] = []
        var monthSteps: [String: Range<Int>] = [:]
        var seenInTrip: [UUID: Set<String>] = [:]
        var seenCities = Set<String>()
        var countries = Set<String>()
        var totals = Totals()
        var pinCount = 0

        for (trip, day, cities) in days {
            let firstStep = steps.count
            // Shown once, with the day's first new city.
            var highlight = day.isFavorite ? (day.highlight?.nilIfBlank ?? "Favorite day") : nil
            let photo = day.photos.randomElement()

            func addStep(_ id: String, pin: Pin?) {
                steps.append(Step(
                    id: id, tripName: trip.name, date: day.date, dayIndex: day.dayIndex, pin: pin,
                    highlight: highlight, photo: photo, totals: totals, pinCount: pinCount
                ))
                highlight = nil
            }

            for city in cities where seenInTrip[trip.id, default: []].insert(city.key).inserted {
                let isFirstVisit = seenCities.insert(city.key).inserted
                if let country = city.location.country, !country.isEmpty { countries.insert(country) }
                totals.travelDays += daysByTripCity["\(trip.id)|\(city.key)"] ?? 0
                totals.cities = seenCities.count
                totals.countries = countries.count
                let label = [city.location.city, city.location.country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
                let pin = Pin(
                    order: pinCount, label: label.isEmpty ? city.location.displayName : label,
                    lat: city.lat, lng: city.lng, isFirstVisit: isFirstVisit
                )
                pinCount += 1
                addStep("\(day.id.apiValue)|\(city.key)", pin: pin)
            }
            if highlight != nil { addStep("\(day.id.apiValue)|favorite", pin: nil) }

            let month = String(day.date.prefix(7))
            monthSteps[month] = (monthSteps[month]?.lowerBound ?? firstStep)..<steps.count
        }

        self.steps = steps
        pins = steps.compactMap(\.pin)
        var end = 0
        months = Self.monthKeys(from: days.first?.day.date, to: days.last?.day.date).map { key in
            let range = monthSteps[key] ?? end..<end
            end = range.upperBound
            return Month(key: key, steps: range)
        }
    }

    /// The day's different cities in alphabetical order.
    private static func cities(of day: TripDay) -> [City] {
        var seen = Set<String>()
        return day.locations.compactMap { location -> City? in
            guard let lat = location.lat, let lng = location.lng else { return nil }
            let name = location.city ?? location.displayName
            let key = [name, location.region ?? "", location.country ?? ""]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .joined(separator: "|")
            return seen.insert(key).inserted ? City(key: key, name: name, location: location, lat: lat, lng: lng) : nil
        }
        .sorted { a, b in
            let order = a.name.alphabeticalOrder(b.name)
            return order == .orderedSame ? a.location.id.apiValue < b.location.id.apiValue : order == .orderedAscending
        }
    }

    /// Every month in between, including ones without travel.
    private static func monthKeys(from first: String?, to last: String?) -> [String] {
        guard let first, let last, var year = Int(first.prefix(4)), var month = Int(first.dropFirst(5).prefix(2)) else { return [] }
        var keys: [String] = []
        while true {
            let key = String(format: "%04d-%02d", year, month)
            guard key <= last.prefix(7) else { return keys }
            keys.append(key)
            month += 1
            if month > 12 { (year, month) = (year + 1, 1) }
        }
    }
}
