@_spi(Experimental) import MapboxMaps
import SwiftUI

/// City pins drawn by the map itself, which stays smooth with hundreds of cities.
struct CityPins: MapStyleContent {
    static let layerID = "city-pins"
    private static let sourceID = "city-pins-source"

    let pins: FeatureCollection
    let selectedID: String?

    var body: some MapStyleContent {
        GeoJSONSource(id: Self.sourceID)
            .data(.featureCollection(pins))
        SymbolLayer(id: Self.layerID, source: Self.sourceID)
            .iconImage(Exp(.get, "icon"))
            .iconAnchor(.bottom)
            .iconAllowOverlap(true)
            .iconIgnorePlacement(true)
            .iconSize(whenSelected(1.35, otherwise: 1))
            // Higher keys are drawn on top.
            .symbolSortKey(whenSelected(1, otherwise: 0))
    }

    static func placeID(of feature: FeaturesetFeature) -> String? {
        guard case .string(let id)? = feature.properties["id"] ?? nil else { return nil }
        return id
    }

    private func whenSelected(_ value: Double, otherwise other: Double) -> Exp {
        Exp(.switchCase, Exp(.eq, Exp(.get, "id"), selectedID ?? ""), value, other)
    }
}

/// Pin pictures, drawn once for each color combination.
@MainActor
enum PinImages {
    private static var images: [String: UIImage] = [:]

    static func image(named name: String, hexes: [String], scale: CGFloat) -> UIImage {
        if let image = images[name] { return image }
        let renderer = ImageRenderer(content: PlacePin(hexes: hexes))
        renderer.scale = scale
        let image = renderer.uiImage ?? UIImage()
        images[name] = image
        return image
    }
}

private struct PlacePin: View {
    let hexes: [String]

    var body: some View {
        Image(systemName: "mappin.circle.fill")
            .font(.system(size: 28))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, fill)
            .shadow(color: .black.opacity(0.45), radius: 4, y: 3)
            // Room for the shadow, and a larger area to tap.
            .padding(8)
    }

    /// A pin with two years or trip types is split down the middle.
    private var fill: LinearGradient {
        let first = Color(hex: hexes.first ?? PlacePalette.defaultHex)
        let second = hexes.count > 1 ? Color(hex: hexes[1]) : first
        return LinearGradient(
            stops: [.init(color: first, location: 0.5), .init(color: second, location: 0.5)],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}
