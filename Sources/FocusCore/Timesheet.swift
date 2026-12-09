import Foundation

/// Focus history as CSV, one row per focus round, for spreadsheets and time reports.
public enum Timesheet {
    public static let header = ["Date", "Start", "End", "Task", "Focus minutes", "Focus %", "Distracted minutes", "Completed", "Top app"]

    public static func csv(_ records: [RoundRecord], categorizer: Categorizer, timeZone: TimeZone = .current) -> String {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = timeZone
        day.dateFormat = "yyyy-MM-dd"
        let clock = DateFormatter()
        clock.locale = day.locale
        clock.timeZone = timeZone
        clock.dateFormat = "HH:mm"

        var lines = [header.map(field).joined(separator: ",")]
        for r in records.sorted(by: { $0.startedAt < $1.startedAt }) {
            let breakdown = FocusBreakdown.of(r.usage, using: categorizer)
            let top = r.usage.max(by: { $0.seconds < $1.seconds })?.displayName ?? ""
            let row = [
                day.string(from: r.startedAt),
                clock.string(from: r.startedAt),
                clock.string(from: r.endedAt),
                r.taskTitle ?? "",
                minutes(r.focusSeconds),
                breakdown.total > 0 ? String(breakdown.percent) : "",
                minutes(breakdown.distracting),
                r.completed ? "yes" : "no",
                top,
            ]
            lines.append(row.map(field).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    private static func minutes(_ seconds: TimeInterval) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), seconds / 60)
    }

    /// RFC 4180 quoting. Text that a spreadsheet would run as a formula (=, +, -, @, tab, CR) gets a
    /// leading apostrophe, so a task title can never become a live formula.
    static func field(_ value: String) -> String {
        var v = value
        if let first = v.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first), Double(v) == nil {
            v = "'" + v
        }
        // Check scalars, not Characters: Swift treats "\r\n" as one Character that equals neither "\r" nor "\n".
        guard v.unicodeScalars.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return v }
        return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
