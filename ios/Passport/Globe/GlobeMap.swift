import CoreLocation
@_spi(Experimental) import MapboxMaps
import SwiftUI

/// The map on its own. It redraws only when what it shows changes, not when the sheet or toolbar does.
struct GlobeMap: View, Equatable {
    let content: GlobeContent?
    let selected: Place?
    let onSelect: (Place) -> Void

    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.displayScale) private var displayScale
    @State private var viewport: Viewport = .camera(center: .init(latitude: 25, longitude: 0), zoom: 1.4)
    @State private var hasCentered = false
    @State private var timing = MapTiming()

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.content?.request == rhs.content?.request && lhs.selected?.id == rhs.selected?.id
    }

    var body: some View {
        Map(viewport: $viewport) {
            StyleProjection(name: .globe)
            CountryLayers(colors: content?.countryColors ?? [:], selected: selected?.countryKey)

            if let content, content.mode == .city {
                ForEvery(content.pinStyles.sorted { $0.key < $1.key }, id: \.key) { style in
                    StyleImage(id: style.key, image: PinImages.image(named: style.key, hexes: style.value, scale: displayScale))
                }
                CityPins(pins: content.pins, selectedID: selected?.id)

                TapInteraction(.layer(CityPins.layerID)) { feature, _ in
                    guard let id = CityPins.placeID(of: feature), let place = content.place(id: id) else { return false }
                    select(place, at: place.coordinate)
                    return true
                }
            }

            TapInteraction(.layer(CountryLayers.fillID)) { feature, context in
                guard let key = CountryLayers.countryKey(of: feature), let place = content?.place(countryKey: key)
                else { return false }
                select(place, at: context.coordinate)
                return true
            }
        }
        .mapStyle(.dark)
        .ornamentOptions(OrnamentOptions(scaleBar: ScaleBarViewOptions(visibility: .hidden)))
        .onStyleLoaded { _ in timing.styleLoaded() }
        .onMapIdle { _ in timing.idle() }
        .onAppear { timing.begin() }
        .ignoresSafeArea()
        .overlay { if isVoiceOverOn { placeButtons } }
        .onChange(of: content?.request, initial: true) { old, new in
            // A new filter can leave only places on the other side of the globe.
            if let old, let new, old.filter != new.filter { hasCentered = false }
            centerOnLatestTrip()
        }
    }

    /// VoiceOver can't see what the map draws, so each place gets an invisible button.
    private var placeButtons: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Places")
            .accessibilityChildren {
                VStack {
                    ForEach(content?.places ?? []) { place in
                        Button(place.name) { select(place, at: place.coordinate) }
                    }
                }
            }
    }

    private func select(_ place: Place, at coordinate: CLLocationCoordinate2D) {
        onSelect(place)
        withViewportAnimation(.fly(duration: 1.2)) {
            // The padding keeps the place above the half-height sheet.
            viewport = .camera(center: coordinate, zoom: content?.mode == .city ? 5 : 3)
                .padding(.bottom, 320)
        }
    }

    private func centerOnLatestTrip() {
        guard !hasCentered, let coordinate = content?.latestCoordinate else { return }
        hasCentered = true
        viewport = .camera(center: coordinate, zoom: 1.4)
    }
}

/// Logs how long the map takes to start, once.
@MainActor
private final class MapTiming {
    private var style: Performance.Interval?
    private var firstIdle: Performance.Interval?
    private var hasBegun = false

    func begin() {
        guard !hasBegun else { return }
        hasBegun = true
        style = Performance.Interval("map created to style loaded")
        firstIdle = Performance.Interval("map created to first idle")
    }

    func styleLoaded() {
        style?.end()
        style = nil
    }

    func idle() {
        firstIdle?.end()
        firstIdle = nil
    }
}
