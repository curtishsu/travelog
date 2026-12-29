import CoreLocation
@_spi(Experimental) import MapboxMaps
import SwiftUI

/// Plays back every trip on a globe.
struct TimelineScreen: View {
    let filter: TripFilter
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var player: TimelinePlayer?

    var body: some View {
        NavigationStack {
            Group {
                if let player, !player.timeline.steps.isEmpty {
                    TimelinePlayback(player: player)
                } else if player != nil {
                    ContentUnavailableView(
                        filter.isActive ? "No places match the filter" : "No places yet",
                        systemImage: "globe",
                        description: Text("Add places to your trip days and they'll appear here.")
                    )
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Timeline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        }
        .environment(\.colorScheme, .dark)
        .onChange(of: store.guestMode) { dismiss() }
        .task {
            guard player == nil else { return }
            let (trips, companions, filter) = (store.trips, store.companions, filter)
            let timeline = await Task.detached(priority: .userInitiated) {
                Performance.measure("timeline computed") { Timeline(trips: filter.applyToDays(of: trips, companions: companions)) }
            }.value
            guard !Task.isCancelled else { return }
            player = TimelinePlayer(timeline: timeline)
            await store.prepareThumbnails(timeline.steps.compactMap(\.photo))
        }
    }
}

private struct TimelinePlayback: View {
    let player: TimelinePlayer
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @State private var controlsHeight = 0.0

    var body: some View {
        TimelineMap(
            pins: player.timeline.pins,
            shownPins: player.shownPins,
            active: player.step?.pin,
            flightDuration: player.flightDuration,
            bottomInset: controlsHeight
        )
        .equatable()
        .ignoresSafeArea()
        .overlay(alignment: .top) { card.padding() }
        .overlay(alignment: .bottom) {
            controls.onGeometryChange(for: Double.self) { $0.size.height } action: { controlsHeight = $0 }
        }
        .onAppear {
            player.reducesMotion = reduceMotion
            // Moving pictures shouldn't start on their own for people who turned motion off.
            if !reduceMotion, !isVoiceOverOn { player.play() }
        }
        .onDisappear { player.pause() }
        .onChange(of: scenePhase) { if scenePhase != .active { player.pause() } }
        .onChange(of: reduceMotion) { player.reducesMotion = reduceMotion }
    }

    @ViewBuilder
    private var card: some View {
        if let step = player.step, player.hasArrived {
            StepCard(step: step)
                .id(step.id)
                .transition(.opacity)
                .onAppear { if isVoiceOverOn { AccessibilityNotification.Announcement(step.spoken).post() } }
        }
    }

    private var controls: some View {
        VStack(spacing: 14) {
            HStack {
                total("Days", player.totals.travelDays)
                total("Cities", player.totals.cities)
                total("Countries", player.totals.countries)
            }
            Text(player.isFinished ? "The end" : player.month.map { TripDates.month($0.key) } ?? "")
                .font(.title2.bold())
                .contentTransition(.numericText())
            if player.timeline.months.count > 1 { scrubber }
            HStack {
                Menu {
                    Picker("Speed", selection: Bindable(player).speed) {
                        ForEach(TimelinePlayer.speeds, id: \.self) { Text("\($0.formatted())×").tag($0) }
                    }
                } label: {
                    Text("\(player.speed.formatted())×").monospacedDigit().frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Speed, \(player.speed.formatted()) times")
                Spacer()
                Button("Previous Month", systemImage: "backward.fill") { player.goToMonth(player.monthIndex - 1) }
                    .disabled(player.monthIndex == 0)
                    .frame(minWidth: 44, minHeight: 44)
                Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.circle.fill" : "play.circle.fill") {
                    if player.isPlaying { player.pause() } else { player.play() }
                }
                .font(.system(size: 48))
                Button("Next Month", systemImage: "forward.fill") { player.goToMonth(player.monthIndex + 1) }
                    .disabled(player.monthIndex + 1 >= player.timeline.months.count)
                    .frame(minWidth: 44, minHeight: 44)
                Spacer()
                Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
            }
            .labelStyle(.iconOnly)
        }
        .padding()
        .background(.regularMaterial, in: .rect(cornerRadius: 28))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private var scrubber: some View {
        Slider(
            value: Binding(get: { Double(player.monthIndex) }, set: { value in
                let month = Int(value.rounded())
                if month != player.monthIndex { player.goToMonth(month) }
            }),
            in: 0...Double(player.timeline.months.count - 1),
            step: 1
        ) {
            Text("Month")
        }
        .accessibilityValue(player.month.map { TripDates.month($0.key) } ?? "")
    }

    private func total(_ title: LocalizedStringKey, _ value: Int) -> some View {
        VStack(spacing: 2) {
            Text(value, format: .number).font(.title3.bold()).contentTransition(.numericText())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private extension Timeline.Step {
    var spoken: String {
        [pin.map { $0.isFirstVisit ? "First time in \($0.label)" : $0.label }, tripName, "Day \(dayIndex), \(TripDates.day(date))", highlight]
            .compactMap { $0 }.joined(separator: ". ")
    }
}

private struct StepCard: View {
    let step: Timeline.Step

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if step.highlight != nil {
                Label("Favorite day", systemImage: "star.fill").font(.caption.weight(.semibold)).foregroundStyle(.yellow)
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if let pin = step.pin {
                        if pin.isFirstVisit { Text("First time").font(.caption.weight(.semibold)).foregroundStyle(.orange) }
                        Text(pin.label).font(.headline)
                    }
                    Text("\(step.tripName) · Day \(step.dayIndex) · \(TripDates.day(step.date))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let highlight = step.highlight { Text(highlight).lineLimit(5) }
                }
                Spacer(minLength: 0)
                if let photo = step.photo {
                    RemotePhoto(url: photo.thumbnailURL)
                        .frame(width: 96, height: 96)
                        .clipShape(.rect(cornerRadius: 12))
                        .accessibilityHidden(true)
                }
            }
        }
        .padding()
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }
}

/// All pins are given to the map once. Moving through time only changes which ones it draws.
private struct TimelineMap: View, Equatable {
    private static let sourceID = "timeline-pins-source"

    let pins: [Timeline.Pin]
    let shownPins: Int
    let active: Timeline.Pin?
    let flightDuration: Double
    /// Keeps Mapbox's logo above the controls.
    let bottomInset: Double
    @Environment(\.displayScale) private var displayScale
    @State private var viewport: Viewport = .camera(center: .init(latitude: 20, longitude: 0), zoom: 1.4)

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.shownPins == rhs.shownPins && lhs.active == rhs.active && lhs.pins.count == rhs.pins.count
            && lhs.bottomInset == rhs.bottomInset
    }

    var body: some View {
        Map(viewport: $viewport) {
            StyleProjection(name: .globe)
            image("timeline-pin", hex: "#38BDF8")
            image("timeline-pin-new", hex: "#FBBF24")
            GeoJSONSource(id: Self.sourceID).data(.featureCollection(features))
            SymbolLayer(id: "timeline-pins", source: Self.sourceID)
                .filter(Exp(.lt, Exp(.get, "order"), shownPins))
                .iconImage(Exp(.switchCase, isNew, "timeline-pin-new", "timeline-pin"))
                .iconSize(Exp(.switchCase, isActive, 1.35, 1))
                .iconAnchor(.bottom)
                .iconAllowOverlap(true)
                .iconIgnorePlacement(true)
        }
        .mapStyle(.dark)
        .ornamentOptions(OrnamentOptions(
            scaleBar: ScaleBarViewOptions(visibility: .hidden),
            logo: LogoViewOptions(margins: CGPoint(x: 8, y: bottomInset + 8)),
            attributionButton: AttributionButtonOptions(margins: CGPoint(x: 8, y: bottomInset + 8))
        ))
        .accessibilityHidden(true)
        .onChange(of: active) {
            guard let active else { return }
            let target = Viewport.camera(center: .init(latitude: active.lat, longitude: active.lng), zoom: 4)
            if flightDuration > 0 {
                withViewportAnimation(.fly(duration: flightDuration)) { viewport = target }
            } else {
                viewport = target
            }
        }
    }

    private func image(_ name: String, hex: String) -> StyleImage {
        StyleImage(id: name, image: PinImages.image(named: name, hexes: [hex], scale: displayScale))
    }

    private var isActive: Exp { Exp(.eq, Exp(.get, "order"), active?.order ?? -1) }
    private var isNew: Exp { Exp(.eq, Exp(.get, "order"), active?.isFirstVisit == true ? active?.order ?? -1 : -1) }

    private var features: FeatureCollection {
        FeatureCollection(features: pins.map { pin in
            var feature = Feature(geometry: .point(Point(.init(latitude: pin.lat, longitude: pin.lng))))
            feature.properties = ["order": .number(Double(pin.order))]
            return feature
        })
    }
}
