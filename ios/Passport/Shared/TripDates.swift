import Foundation

/// Formats the "yyyy-MM-dd" dates from the database without shifting them between time zones.
enum TripDates {
    private static let utc = TimeZone(identifier: "UTC")!

    private static let parser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = utc
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = utc
        formatter.dateStyle = .medium
        return formatter
    }()

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = utc
        formatter.setLocalizedDateFormatFromTemplate("MMM yyyy")
        return formatter
    }()

    private static let rangeFormatter: DateIntervalFormatter = {
        let formatter = DateIntervalFormatter()
        formatter.timeZone = utc
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    /// For date pickers, so they show the saved day in every time zone.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar
    }()

    static func date(_ value: String) -> Date? { parser.date(from: value) }
    static func string(_ date: Date) -> String { parser.string(from: date) }

    /// Today's date in a time zone.
    static func today(in timeZone: TimeZone = .current, now: Date = .now) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// How many days a trip lasts, counting both ends. Negative or zero if it ends before it starts.
    static func length(from start: String, to end: String) -> Int? {
        guard let first = date(start), let last = date(end) else { return nil }
        return Int((last.timeIntervalSince(first) / 86_400).rounded()) + 1
    }

    static func month(_ value: String) -> String {
        guard let date = parser.date(from: value + "-01") else { return value }
        return monthFormatter.string(from: date)
    }

    static func day(_ value: String) -> String {
        parser.date(from: value).map(dayFormatter.string(from:)) ?? value
    }

    static func range(_ start: String, _ end: String) -> String {
        guard let first = parser.date(from: start), let last = parser.date(from: end) else {
            return "\(start) – \(end)"
        }
        return rangeFormatter.string(from: first, to: last)
    }
}
