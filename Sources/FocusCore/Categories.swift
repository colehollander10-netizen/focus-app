import Foundation

/// How an app or site relates to focus.
public enum AppCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case focus
    case neutral
    case distracting

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .focus: return "Focus"
        case .neutral: return "Neutral"
        case .distracting: return "Distracting"
        }
    }
}

public enum RuleKind: String, Codable, Sendable, CaseIterable {
    case app
    case domain
}

/// A user-editable classification of an app (by bundle id) or a website (by domain).
public struct CategoryRule: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kind: RuleKind
    /// Bundle identifier for apps, bare domain (e.g. "x.com") for sites.
    public var pattern: String
    public var displayName: String
    public var category: AppCategory

    public init(id: UUID = UUID(), kind: RuleKind, pattern: String, displayName: String, category: AppCategory) {
        self.id = id
        self.kind = kind
        self.pattern = kind == .domain ? DomainNames.normalize(pattern) : pattern
        self.displayName = displayName
        self.category = category
    }

    public static func app(_ bundleID: String, _ name: String, _ category: AppCategory) -> CategoryRule {
        CategoryRule(kind: .app, pattern: bundleID, displayName: name, category: category)
    }

    public static func domain(_ domain: String, _ category: AppCategory) -> CategoryRule {
        CategoryRule(kind: .domain, pattern: domain, displayName: DomainNames.displayName(for: domain), category: category)
    }

    /// Bump when `addedInV2`-style lists are added, so existing users get the new rules once.
    public static let defaultsVersion = 2

    /// Rules added after the first release: social media and shopping.
    public static let addedInV2: [CategoryRule] = [
        .domain("linkedin.com", .distracting),
        .domain("threads.net", .distracting),
        .domain("threads.com", .distracting),
        .domain("bsky.app", .distracting),
        .domain("snapchat.com", .distracting),
        .domain("pinterest.com", .distracting),
        .domain("tumblr.com", .distracting),
        .domain("messenger.com", .distracting),
        .domain("discord.com", .distracting),
        .domain("9gag.com", .distracting),
        .domain("amazon.com", .distracting),
        .domain("ebay.com", .distracting),
        .domain("etsy.com", .distracting),
        .domain("walmart.com", .distracting),
        .domain("target.com", .distracting),
        .domain("bestbuy.com", .distracting),
        .domain("temu.com", .distracting),
        .domain("shein.com", .distracting),
        .domain("aliexpress.com", .distracting),
        .domain("costco.com", .distracting),
        .domain("nike.com", .distracting),
        .domain("stockx.com", .distracting),
        .domain("craigslist.org", .distracting),
        .domain("wayfair.com", .distracting),
        .domain("zara.com", .distracting),
        .app("com.apple.AppStore", "App Store", .distracting),
    ]

    public static let defaults: [CategoryRule] = v1Defaults + addedInV2

    public static let v1Defaults: [CategoryRule] = [
        // Distracting sites
        .domain("x.com", .distracting),
        .domain("twitter.com", .distracting),
        .domain("youtube.com", .distracting),
        .domain("reddit.com", .distracting),
        .domain("facebook.com", .distracting),
        .domain("instagram.com", .distracting),
        .domain("tiktok.com", .distracting),
        .domain("netflix.com", .distracting),
        .domain("twitch.tv", .distracting),
        .domain("news.ycombinator.com", .distracting),
        // Focus sites
        .domain("github.com", .focus),
        .domain("vercel.com", .focus),
        .domain("claude.ai", .focus),
        .domain("developer.apple.com", .focus),
        .domain("stackoverflow.com", .focus),
        .domain("linear.app", .focus),
        .domain("notion.so", .focus),
        .domain("figma.com", .focus),
        // Distracting apps
        .app("com.apple.MobileSMS", "Messages", .distracting),
        .app("com.hnc.Discord", "Discord", .distracting),
        .app("com.apple.TV", "TV", .distracting),
        .app("com.apple.news", "News", .distracting),
        .app("com.apple.Music", "Music", .neutral),
        .app("com.spotify.client", "Spotify", .neutral),
        // Focus apps
        .app("com.apple.dt.Xcode", "Xcode", .focus),
        .app("com.apple.Terminal", "Terminal", .focus),
        .app("com.googlecode.iterm2", "iTerm", .focus),
        .app("dev.warp.Warp-Stable", "Warp", .focus),
        .app("com.mitchellh.ghostty", "Ghostty", .focus),
        .app("com.microsoft.VSCode", "Visual Studio Code", .focus),
        .app("com.todesktop.230313mzl4w4u92", "Cursor", .focus),
        .app("dev.zed.Zed", "Zed", .focus),
        .app("com.anthropic.claudefordesktop", "Claude", .focus),
        .app("com.t3tools.t3code", "T3 Code", .focus),
        .app("com.openai.codex", "Codex", .focus),
        .app("com.openai.chat", "ChatGPT", .focus),
        .app("md.obsidian", "Obsidian", .focus),
        .app("com.figma.Desktop", "Figma", .focus),
        .app("com.linear", "Linear", .focus),
        .app("notion.id", "Notion", .focus),
        .app("com.apple.Notes", "Notes", .focus),
    ]
}

/// Resolves a usage key to a category using the user's rules.
/// Domain rules win over app rules; anything unmatched is neutral (which still counts as focused).
public struct Categorizer: Sendable {
    public var rules: [CategoryRule]

    private var appRules: [String: AppCategory]
    private var domainRules: [String: AppCategory]

    public init(rules: [CategoryRule]) {
        self.rules = rules
        var apps: [String: AppCategory] = [:]
        var domains: [String: AppCategory] = [:]
        for rule in rules {
            switch rule.kind {
            case .app: apps[rule.pattern.lowercased()] = rule.category
            case .domain: domains[DomainNames.normalize(rule.pattern)] = rule.category
            }
        }
        self.appRules = apps
        self.domainRules = domains
    }

    public func category(for key: UsageKey) -> AppCategory {
        if let domain = key.domain, let c = category(forDomain: domain) { return c }
        return appRules[key.bundleID.lowercased()] ?? .neutral
    }

    /// Most specific matching domain rule: "mail.google.com" checks "mail.google.com", then "google.com".
    public func category(forDomain domain: String) -> AppCategory? {
        var candidate = DomainNames.normalize(domain)
        while !candidate.isEmpty {
            if let c = domainRules[candidate] { return c }
            guard let dot = candidate.firstIndex(of: ".") else { break }
            candidate = String(candidate[candidate.index(after: dot)...])
            if !candidate.contains(".") { break } // don't match bare TLDs
        }
        return nil
    }
}

/// Focus percentage: time not spent on distracting apps/sites over total tracked time.
public struct FocusBreakdown: Equatable, Sendable {
    public var focused: TimeInterval
    public var distracting: TimeInterval

    public init(focused: TimeInterval = 0, distracting: TimeInterval = 0) {
        self.focused = focused
        self.distracting = distracting
    }

    public var total: TimeInterval { focused + distracting }

    /// 0...1; 1 when nothing has been tracked yet.
    public var fraction: Double { total > 0 ? focused / total : 1 }

    public var percent: Int { Int((fraction * 100).rounded()) }

    public static func of(_ entries: [UsageEntry], using categorizer: Categorizer) -> FocusBreakdown {
        var b = FocusBreakdown()
        for e in entries {
            if categorizer.category(for: e.key) == .distracting { b.distracting += e.seconds } else { b.focused += e.seconds }
        }
        return b
    }

    public static func + (lhs: FocusBreakdown, rhs: FocusBreakdown) -> FocusBreakdown {
        FocusBreakdown(focused: lhs.focused + rhs.focused, distracting: lhs.distracting + rhs.distracting)
    }
}

/// Tracks continuous time on a distracting app and decides when to nudge.
public struct DistractionMonitor: Sendable {
    public enum Level: Equatable, Sendable {
        case focused
        /// On a distracting app, but under the threshold.
        case drifting(seconds: TimeInterval)
        /// On a distracting app for at least the threshold.
        case distracted(seconds: TimeInterval)
    }

    public var threshold: TimeInterval
    public private(set) var distractedSince: Date?

    public init(threshold: TimeInterval = 20) {
        self.threshold = threshold
    }

    public mutating func update(isDistracting: Bool, at now: Date) -> Level {
        guard isDistracting else {
            distractedSince = nil
            return .focused
        }
        let since = distractedSince ?? now
        distractedSince = since
        let seconds = now.timeIntervalSince(since)
        return seconds >= threshold ? .distracted(seconds: seconds) : .drifting(seconds: seconds)
    }

    public mutating func reset() { distractedSince = nil }
}
