#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// Today's focus score on top, the apps and sites from this session below. No nested card: rows sit on the panel.
struct SessionTabView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let today = model.todayBreakdown
        let entries = model.sessionEntries
        let total = entries.reduce(0) { $0 + $1.seconds }

        if model.engine.isFresh {
            DailyPlan()
        } else {
            sessionContent(today: today, entries: entries, total: total)
        }
    }

    private func sessionContent(today: FocusBreakdown, entries: [UsageEntry], total: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                if model.settings.trackApps && (today.total > 0 || !entries.isEmpty) {
                    FocusScoreHeader(breakdown: today, isAway: model.isAway)
                        .padding(.horizontal, 2)
                        .padding(.bottom, 8)
                    Rectangle().fill(Theme.hairline).frame(height: 0.5)
                }

                if !model.settings.trackApps {
                    EmptyStateView(
                        systemName: "eye.slash",
                        title: "App tracking is off",
                        message: "The timer works without recording apps or sites.",
                        action: ("Tracking settings…", { SettingsWindowController.shared.show(pane: .tracking) }))
                        .padding(.bottom, 24)
                } else if entries.isEmpty {
                    EmptyStateView(
                        systemName: "dot.radiowaves.left.and.right",
                        title: "Watching this round",
                        message: "Apps and sites you use during focus rounds show up here. Right-click one to mark it Focus or Distracting.")
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            let groups = UsageGroups(entries, live: model.isAway ? nil : model.currentActivity?.key)
                            ForEach(groups.main) { entry in
                                AppUsageRow(
                                    entry: entry,
                                    total: total,
                                    category: model.category(for: entry.key))
                            }
                            if !groups.other.isEmpty {
                                OtherUsageRow(entries: groups.other, total: total)
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)

            if model.settings.trackApps && !model.deniedBrowsers.isEmpty && model.settings.trackBrowserDomains {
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
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(hasData ? "\(percent)% focused" : "No focus yet today")
                    .font(Theme.title.monospacedDigit())
                    .foregroundStyle(Theme.primaryText)
                    .contentTransition(.numericText())
                Spacer()
                if isAway {
                    Label("Away", systemImage: "moon.zzz.fill")
                        .font(Theme.captionMedium)
                        .foregroundStyle(Theme.secondaryText)
                }
                if hasData {
                    Text("Today")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
            if hasData {
                MeterBar(fraction: breakdown.fraction, color: color(for: percent), height: 4)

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
            Circle().fill(color).frame(width: 5, height: 5)
            Text(label)
                .font(Theme.caption)
                .foregroundStyle(Theme.tertiaryText)
        }
    }
}

struct AppUsageRow: View {
    @EnvironmentObject var model: AppModel
    var entry: UsageEntry
    var total: TimeInterval
    var category: AppCategory

    var body: some View {
        HStack(spacing: 8) {
            UsageIcon(key: entry.key, name: entry.displayName, size: Theme.rowIcon)
            Text(entry.displayName)
                .font(Theme.body)
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)
            // Only distractions get a mark; a dot on every focus app is noise.
            if category == .distracting {
                CategoryDot(category: category).help(category.title)
            }
            Spacer(minLength: 8)
            Text(TimeText.short(entry.seconds))
                .font(Theme.caption)
                .foregroundStyle(Theme.secondaryText)
            Text("\(percent)%")
                .font(Theme.caption)
                .foregroundStyle(Theme.tertiaryText)
                .frame(width: 32, alignment: .trailing)
        }
        .padding(.horizontal, 6)
        .frame(height: Theme.rowHeight)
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
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Theme.tertiaryText)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: Theme.rowIcon)
                Text("Other")
                    .font(Theme.body)
                    .foregroundStyle(Theme.secondaryText)
                Text("\(entries.count) under a minute")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(TimeText.short(seconds))
                    .font(Theme.caption)
                    .foregroundStyle(Theme.secondaryText)
                Text("\(total > 0 ? Int((seconds / total * 100).rounded()) : 0)%")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(width: 32, alignment: .trailing)
            }
            .padding(.horizontal, 6)
            .frame(height: Theme.rowHeight)
            .contentShape(Rectangle())
            .hoverHighlight()
            .onTapGesture { withAnimation(Theme.quickSpring) { expanded.toggle() } }
            .help(entries.map(\.displayName).joined(separator: ", "))

            if expanded {
                VStack(spacing: 0) {
                    ForEach(entries) { entry in
                        AppUsageRow(entry: entry, total: total, category: model.category(for: entry.key))
                    }
                }
                .padding(.leading, 12)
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
    /// Optional button under the message: title and action.
    var action: (String, () -> Void)? = nil

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(Theme.tertiaryText)
                .padding(.bottom, 2)
            Text(title)
                .font(Theme.bodyMedium)
                .foregroundStyle(Theme.primaryText)
            Text(message)
                .font(Theme.text(12))
                .foregroundStyle(.white.opacity(0.68))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 240)
            if let action {
                CapsuleButton(title: action.0, height: 24, action: action.1)
                    .padding(.top, 6)
            }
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
        .padding(8)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.warning.opacity(0.12)))
    }
}
#endif
