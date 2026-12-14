import Foundation

public enum GlassPalette: String, Codable, CaseIterable, Identifiable, Sendable {
    case graphite = "Graphite", porcelain = "Porcelain", midnight = "Midnight", sand = "Warm sand"
    public var id: String { rawValue }
}

public enum BreakScene: String, Codable, CaseIterable, Identifiable, Sendable {
    case desktop = "Blurred desktop", twilight = "Twilight", sunrise = "Sunrise", photo = "My photo"
    public var id: String { rawValue }
}

public enum Soundscape: String, Codable, CaseIterable, Identifiable, Sendable {
    case off = "Off", rain = "Rain", brown = "Brown noise", cafe = "Quiet café", fire = "Fireplace"
    public var id: String { rawValue }
}

public struct ComfortSettings: Codable, Equatable, Sendable {
    public var palette = GlassPalette.graphite
    public var compact = false
    public var plannedRounds: Int?
    public var scrollAdjust = true
    public var snap = true
    public var passThrough = true
    public var hideWhileSharing = true
    public var quietHours = false
    public var quietStart = 18 * 60
    public var quietEnd = 8 * 60
    public var followFocus = false
    public var scene = BreakScene.desktop
    public var soundscape = Soundscape.off
    public var volume: Double = 0.25
    public var displayPositions: [String: PillPoint] = [:]
    public var preferredDisplay: String?
    public init() {}

    public func isQuiet(at date: Date) -> Bool {
        guard quietHours else { return false }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return quietStart < quietEnd ? (quietStart..<quietEnd).contains(minute)
            : minute >= quietStart || minute < quietEnd
    }
}
