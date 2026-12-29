import Foundation
import Observation

/// Steps through a timeline. The view only draws what this says.
@MainActor
@Observable
final class TimelinePlayer {
    /// How long each part lasts at normal speed, in seconds. These match the web app.
    private enum Pace {
        static let emptyMonth = 0.26
        static let endOfMonth = 0.25
        static let city = 1.3
        static let favorite = 3.0
        static let favoriteWithPhoto = 3.8
    }

    static let speeds = [0.5, 1, 2, 4]

    let timeline: Timeline
    var speed = 1.0
    private(set) var monthIndex = 0
    /// How many steps have been shown.
    private(set) var shownSteps = 0
    /// The step on screen, or nil right after moving to another month.
    private(set) var step: Timeline.Step?
    /// False while the globe is still turning toward the step.
    private(set) var hasArrived = false
    private(set) var flightDuration = 0.0
    private(set) var isPlaying = false
    private(set) var isFinished = false
    /// Jumps between cities instead of flying.
    @ObservationIgnored var reducesMotion = false
    @ObservationIgnored private var playback: Task<Void, Never>?
    @ObservationIgnored private var lastPin: Timeline.Pin?

    init(timeline: Timeline) {
        self.timeline = timeline
    }

    var totals: Timeline.Totals { shownSteps == 0 ? .init() : timeline.steps[shownSteps - 1].totals }
    var shownPins: Int { shownSteps == 0 ? 0 : timeline.steps[shownSteps - 1].pinCount }
    var month: Timeline.Month? { timeline.months.indices.contains(monthIndex) ? timeline.months[monthIndex] : nil }

    func play() {
        guard !isPlaying, !timeline.months.isEmpty else { return }
        if isFinished { goToMonth(0) }
        isPlaying = true
        playback = Task { [weak self] in
            // Holding on to self only during a step lets a closed timeline go away.
            while !Task.isCancelled, let wait = self?.advance() {
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            }
        }
    }

    func pause() {
        playback?.cancel()
        playback = nil
        isPlaying = false
        if step != nil { hasArrived = true }
    }

    /// Pauses at the start of a month, with every earlier city on the globe.
    func goToMonth(_ index: Int) {
        guard timeline.months.indices.contains(index) else { return }
        pause()
        monthIndex = index
        shownSteps = timeline.months[index].steps.lowerBound
        step = nil
        hasArrived = false
        isFinished = false
    }

    /// Does the next thing and returns how long to wait after it, or nil at the end.
    private func advance() -> Double? {
        guard let month else { return nil }
        if let step, !hasArrived {
            hasArrived = true
            return hold(step) / speed
        }
        if month.steps.contains(shownSteps) {
            let next = timeline.steps[shownSteps]
            flightDuration = next.pin.map { flight(to: $0) / speed } ?? 0
            lastPin = next.pin ?? lastPin
            step = next
            hasArrived = false
            shownSteps += 1
            return flightDuration
        }
        guard monthIndex + 1 < timeline.months.count else {
            isPlaying = false
            isFinished = true
            return nil
        }
        // The last city stays up until the next one.
        monthIndex += 1
        return (month.steps.isEmpty ? Pace.emptyMonth : Pace.endOfMonth) / speed
    }

    private func hold(_ step: Timeline.Step) -> Double {
        guard step.highlight != nil else { return Pace.city }
        return step.photo == nil ? Pace.favorite : Pace.favoriteWithPhoto
    }

    /// Longer for cities farther apart.
    private func flight(to pin: Timeline.Pin) -> Double {
        guard !reducesMotion else { return 0 }
        let kilometers = lastPin.map { Self.distance($0, pin) } ?? 0
        return min(0.85 + kilometers * 0.000_065, 1.4)
    }

    private static func distance(_ a: Timeline.Pin, _ b: Timeline.Pin) -> Double {
        let radians = Double.pi / 180
        let lat = (b.lat - a.lat) * radians, lng = (b.lng - a.lng) * radians
        let h = pow(sin(lat / 2), 2) + cos(a.lat * radians) * cos(b.lat * radians) * pow(sin(lng / 2), 2)
        return 6371 * 2 * atan2(sqrt(h), sqrt(1 - h))
    }
}
