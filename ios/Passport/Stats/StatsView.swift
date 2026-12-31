import Charts
import SwiftUI

struct StatsView: View {
    private struct Request: Hashable {
        let tripsVersion: Int
        let companionsVersion: Int
        let guestMode: Bool
        let today: String
    }

    @Environment(TripStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var result: (stats: TripStats, guestMode: Bool)?
    /// The web app counts days by the UTC date, so both show the same numbers.
    @State private var today = TripDates.today(in: TripDates.calendar.timeZone)

    /// Never numbers from before Guest Mode was turned on.
    private var stats: TripStats? { result?.guestMode == store.guestMode ? result?.stats : nil }

    var body: some View {
        NavigationStack {
            Group {
                if let stats, stats.totalTrips > 0 {
                    StatsList(stats: stats, guestMode: store.guestMode)
                } else if store.hasLoaded, stats != nil {
                    ContentUnavailableView("No stats yet", systemImage: "chart.bar.xaxis", description: Text("They appear once you add a trip."))
                } else if let error = store.errorMessage, !store.hasLoaded {
                    ContentUnavailableView("Couldn't load your trips", systemImage: "wifi.exclamationmark", description: Text(error))
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Stats")
            .navigationDestination(for: StatsDetail.self) { StatsDetailView(detail: $0) }
            .navigationDestination(for: TripTarget.self) { TripDetailView(tripID: $0.tripID, focusedDayID: $0.dayID) }
        }
        // Closes lists that may name locked entries.
        .id(store.guestMode)
        .onChange(of: scenePhase) {
            if scenePhase == .active { today = TripDates.today(in: TripDates.calendar.timeZone) }
        }
        .task(id: Request(tripsVersion: store.tripsVersion, companionsVersion: store.companionsVersion, guestMode: store.guestMode, today: today)) {
            guard store.hasLoaded else { return }
            let (trips, companions, guestMode, today) = (store.trips, store.companions, store.guestMode, today)
            let stats = await Task.detached(priority: .userInitiated) {
                TripStats(trips: trips, companions: companions, today: today)
            }.value
            if !Task.isCancelled { result = (stats, guestMode) }
        }
    }
}

private struct TripTarget: Hashable {
    let tripID: UUID
    var dayID: UUID?
}

private func count(_ number: Int, _ noun: String) -> String {
    "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")"
}

private struct StatsList: View {
    private enum Metric: String, CaseIterable { case trips = "Trips", days = "Days" }
    private enum Tags: String, CaseIterable { case types = "Trip Types", hashtags = "Hashtags" }
    private enum Companion: String, CaseIterable { case people = "People", groups = "Groups" }
    private enum Grouping: String, CaseIterable { case year = "Year", month = "Month" }

    let stats: TripStats
    let guestMode: Bool
    @State private var metric: Metric = .trips
    @State private var tags: Tags = .types
    @State private var companion: Companion = .people
    @State private var grouping: Grouping = .year

    var body: some View {
        List {
            Section {
                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                    GridRow {
                        Total(title: "Total trips", value: stats.totalTrips)
                        Total(title: "Travel days", value: stats.travelDays)
                    }
                    GridRow {
                        Total(title: "Countries visited", value: stats.countries)
                        Total(title: "Locations visited", value: stats.locations)
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: {
                if guestMode { Text("Guest Mode is on, so places, tags and companions from locked entries are left out.") }
            }
            mostVisited
            tagCounts
            companionCounts
            trends
        }
    }

    @ViewBuilder
    private var mostVisited: some View {
        let places = metric == .trips ? stats.mostVisitedByTrips : stats.mostVisitedByDays
        if !places.isEmpty {
            Section(places.count > 1 ? "Most visited (tie)" : "Most visited") {
                Picker("Count by", selection: $metric) { ForEach(Metric.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented)
                ForEach(places, id: \.self) { place in
                    LabeledContent {
                        Text(metric == .trips ? count(place.tripCount, "trip") : count(place.dayCount, "day"))
                    } label: {
                        Text(place.name)
                        Text(metric == .trips ? "\(count(place.dayCount, "day")) spent" : "\(count(place.tripCount, "trip")) logged")
                    }
                }
            }
        }
    }

    private var tagCounts: some View {
        Section("Trip types and hashtags") {
            Picker("Show", selection: $tags.animation()) { ForEach(Tags.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented)
            RankedRows(rows: tagRows, emptyText: "Nothing yet. Finished trips count here.").id(tags)
        }
    }

    private var companionCounts: some View {
        Section("Travel companions") {
            Picker("Show", selection: $companion.animation()) { ForEach(Companion.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented)
            RankedRows(rows: companionRows, emptyText: "Nothing yet. Add people to finished trips to see them here.").id(companion)
        }
    }

    private var companionRows: [RankedRow] {
        let counts = companion == .people ? stats.people : stats.groups
        let most = Double(counts.first?.trips.count ?? 1)
        return counts.map {
            RankedRow(
                id: $0.id.uuidString, title: $0.name, value: count($0.trips.count, "trip"),
                fraction: Double($0.trips.count) / most, detail: .trips(title: $0.name, $0.trips)
            )
        }
    }

    private var tagRows: [RankedRow] {
        switch tags {
        case .types:
            let most = Double(stats.types.first?.trips.count ?? 1)
            return stats.types.map { type in
                // The share of all trips, including ones that haven't finished, the same as on the web.
                let percent = Int((Double(type.trips.count) / Double(max(stats.totalTrips, 1)) * 100).rounded())
                return RankedRow(
                    id: type.type, title: type.type.capitalized, value: "\(type.trips.count) (\(percent)%)",
                    fraction: Double(type.trips.count) / most, detail: .trips(title: type.type.capitalized, type.trips)
                )
            }
        case .hashtags:
            let most = Double(stats.hashtags.first?.days.count ?? 1)
            return stats.hashtags.map { tag in
                RankedRow(
                    id: tag.hashtag, title: "#\(tag.hashtag)", value: count(tag.days.count, "day"),
                    fraction: Double(tag.days.count) / most, detail: .days(title: "#\(tag.hashtag)", tag.days)
                )
            }
        }
    }

    @ViewBuilder
    private var trends: some View {
        Section("Trends") {
            Picker("Group by", selection: $grouping) { ForEach(Grouping.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented)
            TrendChart(title: grouping == .year ? "Trips per year" : "Trips per month", noun: "trip", bars: tripBars)
                .id("trips-\(grouping.rawValue)")
            TrendChart(title: grouping == .year ? "Travel days per year" : "Travel days per month", noun: "day", bars: dayBars)
                .id("days-\(grouping.rawValue)")
        }
    }

    private func label(_ bucket: String) -> String { grouping == .year ? bucket : TripDates.month(bucket) }

    private var tripBars: [TrendChart.Bar] {
        (grouping == .year ? stats.tripsByYear : stats.tripsByMonth).map {
            .init(id: $0.id, label: label($0.id), value: $0.trips.count, detail: .trips(title: label($0.id), $0.trips))
        }
    }

    private var dayBars: [TrendChart.Bar] {
        (grouping == .year ? stats.daysByYear : stats.daysByMonth).map {
            .init(id: $0.id, label: label($0.id), value: $0.days.count, detail: .days(title: label($0.id), $0.days))
        }
    }
}

private struct RankedRow: Identifiable {
    let id: String
    let title: String
    let value: String
    /// Compared with the highest one.
    let fraction: Double
    let detail: StatsDetail
}

/// Rows with a bar each, the first ten until the person asks for the rest.
private struct RankedRows: View {
    let rows: [RankedRow]
    let emptyText: String
    @State private var showsAll = false

    var body: some View {
        if rows.isEmpty { Text(emptyText).foregroundStyle(.secondary) }
        ForEach(showsAll ? rows : Array(rows.prefix(10))) { row in
            NavigationLink(value: row.detail) {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent(row.title, value: row.value)
                    GeometryReader { proxy in
                        Capsule().fill(.tint).frame(width: max(4, proxy.size.width * row.fraction))
                    }
                    .frame(height: 6)
                    .accessibilityHidden(true)
                }
            }
        }
        if rows.count > 10 {
            Button(showsAll ? "Show Less" : "See All") { withAnimation { showsAll.toggle() } }
        }
    }
}

private struct Total: View {
    let title: String
    let value: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value, format: .number).font(.largeTitle.bold())
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

/// A bar chart. Tapping a bar shows its value below, which opens the trips or days behind it.
private struct TrendChart: View {
    struct Bar: Identifiable, Hashable {
        let id: String
        let label: String
        let value: Int
        let detail: StatsDetail
    }

    private static let visibleBars = 8

    let title: String
    let noun: String
    let bars: [Bar]
    @State private var touched: String?
    @State private var selectedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            if bars.isEmpty {
                Text("Nothing yet.").foregroundStyle(.secondary)
            } else {
                chart
            }
        }
        .padding(.vertical, 6)
        if let selected {
            NavigationLink(value: selected.detail) {
                LabeledContent(selected.label, value: count(selected.value, noun))
            }
        }
        if bars.count > 1 {
            NavigationLink("See All", value: StatsDetail.groups(title: title, noun: noun, bars.reversed().map {
                .init(title: $0.label, value: $0.value, detail: $0.detail)
            }))
        }
    }

    private var selected: Bar? { bars.first { $0.id == selectedID } ?? bars.last }

    private var chart: some View {
        Chart(bars) { bar in
            BarMark(x: .value("Time", bar.id), y: .value(title, bar.value))
                .foregroundStyle(.tint)
                .opacity(bar.id == selected?.id ? 1 : 0.45)
                .cornerRadius(4)
                .accessibilityLabel(bar.label)
                .accessibilityValue(count(bar.value, noun))
        }
        .chartXAxis {
            AxisMarks { value in
                AxisValueLabel {
                    if let id = value.as(String.self), let bar = bars.first(where: { $0.id == id }) { Text(bar.label) }
                }
            }
        }
        .chartScrollableAxes(bars.count > Self.visibleBars ? .horizontal : [])
        .chartXVisibleDomain(length: min(bars.count, Self.visibleBars))
        .chartScrollPosition(initialX: bars.suffix(Self.visibleBars).first?.id ?? "")
        .chartXSelection(value: $touched)
        // The chart clears its selection when the finger lifts. The last one stays shown below.
        .onChange(of: touched) { if let touched { selectedID = touched } }
        .frame(height: 180)
    }
}

/// The trips or days behind a number.
enum StatsDetail: Hashable {
    struct Group: Hashable {
        let title: String
        let value: Int
        let detail: StatsDetail
    }

    case trips(title: String, [TripStats.TripRef])
    case days(title: String, [TripStats.DayRef])
    indirect case groups(title: String, noun: String, [Group])

    var title: String {
        switch self {
        case .trips(let title, _), .days(let title, _), .groups(let title, _, _): title
        }
    }
}

private struct StatsDetailView: View {
    let detail: StatsDetail

    var body: some View {
        List {
            switch detail {
            case .trips(_, let trips):
                ForEach(trips) { trip in
                    NavigationLink(trip.name, value: TripTarget(tripID: trip.id))
                }
            case .days(_, let days):
                ForEach(days) { day in
                    NavigationLink(value: TripTarget(tripID: day.tripID, dayID: day.id)) {
                        VStack(alignment: .leading) {
                            Text(day.tripName)
                            Text("Day \(day.dayIndex) · \(TripDates.day(day.date))").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            case .groups(_, let noun, let groups):
                ForEach(groups, id: \.self) { group in
                    NavigationLink(value: group.detail) {
                        LabeledContent(group.title, value: count(group.value, noun))
                    }
                }
            }
        }
        .navigationTitle(detail.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
