import Foundation

public enum TimeText {
    /// Whole seconds shown on the countdown. Rounds up so "25:00" shows for the first second
    /// and "00:00" only appears at the very end.
    public static func displaySeconds(_ remaining: TimeInterval) -> Int {
        guard remaining.isFinite, remaining > 0 else { return 0 }
        return Int(remaining.rounded(.up))
    }

    /// "24:49", or "1:02:03" for an hour or more.
    public static func clock(_ remaining: TimeInterval) -> String {
        let total = displaySeconds(remaining)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    /// Splits the countdown into the big part and the small part: ("24", ":49").
    public static func clockParts(_ remaining: TimeInterval) -> (major: String, minor: String) {
        let total = displaySeconds(remaining)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return (String(format: "%d:%02d", h, m), String(format: ":%02d", s)) }
        return (String(format: "%02d", m), String(format: ":%02d", s))
    }

    /// Compact duration: "45s", "11m", "1h 5m", "2h".
    public static func short(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0m" }
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total)s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// Minutes for settings labels: "25 min".
    public static func minutes(_ seconds: TimeInterval) -> String {
        "\(Int((seconds / 60).rounded())) min"
    }
}
