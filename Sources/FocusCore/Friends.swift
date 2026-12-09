import Foundation

/// Settings for sharing your focus status with friends through the relay (see server/).
public struct FriendsSettings: Codable, Equatable, Sendable {
    public var enabled = false
    /// Base URL of the relay, e.g. https://focus-friends.example.workers.dev
    public var serverURL = ""
    /// The shared friend code. Everyone with the same code sees each other.
    public var code = ""
    public var displayName = ""

    public init() {}

    private enum CodingKeys: String, CodingKey { case enabled, serverURL, code, displayName }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FriendsSettings()
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? d.enabled
        serverURL = (try? c.decodeIfPresent(String.self, forKey: .serverURL)) ?? d.serverURL
        code = (try? c.decodeIfPresent(String.self, forKey: .code)) ?? d.code
        displayName = (try? c.decodeIfPresent(String.self, forKey: .displayName)) ?? d.displayName
    }

    /// The relay URL when it is a valid https URL (http only for localhost, for testing).
    public var server: URL? {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let host = url.host, !host.isEmpty else { return nil }
        if url.scheme == "https" { return url }
        if url.scheme == "http" && (host == "localhost" || host == "127.0.0.1") { return url }
        return nil
    }

    /// Up to 32 UTF-16 units, the relay's rule, so a name that passes here never fails there.
    public var trimmedName: String {
        var name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.utf16.count > 32 { name.removeLast() }
        return name
    }

    /// True when Focus has everything it needs to sync.
    public var isReady: Bool { enabled && server != nil && FriendCode.isValid(code) && !trimmedName.isEmpty }

    /// Identifies one membership: the same code on another relay is a different group.
    public var roomKey: String? {
        guard let server, FriendCode.isValid(code) else { return nil }
        return "\(server.absoluteString)#\(code)"
    }

    /// focus://join?code=…&server=… — open it on a friend's Mac to join the same group.
    /// Fills in the code and server from a pasted focus://join link. Returns false when the text isn't one.
    public mutating func applyInvite(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed), parts.scheme == "focus", parts.host == "join",
              let code = parts.queryItems?.first(where: { $0.name == "code" })?.value else { return false }
        self.code = FriendCode.normalize(code)
        if let server = parts.queryItems?.first(where: { $0.name == "server" })?.value, !server.isEmpty {
            serverURL = server
        }
        return true
    }

    public var inviteLink: URL? {
        guard let server, FriendCode.isValid(code) else { return nil }
        var parts = URLComponents()
        parts.scheme = "focus"
        parts.host = "join"
        parts.queryItems = [URLQueryItem(name: "code", value: code), URLQueryItem(name: "server", value: server.absoluteString)]
        return parts.url
    }
}

/// Importing your photo from a Slack link: only Slack's avatar CDN is accepted.
public enum SlackPhoto {
    public static func validated(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 240, let url = URL(string: trimmed), url.scheme == "https",
              let host = url.host, host == "avatars.slack-edge.com" || host == "ca.slack-edge.com",
              url.query == nil, url.fragment == nil,
              url.path.count > 1, url.path.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-./".contains($0)) })
        else { return nil }
        return url
    }

    /// Slack serves each avatar in several sizes; "…_original.jpg" can be megabytes, "…_192.jpg" is a few KB.
    public static func small(_ text: String) -> String {
        guard validated(text) != nil else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_original.", with: "_192.")
            .replacingOccurrences(of: "_512.", with: "_192.")
            .replacingOccurrences(of: "_1024.", with: "_192.")
    }
}

/// Friend codes look like "k7qm-3xvd-9fhw-tz2p": 80 random bits, easy to read out loud.
public enum FriendCode {
    /// No 0/o, 1/l/i: nothing to confuse when someone types it.
    static let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789")

    public static func generate() -> String {
        var rng = SystemRandomNumberGenerator()
        return (0..<4).map { _ in String((0..<4).map { _ in alphabet.randomElement(using: &rng)! }) }
            .joined(separator: "-")
    }

    /// Matches the relay's rule: 2–6 groups of 4–12 lowercase letters or digits, joined by hyphens.
    public static func isValid(_ code: String) -> Bool {
        let groups = code.split(separator: "-", omittingEmptySubsequences: false)
        guard (2...6).contains(groups.count) else { return false }
        return groups.allSatisfy { g in
            (4...12).contains(g.count) && g.allSatisfy { ($0.isASCII && $0.isLowercase) || $0.isNumber }
        }
    }

    /// Lowercases and trims what someone pasted.
    public static func normalize(_ code: String) -> String {
        code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// This Mac's identity in one friend group. The token proves later updates come from the same Mac.
/// A new group or relay always gets a new identity, so a token is never sent to a relay it wasn't made for.
public struct FriendIdentity: Codable, Equatable, Sendable {
    public var memberID: UUID
    public var token: String
    /// `FriendsSettings.roomKey` this identity belongs to.
    public var room: String

    public init(room: String, memberID: UUID = UUID(), token: String = FriendIdentity.makeToken()) {
        self.room = room
        self.memberID = memberID
        self.token = token
    }

    public static func makeToken() -> String {
        var rng = SystemRandomNumberGenerator()
        return (0..<4).map { _ in String(format: "%016llx", rng.next()) }.joined()
    }
}

/// What a friend is doing, as coarse as possible.
public enum FriendActivity: String, Codable, Sendable {
    case focusing, distracted, onBreak, idle
}

/// What gets sent to friends: the activity, today's focus time and today's focus score. Nothing else.
public struct FriendStatus: Codable, Equatable, Sendable {
    public var activity: FriendActivity
    public var todayFocusSeconds: Int
    /// 0–100, nil before any tracked focus time today.
    public var focusPercent: Int?

    public init(activity: FriendActivity, todayFocusSeconds: Int, focusPercent: Int?) {
        self.activity = activity
        self.todayFocusSeconds = todayFocusSeconds
        self.focusPercent = focusPercent
    }
}

/// A member of the friend group, as the relay reports it.
public struct FriendMember: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Changes whenever the member's photo changes; nil when they have none.
    public var photoVersion: String?
    public var status: FriendStatus
    /// Epoch milliseconds of the member's last update (server clock).
    public var updatedAt: Int64

    public init(id: String, name: String, photoVersion: String?, status: FriendStatus, updatedAt: Int64) {
        self.id = id
        self.name = name
        self.photoVersion = photoVersion
        self.status = status
        self.updatedAt = updatedAt
    }

    /// A Mac that hasn't checked in for this long is shown as offline.
    public static let offlineAfter: TimeInterval = 120

    public var lastSeen: Date { Date(timeIntervalSince1970: TimeInterval(updatedAt) / 1000) }

    /// The member's activity, or nil when their Mac has gone quiet (asleep, closed, offline).
    /// `serverNow` is the relay's clock, so neither Mac's clock matters.
    public func activity(serverNow: Date) -> FriendActivity? {
        serverNow.timeIntervalSince(lastSeen) > Self.offlineAfter ? nil : status.activity
    }
}

/// A one-tap cheer from a friend: one emoji from a fixed set, never free text.
public struct FriendCheer: Codable, Equatable, Sendable {
    /// The sender's member id.
    public var from: String
    public var emoji: String
    /// Epoch milliseconds (server clock).
    public var at: Int64

    /// Matches the relay's list; anything else is refused there and ignored here.
    public static let emoji = ["👏", "🔥", "💪", "🎉"]
    /// The relay accepts one cheer per sender to the same friend in this window.
    public static let gap: TimeInterval = 30

    public init(from: String, emoji: String, at: Int64) {
        self.from = from
        self.emoji = emoji
        self.at = at
    }
}

/// The relay's reply to a presence update.
public struct FriendRoom: Codable, Equatable, Sendable {
    public var members: [FriendMember]
    public var serverTime: Int64
    /// Cheers sent to this Mac since its last update. Nil from relays that predate cheers.
    public var cheers: [FriendCheer]?

    public init(members: [FriendMember], serverTime: Int64, cheers: [FriendCheer]? = nil) {
        self.members = members
        self.serverTime = serverTime
        self.cheers = cheers
    }

    public var serverDate: Date { Date(timeIntervalSince1970: TimeInterval(serverTime) / 1000) }
}
