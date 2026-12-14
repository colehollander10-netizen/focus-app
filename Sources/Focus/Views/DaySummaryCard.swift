#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// A self-contained card of one day's focus: time, score, rounds and top apps. Rendered to an image
/// for pasting into Slack or anywhere else, so it uses only plain SwiftUI (no glass, no AppKit views).
struct DaySummaryCard: View {
    var day: Date
    var summary: StatsSummary
    var categorizer: Categorizer

    static let width: CGFloat = 360

    var body: some View {
        let hasScore = summary.breakdown.total > 0
        let top = Array(summary.topApps.prefix(4))
        let topTotal = top.reduce(0) { $0 + $1.seconds }
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 7) {
                Image(systemName: "scope")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.focusGreen)
                Text("Focus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
            }

            HStack(alignment: .firstTextBaseline, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(TimeText.short(summary.focusSeconds))
                        .font(.system(size: 34, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                    Text("focused")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                stat(hasScore ? "\(summary.breakdown.percent)%" : "–", "score", color: hasScore ? scoreColor : .white)
                    .padding(.trailing, 22)
                stat("\(summary.rounds)", summary.rounds == 1 ? "round" : "rounds", color: .white)
            }

            if hasScore {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.1))
                        Capsule().fill(scoreColor).frame(width: max(4, geo.size.width * summary.breakdown.fraction))
                    }
                }
                .frame(height: 4)
            }

            if !top.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Most used")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                    ForEach(top) { entry in
                        HStack(spacing: 9) {
                            UsageIcon(key: entry.key, name: entry.displayName, size: 18)
                            Text(entry.displayName)
                                .font(.system(size: 13))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if categorizer.category(for: entry.key) == .distracting {
                                Circle().fill(Theme.distracting).frame(width: 5, height: 5)
                            }
                            Spacer(minLength: 8)
                            Text(TimeText.short(entry.seconds))
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.7))
                            Text("\(topTotal > 0 ? Int((entry.seconds / topTotal * 100).rounded()) : 0)%")
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.4))
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                }
            }

            if summary.streakDays > 1 {
                Text("\(summary.streakDays)-day streak")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(22)
        .frame(width: Self.width)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.15), Color(white: 0.09)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
        )
        .environment(\.colorScheme, .dark)
    }

    private var scoreColor: Color {
        let p = summary.breakdown.percent
        if p >= 75 { return Theme.focusGreen }
        if p >= 50 { return Theme.warning }
        return Theme.distracting
    }

    private func stat(_ value: String, _ label: String, color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(value)
                .font(.system(size: 20, weight: .semibold).monospacedDigit())
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.5))
        }
    }
}

enum DaySummaryImage {
    /// Renders today's card at 2x and puts it on the clipboard as an image. Returns false if rendering failed.
    @MainActor
    @discardableResult
    static func copyToday(from model: AppModel) -> Bool {
        let card = DaySummaryCard(day: model.now, summary: model.todaySummary, categorizer: model.settings.categorizer)
            // A transparent margin keeps the rounded corners clean when pasted on any background.
            .padding(1)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        guard let image = renderer.nsImage else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.writeObjects([image])
    }
}
#endif

#if canImport(AppKit)
/// "Copy image" with brief "Copied" feedback.
struct CopySummaryButton: View {
    @EnvironmentObject var model: AppModel
    var height: CGFloat = 28
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _copied = SwiftUICore.State(wrappedValue: false)
    private var copied: Bool { get { _copied.wrappedValue } nonmutating set { _copied.wrappedValue = newValue } }

    init(height: CGFloat = 28) { self.height = height }

    var body: some View {
        CapsuleButton(title: copied ? "Copied" : "Copy image", systemName: copied ? "checkmark" : "photo", height: height) {
            guard DaySummaryImage.copyToday(from: model) else { return }
            withAnimation(Theme.quickSpring) { copied = true }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                withAnimation(Theme.quickSpring) { copied = false }
            }
        }
        .fixedSize()
        .help("Copy an image of today's focus time, score and top apps, ready to paste")
    }
}
#endif
