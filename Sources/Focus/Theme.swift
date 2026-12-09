#if canImport(AppKit)
import AppKit
import SwiftUI
import FocusCore

/// Colors, fonts and metrics shared by the pill, panel and settings.
enum Theme {
    static let tomato = Color(red: 1.00, green: 0.37, blue: 0.27)
    static let tomatoDeep = Color(red: 0.90, green: 0.22, blue: 0.18)
    static let breakTeal = Color(red: 0.25, green: 0.80, blue: 0.66)
    static let longBreakBlue = Color(red: 0.38, green: 0.64, blue: 1.00)
    static let focusGreen = Color(red: 0.19, green: 0.82, blue: 0.35)
    static let warning = Color(red: 1.00, green: 0.62, blue: 0.04)
    static let distracting = Color(red: 1.00, green: 0.42, blue: 0.24)
    static let angry = Color(red: 0.94, green: 0.20, blue: 0.20)

    // Color washes laid over the dark glass for alert states.
    static let glassWarn = Color(red: 1.00, green: 0.55, blue: 0.05).opacity(0.24)
    static let glassAngry = Color(red: 0.95, green: 0.15, blue: 0.15).opacity(0.34)
    static let glassGood = Color(red: 0.20, green: 0.80, blue: 0.40).opacity(0.16)
    static let neutralDot = Color.white.opacity(0.35)

    static let primaryText = Color.white
    static let secondaryText = Color.white.opacity(0.55)
    static let tertiaryText = Color.white.opacity(0.32)
    static let hairline = Color.white.opacity(0.10)
    static let fill = Color.white.opacity(0.07)
    static let fillHover = Color.white.opacity(0.13)

    // Panel metrics. Compact like a system menu-bar popover: one padding, one row height, one control radius.
    static let panelWidth: CGFloat = 340
    static let panelCorner: CGFloat = 20
    static let panelPadding: CGFloat = 14
    /// Fixed height of the tab content, so switching tabs never resizes the panel.
    static let tabContentHeight: CGFloat = 236
    static let rowHeight: CGFloat = 28
    static let rowIcon: CGFloat = 16
    static let controlRadius: CGFloat = 8
    static let pillHeight: CGFloat = 40
    /// Transparent margin around the content so SwiftUI shadows aren't clipped by the window.
    static let shadowInset: CGFloat = 26

    /// Springs fall back to a short fade-length ease when Reduce Motion is on.
    static var spring: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.84)
    }
    static var quickSpring: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.26, dampingFraction: 0.86)
    }
    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func accent(for phase: Phase) -> Color {
        switch phase {
        case .focus: return tomato
        case .shortBreak: return breakTeal
        case .longBreak: return longBreakBlue
        }
    }

    static func color(for category: AppCategory) -> Color {
        switch category {
        case .focus: return focusGreen
        case .neutral: return neutralDot
        case .distracting: return distracting
        }
    }

    /// Interface font: plain SF, like the rest of macOS.
    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    // Type scale for the panel. Hierarchy comes from opacity, not from bigger or bolder text.
    /// Section and card titles.
    static let title = text(13, .semibold)
    /// List rows and fields.
    static let body = text(12.5)
    static let bodyMedium = text(12.5, .medium)
    /// Times, counts, secondary labels.
    static let caption = text(11).monospacedDigit()
    static let captionMedium = text(11, .medium).monospacedDigit()
    /// Section headers inside a tab.
    static let sectionHeader = text(11, .semibold)
}
#endif
