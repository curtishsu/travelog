import Foundation
import os

/// Timing logs. In Console, filter by category "performance". They hold durations and sizes only,
/// never journal text, ids or URLs.
enum Performance {
    fileprivate static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Passport", category: "performance")
    fileprivate static let signposter = OSSignposter(logger: logger)
    private static var launch = ContinuousClock.now

    static func markLaunch() { launch = .now }

    static func logSinceLaunch(_ name: StaticString) {
        signposter.emitEvent(name)
        logger.notice("\(name.description, privacy: .public): \(launch.duration(to: .now).milliseconds, privacy: .public) ms since launch")
    }

    static func log(_ name: StaticString, kilobytes: Int) {
        logger.notice("\(name.description, privacy: .public): \(kilobytes, privacy: .public) KB")
    }

    static func measure<T>(_ name: StaticString, _ work: () throws -> T) rethrows -> T {
        let interval = Interval(name)
        defer { interval.end() }
        return try work()
    }

    struct Interval {
        private let name: StaticString
        private let start = ContinuousClock.now
        private let state: OSSignpostIntervalState

        init(_ name: StaticString) {
            self.name = name
            state = Performance.signposter.beginInterval(name)
        }

        func end() {
            Performance.signposter.endInterval(name, state)
            Performance.logger.notice("\(name.description, privacy: .public): \(start.duration(to: .now).milliseconds, privacy: .public) ms")
        }
    }
}

private extension Duration {
    var milliseconds: Int { Int(self / .milliseconds(1)) }
}
