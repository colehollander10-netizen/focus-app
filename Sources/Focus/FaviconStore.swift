#if canImport(AppKit)
import AppKit
import Combine

/// A site's logo, normalized to a 128 px bitmap.
struct SiteIcon {
    var image: NSImage
    /// Opaque corners: an app-style icon with its own background, shown edge to edge.
    /// Otherwise it is a transparent logo, shown inset on a light tile.
    var fullBleed: Bool
}

/// Real site logos for the Session list and the callout, cached on disk.
///
/// Lookup order, best first: the icons the site links in its own HTML (largest wins),
/// `/apple-touch-icon.png`, Google's favicon service (sends only the domain), then `/favicon.ico`.
/// The first image at least 64 px wide wins; if none is that big, the largest one found is used.
@MainActor
final class FaviconStore: ObservableObject {
    static let shared = FaviconStore()

    @Published private var icons: [String: SiteIcon] = [:]
    private var inFlight: Set<String> = []
    /// Domain → when it failed. Retried after an hour, not on every redraw.
    private var failedAt: [String: Date] = [:]
    private let directory: URL
    private let session: URLSession

    static let pixelSize = 128
    private static let maxBytes = 2_000_000
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        // v2: normalized 128 px bitmaps. The old folder held whatever size the site sent.
        directory = caches.appendingPathComponent("com.colehollander.focus/site-icons-v2", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: caches.appendingPathComponent("com.colehollander.focus/favicons"))
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.httpAdditionalHeaders = ["User-Agent": Self.userAgent]
        session = URLSession(configuration: config)
    }

    /// The icon if we have it; starts a background fetch otherwise.
    func icon(for rawDomain: String) -> SiteIcon? {
        guard let domain = Self.sanitize(rawDomain) else { return nil }
        if let hit = icons[domain] { return hit }
        if inFlight.contains(domain) { return nil }
        if let failed = failedAt[domain], Date().timeIntervalSince(failed) < 3600 { return nil }
        let file = directory.appendingPathComponent(domain + ".png")
        if let data = try? Data(contentsOf: file), let image = NSImage(data: data) {
            let icon = SiteIcon(image: image, fullBleed: Self.hasOpaqueCorners(image))
            icons[domain] = icon
            return icon
        }
        inFlight.insert(domain)
        Task { await fetch(domain, saveTo: file) }
        return nil
    }

    private func fetch(_ domain: String, saveTo file: URL) async {
        defer { inFlight.remove(domain) }
        var best: (bitmap: NSBitmapImageRep, pixels: Int)?
        for url in await candidates(for: domain) {
            guard let image = await download(url), let bitmap = Self.normalize(image), Self.hasInk(bitmap) else { continue }
            let pixels = Self.pixelWidth(of: image)
            if pixels > (best?.pixels ?? 0) { best = (bitmap, pixels) }
            if pixels >= 64 { break }
        }
        guard let bitmap = best?.bitmap, let png = bitmap.representation(using: .png, properties: [:]) else {
            failedAt[domain] = Date()
            return
        }
        try? png.write(to: file, options: .atomic)
        let image = NSImage(size: NSSize(width: Self.pixelSize, height: Self.pixelSize))
        image.addRepresentation(bitmap)
        icons[domain] = SiteIcon(image: image, fullBleed: Self.hasOpaqueCorners(image))
    }

    /// Google apps share one generic "G" favicon; use each product's own icon instead.
    private static let knownIcons: [String: String] = [
        "docs.google.com": "https://ssl.gstatic.com/docs/doclist/images/mediatype/icon_1_document_x128.png",
        "drive.google.com": "https://ssl.gstatic.com/images/branding/product/2x/drive_2020q4_48dp.png",
        "calendar.google.com": "https://ssl.gstatic.com/images/branding/product/2x/calendar_2020q4_48dp.png",
        "meet.google.com": "https://ssl.gstatic.com/images/branding/product/2x/meet_2020q4_48dp.png",
    ]

    private func candidates(for domain: String) async -> [URL] {
        if let known = Self.knownIcons[domain].flatMap(URL.init(string:)) { return [known] }
        var urls = await linkedIcons(for: domain)
        let fixed = [
            "https://\(domain)/apple-touch-icon.png",
            "https://t1.gstatic.com/faviconV2?client=SOCIAL&type=FAVICON&fallback_opts=TYPE,SIZE,URL&url=https://\(domain)&size=128",
            "https://\(domain)/favicon.ico",
        ]
        urls += fixed.compactMap(URL.init(string:))
        return urls
    }

    /// `<link rel="…icon…">` tags on the site's home page, largest first.
    private func linkedIcons(for domain: String) async -> [URL] {
        guard let page = URL(string: "https://\(domain)/"),
              let (data, response) = try? await session.data(from: page),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: data.prefix(Self.maxBytes), encoding: .utf8) ?? String(data: data.prefix(Self.maxBytes), encoding: .isoLatin1)
        else { return [] }
        let base = response.url ?? page
        var found: [(url: URL, score: Int)] = []
        let tagPattern = try! NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive])
        let range = NSRange(html.startIndex..., in: html)
        for match in tagPattern.matches(in: html, range: range) {
            guard let r = Range(match.range, in: html) else { continue }
            let tag = String(html[r])
            guard let rel = Self.attribute("rel", in: tag)?.lowercased(), rel.contains("icon"),
                  !rel.contains("mask-icon"),
                  let href = Self.attribute("href", in: tag), !href.hasPrefix("data:"),
                  let url = URL(string: href.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: base)?.absoluteURL,
                  url.scheme == "https"
            else { continue }
            let declared = Self.attribute("sizes", in: tag)?
                .split(separator: " ")
                .compactMap { Int($0.lowercased().split(separator: "x").first ?? "") }
                .max()
            let isSVG = url.pathExtension.lowercased() == "svg" || Self.attribute("type", in: tag)?.contains("svg") == true
            let score = declared ?? (isSVG ? 256 : rel.contains("apple-touch") ? 180 : 32)
            found.append((url, score))
        }
        return found.sorted { $0.score > $1.score }.prefix(3).map(\.url)
    }

    private func download(_ url: URL) async -> NSImage? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              data.count < Self.maxBytes,
              let image = NSImage(data: data),
              Self.pixelWidth(of: image) >= 16
        else { return nil }
        return image
    }

    // MARK: - Image helpers

    private static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag))
        else { return nil }
        for group in 1...3 {
            if let r = Range(match.range(at: group), in: tag) { return String(tag[r]) }
        }
        return nil
    }

    /// Largest bitmap width; vector images (SVG, PDF) count as sharp at any size.
    private static func pixelWidth(of image: NSImage) -> Int {
        let bitmaps = image.representations.map(\.pixelsWide).filter { $0 > 0 }
        if bitmaps.isEmpty { return image.size.width > 0 ? 256 : 0 }
        return bitmaps.max() ?? 0
    }

    /// Draws the image aspect-fit into a square 128 px bitmap so every icon renders the same way.
    private static func normalize(_ image: NSImage) -> NSBitmapImageRep? {
        let side = pixelSize
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = NSSize(width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        let size = image.size.width > 0 && image.size.height > 0 ? image.size : NSSize(width: side, height: side)
        let scale = CGFloat(side) / max(size.width, size.height)
        let w = size.width * scale, h = size.height * scale
        image.draw(in: NSRect(x: (CGFloat(side) - w) / 2, y: (CGFloat(side) - h) / 2, width: w, height: h),
                   from: .zero, operation: .copy, fraction: 1)
        return rep
    }

    /// False for images that would show nothing on a light tile: fully transparent, or white on transparent
    /// (some SVG favicons only draw in dark mode).
    private static func hasInk(_ rep: NSBitmapImageRep) -> Bool {
        var ink = 0
        let step = 4
        for y in stride(from: 0, to: rep.pixelsHigh, by: step) {
            for x in stride(from: 0, to: rep.pixelsWide, by: step) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0.3 else { continue }
                if min(c.redComponent, c.greenComponent, c.blueComponent) < 0.85 { ink += 1 }
            }
        }
        return ink >= 8
    }

    /// True when the four corner regions are opaque, as on an iOS-style app icon.
    private static func hasOpaqueCorners(_ image: NSImage) -> Bool {
        guard let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first
                ?? image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))
        else { return false }
        let w = rep.pixelsWide, h = rep.pixelsHigh
        guard w > 8, h > 8 else { return false }
        // Sample just inside each corner: rounded icons leave the very corner transparent.
        let inset = max(2, w / 10)
        let points = [(inset, inset), (w - 1 - inset, inset), (inset, h - 1 - inset), (w - 1 - inset, h - 1 - inset)]
        return points.allSatisfy { (rep.colorAt(x: $0.0, y: $0.1)?.alphaComponent ?? 0) > 0.9 }
    }

    /// Only plain host names: letters, digits, dots and hyphens. Anything else is refused.
    static func sanitize(_ domain: String) -> String? {
        let d = domain.lowercased()
        guard !d.isEmpty, d.count <= 253, !d.hasPrefix("."), !d.contains(".."),
              d.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }),
              d.contains(".")
        else { return nil }
        return d
    }
}
#endif
