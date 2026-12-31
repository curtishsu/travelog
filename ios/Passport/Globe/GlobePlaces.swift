import Foundation

enum PlaceMode: String, CaseIterable, Identifiable {
    case city = "Cities"
    case country = "Countries"
    var id: Self { self }
}

enum ColorMode: String, CaseIterable, Identifiable {
    case none = "None"
    case year = "Year"
    case tripType = "Trip Type"
    var id: Self { self }
}

/// One day at one place.
struct PlaceVisit: Identifiable, Hashable {
    let trip: Trip
    let day: TripDay
    var id: UUID { day.id }

    // Comparing ids avoids walking through the whole trip.
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A city or country with every day logged there.
struct Place: Identifiable, Hashable {
    let id: String
    let name: String
    let country: String?
    let lat: Double
    let lng: Double
    var visits: [PlaceVisit]

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// Mapbox country names are compared in lowercase, the same way the web app does it.
    var countryKey: String? { country?.nilIfBlank?.lowercased() }

    /// Trips arrive newest first, so places do too.
    static func group(_ trips: [Trip], by mode: PlaceMode) -> [Place] {
        var places: [String: Place] = [:]
        var seenDays: [String: Set<UUID>] = [:]
        var order: [String] = []
        for trip in trips {
            for day in trip.days {
                for location in day.locations {
                    guard let lat = location.lat, let lng = location.lng else { continue }
                    let country = location.country?.nilIfBlank
                    let city = location.city?.nilIfBlank
                    let key: String
                    let name: String
                    switch mode {
                    case .city:
                        // Without a city, each saved name is its own place.
                        key = "\((city ?? location.displayName).lowercased())|\(country?.lowercased() ?? "")"
                        name = city.map { [$0, country].compactMap { $0 }.joined(separator: ", ") } ?? location.displayName
                    case .country:
                        guard let country else { continue }
                        key = country.lowercased()
                        name = country
                    }
                    let visit = PlaceVisit(trip: trip, day: day)
                    if places[key] == nil {
                        places[key] = Place(id: key, name: name, country: country, lat: lat, lng: lng, visits: [])
                        order.append(key)
                    }
                    // A day can have two locations in the same country. Count it once.
                    if seenDays[key, default: []].insert(day.id).inserted {
                        places[key]?.visits.append(visit)
                    }
                }
            }
        }
        return order.compactMap { places[$0] }
    }
}

/// Assigns a color to the five most common years or trip types, and one color to the rest.
struct PlacePalette {
    struct Entry: Identifiable {
        let label: String
        let hex: String
        var id: String { label }
    }

    static let defaultHex = "#2563EB"
    private static let hexes = ["#3b82f6", "#22c55e", "#eab308", "#a855f7", "#ef4444"]
    private static let otherHex = "#f97316"

    let mode: ColorMode
    let entries: [Entry]
    let hasOther: Bool
    private let hexByKey: [String: String]

    init(trips: [Trip], mode: ColorMode) {
        self.mode = mode
        var counts: [String: Int] = [:]
        for trip in trips {
            for day in trip.days {
                for key in Self.keys(PlaceVisit(trip: trip, day: day), mode) {
                    counts[key, default: 0] += day.locations.filter(\.hasCoordinates).count
                }
            }
        }
        let ranked = counts.filter { $0.value > 0 }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map(\.key)
        entries = zip(ranked, Self.hexes).map { Entry(label: $0.capitalized, hex: $1) }
        hexByKey = Dictionary(uniqueKeysWithValues: zip(ranked, Self.hexes))
        hasOther = ranked.count > Self.hexes.count
            || (mode == .tripType && trips.contains { trip in
                trip.types.isEmpty && trip.days.contains { $0.locations.contains(where: \.hasCoordinates) }
            })
    }

    var legend: [Entry] {
        entries + (hasOther ? [Entry(label: "Other", hex: Self.otherHex)] : [])
    }

    /// Up to two colors, most common first.
    func hexes(for place: Place) -> [String] {
        guard mode != .none else { return [Self.defaultHex] }
        var counts: [String: Int] = [:]
        for visit in place.visits {
            for key in Self.keys(visit, mode) { counts[key, default: 0] += 1 }
        }
        var result: [String] = []
        for (key, _) in counts.sorted(by: { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }) {
            let hex = hexByKey[key] ?? Self.otherHex
            if !result.contains(hex) { result.append(hex) }
        }
        return result.isEmpty ? [Self.otherHex] : Array(result.prefix(2))
    }

    private static func keys(_ visit: PlaceVisit, _ mode: ColorMode) -> [String] {
        switch mode {
        case .none: []
        case .year: [String(visit.day.date.prefix(4))]
        case .tripType: visit.trip.typeNames
        }
    }
}
