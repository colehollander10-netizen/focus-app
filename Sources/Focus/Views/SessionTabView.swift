#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// One card: today's focus score on top, the apps and sites from this session below.
struct SessionTabView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let today = model.todayBreakdown
        let entries = model.sessionEntries
        let total = entries.reduce(0) { $0 + $1.seconds }

        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                FocusScoreHeader(breakdown: today, isAway: model.isAway)
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 10)

                if !model.settings.trackApps {
                    EmptyStateView(
                        systemName: "eye.slash",
                        title: "App tracking is off",
                        message: "Turn it on in Settings to see where your focus time goes.")
                } else if entries.isEmpty {
                    EmptyStateView(
                        systemName: model.engine.isFresh ? "play.circle" : "dot.radiowaves.left.and.right",
                        title: model.engine.isFresh ? "Start a round to begin" : "Watching this round",
                        message: "Apps and sites you use during focus rounds show up here. Right-click one to mark it Focus or Distracting.")
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            let groups = UsageGroups(entries, live: model.isAway ? nil : model.currentActivity?.key)
                            ForEach(groups.main) { entry in
                                AppUsageRow(
                                    entry: entry,
                                    total: total,
                                    category: model.category(for: entry.key),
                                    isLive: model.currentActivity?.key == entry.key && !model.isAway)
                            }
                            if !groups.other.isEmpty {
                                OtherUsageRow(entries: groups.other, total: total)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline))

            if !model.deniedBrowsers.isEmpty && model.settings.trackBrowserDomains {
                AutomationHint(browsers: model.deniedBrowsers) { model.retryBrowserPermissions() }
            }
        }
    }
}

/// "92% focused   today" with a meter and a focused/distracted legend.
struct FocusScoreHeader: View {
    var breakdown: FocusBreakdown
    var isAway: Bool

    var body: some View {
        let hasData = breakdown.total > 0
        let percent = breakdown.percent
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(hasData ? "\(percent)% focused" : "No focus yet")
                    .font(Theme.text(20, .semibold).monospacedDigit())
                    .foregroundStyle(Theme.primaryText)
                    .contentTransition(.numericText())
                Spacer()
                if isAway {
                    Label("Away", systemImage: "moon.zzz.fill")
                        .font(Theme.text(11, .semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.trailing, 6)
                }
                Text("today")
                    .font(Theme.text(13, .medium))
                    .foregroundStyle(Theme.tertiaryText)
            }
            MeterBar(fraction: hasData ? breakdown.fraction : 0, color: color(for: percent), height: 8)
            if hasData {
                HStack(spacing: 12) {
                    legend(color: color(for: percent), label: "Focused \(TimeText.short(breakdown.focused))")
                    if breakdown.distracting > 0 {
                        legend(color: Theme.distracting, label: "Distracted \(TimeText.short(breakdown.distracting))")
                    }
                }
            }
        }
        .animation(Theme.spring, value: percent)
    }

    private func color(for percent: Int) -> Color {
        if percent >= 75 { return Theme.focusGreen }
        if percent >= 50 { return Theme.warning }
        return Theme.distracting
    }

    private func legend(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(Theme.text(11, .medium).monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
        }
    }
}

struct AppUsageRow: View {
    @EnvironmentObject var model: AppModel
    var entry: UsageEntry
    var total: TimeInterval
    var category: AppCategory
    var isLive: Bool

    var body: some View {
        HStack(spacing: 10) {
            CategoryDot(category: category)
            UsageIcon(key: entry.key, name: entry.displayName, size: 22)
            Text(entry.displayName)
                .font(Theme.text(13, .medium))
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)
            if isLive {
                Circle()
                    .fill(Theme.accent(for: .focus))
                    .frame(width: 5, height: 5)
                    .help("Using now")
            }
            Spacer(minLength: 8)
            Text(TimeText.short(entry.seconds))
                .font(Theme.text(12.5, .medium).monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
            Text("\(percent)%")
                .font(Theme.text(12.5, .medium).monospacedDigit())
                .foregroundStyle(Theme.tertiaryText)
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .contentShape(Rectangle())
        .hoverHighlight()
        .contextMenu {
            Text(entry.key.domain ?? entry.key.bundleID)
            Divider()
            ForEach(AppCategory.allCases) { c in
                Button {
                    model.setCategory(c, for: entry)
                } label: {
                    if c == category { Label("Mark as \(c.title)", systemImage: "checkmark") } else { Text("Mark as \(c.title)") }
                }
            }
        }
    }

    private var percent: Int {
        total > 0 ? Int((entry.seconds / total * 100).rounded()) : 0
    }
}

/// Splits the list into rows worth showing and a folded "Other" group of short visits.
struct UsageGroups {
    static let threshold: TimeInterval = 60
    static let minimumRows = 3

    var main: [UsageEntry] = []
    var other: [UsageEntry] = []

    /// `entries` must be sorted longest first. Rows of a minute or more always show, and so does `live`.
    /// The list shows at least three rows, and a single short row is never folded on its own.
    init(_ entries: [UsageEntry], live: UsageKey?) {
        for entry in entries {
            if entry.seconds >= Self.threshold || entry.key == live || main.count < Self.minimumRows {
                main.append(entry)
            } else {
                other.append(entry)
            }
        }
        if other.count == 1 {
            main += other
            other = []
        }
    }
}

/// "Other · 6 apps and sites" with stacked icons. Click to expand.
struct OtherUsageRow: View {
    @EnvironmentObject var model: AppModel
    var entries: [UsageEntry]
    var total: TimeInterval
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _expanded = SwiftUICore.State(wrappedValue: false)
    private var expanded: Bool { get { _expanded.wrappedValue } nonmutating set { _expanded.wrappedValue = newValue } }

    var body: some View {
        let seconds = entries.reduce(0) { $0 + $1.seconds }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Circle().fill(Theme.tertiaryText.opacity(0.6)).frame(width: 7, height: 7)
                HStack(spacing: -9) {
                    ForEach(Array(entries.prefix(3).enumerated()), id: \.element.id) { index, entry in
                        UsageIcon(key: entry.key, name: entry.displayName, size: 20)
                            .zIndex(Double(3 - index))
                    }
                }
                .frame(width: 22 + CGFloat(min(entries.count, 3) - 1) * 11, alignment: .leading)
                Text("Other")
                    .font(Theme.text(13, .medium))
                    .foregroundStyle(Theme.primaryText)
                Text("\(entries.count) under a minute")
                    .font(Theme.text(12, .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.tertiaryText)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                Spacer(minLength: 8)
                Text(TimeText.short(seconds))
                    .font(Theme.text(12.5, .medium).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                Text("\(total > 0 ? Int((seconds / total * 100).rounded()) : 0)%")
                    .font(Theme.text(12.5, .medium).monospacedDigit())
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(width: 38, alignment: .trailing)
            }
            .padding(.horizontal, 8)
            .frame(height: 34)
            .contentShape(Rectangle())
            .hoverHighlight()
            .onTapGesture { withAnimation(Theme.quickSpring) { expanded.toggle() } }
            .help(entries.map(\.displayName).joined(separator: ", "))

            if expanded {
                VStack(spacing: 0) {
                    ForEach(entries) { entry in
                        AppUsageRow(entry: entry, total: total, category: model.category(for: entry.key), isLive: false)
                    }
                }
                .padding(.leading, 14)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .clipped()
    }
}

struct EmptyStateView: View {
    var systemName: String
    var title: String
    var message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemName)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Theme.tertiaryText)
            Text(title)
                .font(Theme.text(13, .semibold))
                .foregroundStyle(Theme.secondaryText)
            Text(message)
                .font(Theme.text(12))
                .foregroundStyle(Theme.tertiaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shown when the user denied Automation access for a browser.
struct AutomationHint: View {
    var browsers: [Browser]
    var retry: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
            Text("Allow Focus to read \(browsers.map(\.displayName).joined(separator: ", ")) tabs in Privacy › Automation.")
                .font(Theme.text(11, .medium))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("Open") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                    NSWorkspace.shared.open(url)
                }
                retry()
            }
            .buttonStyle(.plain)
            .font(Theme.text(11, .bold))
            .foregroundStyle(Theme.primaryText)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.warning.opacity(0.12)))
    }
}
#endif
