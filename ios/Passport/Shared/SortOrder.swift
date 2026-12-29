import Foundation

extension String {
    /// The same alphabetical order in every region, matching the web app.
    func isBefore(_ other: String) -> Bool { alphabeticalOrder(other) == .orderedAscending }

    func alphabeticalOrder(_ other: String) -> ComparisonResult {
        compare(other, options: [], range: nil, locale: Locale(identifier: "en_US"))
    }
}
