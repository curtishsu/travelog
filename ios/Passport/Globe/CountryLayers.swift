import Foundation
@_spi(Experimental) import MapboxMaps

/// Mapbox's country borders, filtered to visited countries and colored to match the palette.
struct CountryLayers: MapStyleContent {
    static let fillID = "visited-country-fill"
    private static let lineID = "visited-country-line"
    private static let sourceID = "country-boundaries"
    private static let sourceLayer = "country_boundaries"

    /// Lowercased country name to hex color.
    let colors: [String: String]
    let selected: String?

    var body: some MapStyleContent {
        VectorSource(id: Self.sourceID)
            .url("mapbox://mapbox.country-boundaries-v1")
        FillLayer(id: Self.fillID, source: Self.sourceID)
            .sourceLayer(Self.sourceLayer)
            .filter(filter)
            .fillColor(color)
            .fillOpacity(emphasis(selected: 0.65, others: 0.35))
        LineLayer(id: Self.lineID, source: Self.sourceID)
            .sourceLayer(Self.sourceLayer)
            .filter(filter)
            .lineColor(color)
            .lineWidth(1.5)
            .lineOpacity(emphasis(selected: 1, others: 0.7))
    }

    /// The name of a tapped country, in the same form as the keys in `colors`.
    static func countryKey(of feature: FeaturesetFeature) -> String? {
        for field in ["name_en", "name"] {
            if case .string(let name)? = feature.properties[field] ?? nil { return name.lowercased() }
        }
        return nil
    }

    private var name: Exp {
        Exp(.downcase, Exp(.coalesce, Exp(.get, "name_en"), Exp(.get, "name"), ""))
    }

    private var filter: Exp {
        // The tileset repeats some countries once per political worldview. Drawing one
        // version keeps the overlapping copies from making those countries darker.
        let worldview = Exp(
            .any,
            Exp(.eq, Exp(.get, "worldview"), "all"),
            Exp(.inExpression, "US", Exp(.get, "worldview"))
        )
        return Exp(.all, worldview, match(names: colors.keys.sorted(), then: true, otherwise: false))
    }

    private var color: Exp {
        let namesByColor = Dictionary(grouping: colors.keys, by: { colors[$0] ?? PlacePalette.defaultHex })
        var arguments = name.expressionArguments
        for (hex, names) in namesByColor.sorted(by: { $0.key < $1.key }) {
            arguments += names.sorted().expressionArguments + hex.expressionArguments
        }
        arguments += PlacePalette.defaultHex.expressionArguments
        // "match" needs at least one branch.
        guard !namesByColor.isEmpty else { return Exp(.coalesce, PlacePalette.defaultHex) }
        return Exp(operator: .match, arguments: arguments)
    }

    private func emphasis(selected value: Double, others: Double) -> Exp {
        match(names: selected.map { [$0] } ?? [], then: value, otherwise: others)
    }

    private func match(
        names: [String],
        then value: ExpressionArgumentConvertible,
        otherwise fallback: ExpressionArgumentConvertible
    ) -> Exp {
        // An empty name never matches a country, and "match" can't take an empty list.
        Exp(.match, name, names.isEmpty ? ["-"] : names, value, fallback)
    }
}
