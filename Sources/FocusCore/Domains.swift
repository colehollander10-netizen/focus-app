import Foundation

/// Domain parsing and friendly names for websites.
public enum DomainNames {
    /// Lowercase, trim, strip scheme/path/port and a leading "www." / "m." / "mobile.".
    public static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let range = s.range(of: "://") { s = String(s[range.upperBound...]) }
        if let slash = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { s = String(s[..<slash]) }
        if let at = s.lastIndex(of: "@") { s = String(s[s.index(after: at)...]) }
        if let colon = s.firstIndex(of: ":") { s = String(s[..<colon]) }
        while s.hasSuffix(".") { s.removeLast() }
        for prefix in ["www.", "m.", "mobile."] where s.hasPrefix(prefix) && s.dropFirst(prefix.count).contains(".") {
            s = String(s.dropFirst(prefix.count))
            break
        }
        return s
    }

    /// Host of a browser URL, or nil for non-web URLs (about:, file:, chrome://, blank).
    public static func domain(fromURL urlString: String) -> String? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return nil }
        let host: String
        if let url = URL(string: trimmed), let h = url.host, !h.isEmpty {
            host = h
        } else {
            host = trimmed
        }
        let normalized = normalize(host)
        return normalized.isEmpty ? nil : normalized
    }

    private static let known: [String: String] = [
        "x.com": "X (Twitter)",
        "twitter.com": "X (Twitter)",
        "vercel.com": "Vercel",
        "github.com": "GitHub",
        "gitlab.com": "GitLab",
        "youtube.com": "YouTube",
        "youtu.be": "YouTube",
        "reddit.com": "Reddit",
        "facebook.com": "Facebook",
        "instagram.com": "Instagram",
        "tiktok.com": "TikTok",
        "netflix.com": "Netflix",
        "twitch.tv": "Twitch",
        "news.ycombinator.com": "Hacker News",
        "linkedin.com": "LinkedIn",
        "claude.ai": "Claude",
        "anthropic.com": "Anthropic",
        "chatgpt.com": "ChatGPT",
        "openai.com": "OpenAI",
        "google.com": "Google",
        "mail.google.com": "Gmail",
        "docs.google.com": "Google Docs",
        "drive.google.com": "Google Drive",
        "calendar.google.com": "Google Calendar",
        "meet.google.com": "Google Meet",
        "stackoverflow.com": "Stack Overflow",
        "developer.apple.com": "Apple Developer",
        "linear.app": "Linear",
        "notion.so": "Notion",
        "figma.com": "Figma",
        "slack.com": "Slack",
        "app.slack.com": "Slack",
        "discord.com": "Discord",
        "amazon.com": "Amazon",
        "wikipedia.org": "Wikipedia",
        "en.wikipedia.org": "Wikipedia",
        "localhost": "localhost",
        "cloudflare.com": "Cloudflare",
        "dash.cloudflare.com": "Cloudflare",
        "supabase.com": "Supabase",
        "stripe.com": "Stripe",
        "dashboard.stripe.com": "Stripe",
        "medium.com": "Medium",
        "substack.com": "Substack",
        "threads.net": "Threads",
        "bsky.app": "Bluesky",
    ]

    /// "x.com" → "X (Twitter)", "vercel.com" → "Vercel", "foo.example.co" → "Example".
    public static func displayName(for domain: String) -> String {
        let d = normalize(domain)
        if let name = known[d] { return name }
        // Try parent domains ("gist.github.com" → GitHub).
        var parts = d.split(separator: ".").map(String.init)
        while parts.count > 2 {
            parts.removeFirst()
            if let name = known[parts.joined(separator: ".")] { return name }
        }
        // Fallback: second-level label, capitalized. Handles "co.uk"-style suffixes loosely.
        let labels = d.split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return d.isEmpty ? "Website" : d }
        var label = labels[labels.count - 2]
        if ["co", "com", "org", "net", "ac", "gov"].contains(label) && labels.count >= 3 {
            label = labels[labels.count - 3]
        }
        return label.prefix(1).uppercased() + label.dropFirst()
    }
}

/// Browsers whose active tab URL we can read via AppleScript.
public enum Browser: String, CaseIterable, Sendable {
    case safari = "com.apple.Safari"
    case safariPreview = "com.apple.SafariTechnologyPreview"
    case chrome = "com.google.Chrome"
    case chromeBeta = "com.google.Chrome.beta"
    case arc = "company.thebrowser.Browser"
    case dia = "company.thebrowser.dia"
    case brave = "com.brave.Browser"
    case edge = "com.microsoft.edgemac"
    case chromium = "org.chromium.Chromium"
    case vivaldi = "com.vivaldi.Vivaldi"

    public init?(bundleID: String) {
        self.init(rawValue: bundleID)
    }

    public var displayName: String {
        switch self {
        case .safari: return "Safari"
        case .safariPreview: return "Safari Technology Preview"
        case .chrome: return "Google Chrome"
        case .chromeBeta: return "Google Chrome Beta"
        case .arc: return "Arc"
        case .dia: return "Dia"
        case .brave: return "Brave"
        case .edge: return "Microsoft Edge"
        case .chromium: return "Chromium"
        case .vivaldi: return "Vivaldi"
        }
    }

    /// AppleScript that returns the URL of the frontmost tab, or "" if there is no window.
    public var activeTabScript: String {
        switch self {
        case .safari, .safariPreview:
            return """
            tell application id "\(rawValue)"
                if (count of windows) is 0 then return ""
                return URL of current tab of front window
            end tell
            """
        default:
            return """
            tell application id "\(rawValue)"
                if (count of windows) is 0 then return ""
                return URL of active tab of front window
            end tell
            """
        }
    }

    /// AppleScript that closes the frontmost tab (used by the distraction nudge).
    public var closeActiveTabScript: String {
        switch self {
        case .safari, .safariPreview:
            return """
            tell application id "\(rawValue)"
                if (count of windows) is 0 then return
                close current tab of front window
            end tell
            """
        default:
            return """
            tell application id "\(rawValue)"
                if (count of windows) is 0 then return
                close active tab of front window
            end tell
            """
        }
    }
}
