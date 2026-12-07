#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// Focus score card + apps used this session.
struct SessionTabView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let today = model.todayBreakdown
        let entries = model.sessionEntries
        let total = entries.reduce(0) { $0 + $1.seconds }

        VStack(alignment: .leading, spacing: 12) {
            FocusScoreCard(breakdown: today, isAway: model.isAway)

            HStack {
                Text("This session")
                    .font(Theme.rounded(12, .semibold))
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                if total > 0 {
                    Text(TimeText.short(total))
                        .font(Theme.rounded(12, .medium).monospacedDigit())
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
            .padding(.horizontal, 4)

            if !model.settings.trackApps {
                EmptyStateView(
                    systemName: "eye.slash",
                    title: "App tracking is off",
                    message: "Turn it on in Settings to see where your focus time goes.")
            } else if entries.isEmpty {
                EmptyStateView(
                    systemName: "square.stack.3d.up",
                    title: model.engine.isFresh ? "Start a round to begin" : "Tracking your focus",
                    message: "Apps and sites you use during focus rounds show up here.")
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 1) {
                        ForEach(entries) { entry in
                            AppUsageRow(
                                entry: entry,
                                total: total,
                                category: model.category(for: entry.key),
                                isLive: model.currentActivity?.key == entry.key && !model.isAway)
                        }
                    }
                }
            }

            if !model.deniedBrowsers.isEmpty && model.settings.trackBrowserDomains {
                AutomationHint(browsers: model.deniedBrowsers) { model.retryBrowserPermissions() }
            }
        }
    }
}

struct FocusScoreCard: View {
    var breakdown: FocusBreakdown
    var isAway: Bool

    var body: some View {
        let percent = breakdown.percent
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(percent)% focused")
                    .font(Theme.rounded(15, .bold).monospacedDigit())
                    .foregroundStyle(Theme.primaryText)
                    .contentTransition(.numericText())
                Spacer()
                if isAway {
                    Label("Away", systemImage: "moon.zzz.fill")
                        .font(Theme.rounded(11, .semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.trailing, 6)
                }
                Text("today")
                    .font(Theme.rounded(12, .medium))
                    .foregroundStyle(Theme.tertiaryText)
            }
            MeterBar(fraction: breakdown.fraction, color: color(for: percent), height: 9)
            if breakdown.total > 0 {
                HStack(spacing: 12) {
                    legend(color: color(for: percent), label: "Focused \(TimeText.short(breakdown.focused))")
                    if breakdown.distracting > 0 {
                        legend(color: Theme.distracting, label: "Distracted \(TimeText.short(breakdown.distracting))")
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.fill))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline))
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
                .font(Theme.rounded(11, .medium).monospacedDigit())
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
                .font(Theme.rounded(13, .medium))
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
                .font(Theme.rounded(12.5, .medium).monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
            Text("\(percent)%")
                .font(Theme.rounded(12.5, .medium).monospacedDigit())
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
                .font(Theme.rounded(13, .semibold))
                .foregroundStyle(Theme.secondaryText)
            Text(message)
                .font(Theme.rounded(12))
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
                .font(Theme.rounded(11, .medium))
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
            .font(Theme.rounded(11, .bold))
            .foregroundStyle(Theme.primaryText)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.warning.opacity(0.12)))
    }
}
#endif
