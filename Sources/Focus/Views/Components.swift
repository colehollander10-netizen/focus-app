#if canImport(AppKit)
import AppKit
import SwiftUI
import FocusCore

// MARK: - Glass background

/// NSVisualEffectView that stays "active" even when its window isn't key (non-activating panels never are).
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = true
        view.maskImage = Self.mask(cornerRadius: cornerRadius)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.maskImage = Self.mask(cornerRadius: cornerRadius)
    }

    /// Stretchable rounded-rect mask; the cap insets keep the corners crisp at any size.
    static func mask(cornerRadius: CGFloat) -> NSImage? {
        guard cornerRadius > 0 else { return nil }
        let edge = cornerRadius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }
}

/// Liquid Glass surface (macOS 26+), with a blurred-material fallback for older systems.
struct GlassSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    var palette: GlassPalette = .graphite
    var cornerRadius: CGFloat
    var tint: Color = .clear
    var borderColor: Color = Theme.hairline
    var shadow = true

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if opaque {
            content.background(shape.fill(palette.glass))
                .background(shape.fill(Color(white: 0.1)))
                .overlay(shape.strokeBorder(.white.opacity(0.3), lineWidth: 1))
        } else if #available(macOS 26.0, *) {
            content
                // State color as a wash over the glass: the glass tint alone is too subtle.
                .background(shape.fill(tint))
                // Dark glass tint (Apple's guidance: tint the glass, don't paint under it) keeps white text
                // readable on bright wallpapers.
                .glassEffect(.regular.tint(contrast == .increased ? .black.opacity(0.8) : palette.glass), in: shape)
                .overlay(shape.strokeBorder(borderColor, lineWidth: borderColor == Theme.hairline ? 0.5 : 1))
                .shadow(color: .black.opacity(shadow ? 0.28 : 0), radius: 22, x: 0, y: 12)
        } else {
            content
                .background(
                    ZStack {
                        VisualEffectBackground(material: .hudWindow, cornerRadius: cornerRadius)
                        shape.fill(LinearGradient(
                            colors: [Color(white: 0.24).opacity(0.78), Color(white: 0.13).opacity(0.86)],
                            startPoint: .top, endPoint: .bottom))
                        shape.fill(palette.glass)
                        shape.fill(tint)
                        shape.fill(LinearGradient(colors: [Color.white.opacity(0.07), .clear], startPoint: .top, endPoint: .center))
                    }
                    .clipShape(shape)
                )
                .overlay(shape.strokeBorder(borderColor, lineWidth: 1))
                .shadow(color: .black.opacity(shadow ? 0.45 : 0), radius: 18, x: 0, y: 10)
        }
    }
}

extension View {
    func glassSurface(cornerRadius: CGFloat, tint: Color = .clear, border: Color = Theme.hairline, shadow: Bool = true, palette: GlassPalette = .graphite) -> some View {
        modifier(GlassSurface(palette: palette, cornerRadius: cornerRadius, tint: tint, borderColor: border, shadow: shadow))
    }
}

// MARK: - Buttons

/// Circular icon button with hover/press feedback.
struct CircleIconButton: View {
    var systemName: String
    var size: CGFloat = 28
    var iconSize: CGFloat? = nil
    var filled = true
    var foreground: Color = .white
    /// A solid fill instead of the translucent one, for the primary control.
    var background: Color? = nil
    var help: String? = nil
    var action: () -> Void

    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _hovering = SwiftUICore.State(wrappedValue: false)
    private var hovering: Bool { get { _hovering.wrappedValue } nonmutating set { _hovering.wrappedValue = newValue } }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize ?? size * 0.42, weight: .semibold))
                .foregroundStyle(foreground)
                .frame(width: size, height: size)
                .background(Circle().fill(fill))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .help(help ?? "")
        .accessibilityLabel(Text(help ?? systemName))
    }

    private var fill: Color {
        if let background { return background.opacity(hovering ? 0.85 : 1) }
        if filled { return hovering ? Theme.fillHover : Theme.fill }
        return hovering ? Theme.fill : .clear
    }
}

/// Capsule button with icon + label.
struct CapsuleButton: View {
    var title: String
    var systemName: String?
    var prominent = false
    var tint: Color = .white
    var height: CGFloat = 36
    var action: () -> Void

    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _hovering = SwiftUICore.State(wrappedValue: false)
    private var hovering: Bool { get { _hovering.wrappedValue } nonmutating set { _hovering.wrappedValue = newValue } }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemName {
                    Image(systemName: systemName).font(.system(size: height <= 30 ? 9 : 11, weight: .bold))
                }
                Text(title).font(Theme.text(height <= 30 ? 12 : 13, .semibold))
            }
            .foregroundStyle(prominent ? Color.black : tint)
            .padding(.horizontal, height <= 30 ? 12 : 14)
            .frame(height: height)
            .background(
                Capsule().fill(prominent ? AnyShapeStyle(tint.opacity(hovering ? 0.88 : 1)) : AnyShapeStyle(hovering ? Theme.fillHover : Theme.fill))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .brightness(configuration.isPressed ? 0.06 : 0)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Row-style hover highlight for list items.
struct HoverHighlight: ViewModifier {
    var cornerRadius: CGFloat = 6
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _hovering = SwiftUICore.State(wrappedValue: false)
    private var hovering: Bool { get { _hovering.wrappedValue } nonmutating set { _hovering.wrappedValue = newValue } }

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(hovering ? Theme.fill : Color.clear))
            .onHover { h in withAnimation(.easeOut(duration: 0.1)) { hovering = h } }
    }
}

extension View {
    func hoverHighlight(cornerRadius: CGFloat = 6) -> some View { modifier(HoverHighlight(cornerRadius: cornerRadius)) }
}

// MARK: - Progress

/// Rounds indicator for the pill: ● done, ▬ current (fills with progress), • upcoming.
struct RoundDots: View {
    var total: Int
    var completed: Int
    var currentProgress: Double
    var inFocus: Bool
    var accent: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(total, 1), id: \.self) { i in
                if i < completed {
                    Circle().fill(Color.white.opacity(0.92)).frame(width: 6, height: 6)
                } else if i == completed && inFocus {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.22))
                        Capsule().fill(Color.white)
                            .frame(width: max(6, 16 * currentProgress))
                    }
                    .frame(width: 16, height: 6)
                    .clipShape(Capsule())
                } else {
                    Circle().fill(Color.white.opacity(0.25)).frame(width: 5, height: 5)
                }
            }
        }
        .animation(Theme.spring, value: completed)
    }
}

/// The panel's segmented bar: done = solid white, current = partially filled, upcoming = dim.
struct SegmentedProgressBar: View {
    var total: Int
    var completed: Int
    var currentProgress: Double
    var inFocus: Bool

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(total, 1), id: \.self) { i in
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule().fill(Color.white.opacity(0.9))
                            .frame(width: geo.size.width * fill(for: i))
                    }
                }
                .frame(height: 3)
                .clipShape(Capsule())
            }
        }
        .animation(.linear(duration: 0.5), value: currentProgress)
    }

    private func fill(for i: Int) -> Double {
        if i < completed { return 1 }
        if i == completed && inFocus { return min(max(currentProgress, 0), 1) }
        return 0
    }
}

/// Thin horizontal meter.
struct MeterBar: View {
    var fraction: Double
    var color: Color
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let clamped = CGFloat(min(max(fraction, 0), 1))
            let minWidth: CGFloat = fraction > 0 ? height : 0
            let width: CGFloat = max(minWidth, geo.size.width * clamped)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.10))
                Capsule().fill(color)
                    .frame(width: width)
            }
        }
        .frame(height: height)
        .animation(Theme.spring, value: fraction)
    }
}

/// Phase glyph with a progress ring, used in the pill.
struct PhaseGlyph: View {
    var phase: Phase
    var accent: Color
    var progress: Double
    var size: CGFloat = 26
    var warning = false
    var completed = false

    var body: some View {
        let accent = completed ? Theme.focusGreen : (warning ? Theme.warning : self.accent)
        ZStack {
            Circle().stroke(Color.white.opacity(0.14), lineWidth: 2.2)
            Circle()
                .trim(from: 0, to: max(0.001, progress))
                .stroke(accent, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.5), value: progress)
            Circle()
                .fill(LinearGradient(colors: [accent, accent.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                .padding(5)
            if let glyphName {
                Image(systemName: glyphName)
                    .font(.system(size: size * 0.3, weight: .heavy))
                    .foregroundStyle(.white)
            } else {
                Circle().fill(.white).frame(width: size * 0.2, height: size * 0.2)
            }
        }
        .frame(width: size, height: size)
    }

    /// nil draws the app's center dot.
    private var glyphName: String? {
        if completed { return "checkmark" }
        if warning { return "exclamationmark" }
        switch phase {
        case .focus: return nil
        case .shortBreak: return "cup.and.saucer.fill"
        case .longBreak: return "leaf.fill"
        }
    }
}

// MARK: - App icons

/// Real app icons via NSWorkspace, cached by bundle id.
@MainActor
final class AppIconCache {
    static let shared = AppIconCache()
    private var cache: [String: NSImage] = [:]

    func icon(for bundleID: String) -> NSImage {
        if let hit = cache[bundleID] { return hit }
        let image: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        }
        image.size = NSSize(width: 64, height: 64)
        cache[bundleID] = image
        return image
    }

    func appName(for bundleID: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let bundle = Bundle(url: url)
        let name = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
        return name ?? url.deletingPathExtension().lastPathComponent
    }
}

/// App icon, or for websites the site's logo (a colored monogram until it loads).
struct UsageIcon: View {
    var key: UsageKey
    var name: String
    var size: CGFloat = 22
    @ObservedObject private var favicons = FaviconStore.shared

    var body: some View {
        if let domain = key.domain {
            siteTile(domain)
        } else {
            Image(nsImage: AppIconCache.shared.icon(for: key.bundleID))
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        }
    }

    /// The site's logo: app-style icons edge to edge, transparent logos inset on a light tile.
    /// A colored monogram shows until it loads, or if the site has no usable icon.
    @ViewBuilder
    private func siteTile(_ domain: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        if let icon = favicons.icon(for: domain) {
            Group {
                if icon.fullBleed {
                    Image(nsImage: icon.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(nsImage: icon.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .padding(size * 0.16)
                        .background(Color(white: 0.97))
                }
            }
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
            .transition(.opacity)
        } else {
            shape
                .fill(Self.color(for: domain).gradient)
                .frame(width: size, height: size)
                .overlay(
                    Text(String(name.prefix(1)).uppercased())
                        .font(.system(size: size * 0.5, weight: .bold))
                        .foregroundStyle(.white)
                )
        }
    }

    static func color(for domain: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.35, green: 0.47, blue: 0.95), Color(red: 0.62, green: 0.40, blue: 0.92),
            Color(red: 0.93, green: 0.36, blue: 0.53), Color(red: 0.20, green: 0.66, blue: 0.80),
            Color(red: 0.95, green: 0.55, blue: 0.20), Color(red: 0.30, green: 0.70, blue: 0.45),
            Color(red: 0.45, green: 0.45, blue: 0.50),
        ]
        if domain == "x.com" || domain == "twitter.com" { return Color(white: 0.12) }
        if domain.hasSuffix("vercel.com") { return Color(white: 0.05) }
        var hash: UInt32 = 5381
        for byte in domain.utf8 { hash = (hash &* 33) &+ UInt32(byte) }
        return palette[Int(hash % UInt32(palette.count))]
    }
}

/// Small dot used before app rows.
struct CategoryDot: View {
    var category: AppCategory
    var body: some View {
        Circle().fill(Theme.color(for: category)).frame(width: 5, height: 5)
    }
}
#endif
