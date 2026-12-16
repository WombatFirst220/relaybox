import Foundation

/// Dates in the app's texts – always German, whatever language the Mac uses (the interface is German; `rb` writes
/// the same dates as „02.11.2026“). One place for every date the app shows.
enum DisplayDate {
    /// „2. November 2026“ – the archive.
    static func day(_ date: Date) -> String { dayFormat.string(from: date) }

    /// „16.12.2026, 16:43“ – an item's history.
    static func dayAndTime(_ date: Date) -> String { dayAndTimeFormat.string(from: date) }

    private static let dayFormat = german("d. MMMM yyyy")
    private static let dayAndTimeFormat = german("dd.MM.yyyy, HH:mm")

    private static func german(_ format: String) -> DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "de_DE")
        df.dateFormat = format
        return df
    }
}
