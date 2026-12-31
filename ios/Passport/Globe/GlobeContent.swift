import CoreLocation
import MapboxMaps

/// Everything the globe draws, worked out once when the trips or the pickers change.
struct GlobeContent {
    struct Request: Hashable {
        let tripsVersion: Int
        let companionsVersion: Int
        let guestMode: Bool
        let filter: TripFilter
        let mode: PlaceMode
        let colorMode: ColorMode
    }

    let request: Request
    let places: [Place]
    let legend: [PlacePalette.Entry]
    /// Lowercased country name to hex color. Empty when showing cities.
    let countryColors: [String: String]
    let pins: FeatureCollection
    /// Each different pin look once, by image name.
    let pinStyles: [String: [String]]
    let latestCoordinate: CLLocationCoordinate2D?
    private let placeByID: [String: Place]
    private let placeByCountry: [String: Place]

    var mode: PlaceMode { request.mode }

    init(trips: [Trip], request: Request) {
        self.request = request
        places = Place.group(trips, by: request.mode)
        let palette = PlacePalette(trips: trips, mode: request.colorMode)
        legend = palette.legend
        placeByID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var colors: [String: String] = [:]
        var countries: [String: Place] = [:]
        var features: [Feature] = []
        var styles: [String: [String]] = [:]
        for place in places {
            let hexes = palette.hexes(for: place)
            switch request.mode {
            case .country:
                guard let key = place.countryKey else { continue }
                colors[key] = hexes.first
                countries[key] = place
            case .city:
                let style = "city-pin-" + hexes.joined(separator: "-")
                styles[style] = hexes
                var feature = Feature(geometry: .point(Point(place.coordinate)))
                feature.properties = ["id": .string(place.id), "icon": .string(style)]
                features.append(feature)
            }
        }
        countryColors = colors
        placeByCountry = countries
        pins = FeatureCollection(features: features)
        pinStyles = styles

        latestCoordinate = trips.lazy.flatMap(\.days).flatMap(\.locations).compactMap { location in
            guard let lat = location.lat, let lng = location.lng else { return nil }
            return CLLocationCoordinate2D(latitude: lat, longitude: lng)
        }.first
    }

    func place(id: String) -> Place? { placeByID[id] }
    func place(countryKey: String) -> Place? { placeByCountry[countryKey] }

    static func make(trips: [Trip], companions: Companions, request: Request) async -> GlobeContent {
        await Task.detached(priority: .userInitiated) {
            Performance.measure("places computed") {
                GlobeContent(trips: request.filter.applyToDays(of: trips, companions: companions), request: request)
            }
        }.value
    }
}
