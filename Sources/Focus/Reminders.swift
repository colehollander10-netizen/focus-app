#if canImport(AppKit)
import FocusCore
import Foundation
import SwiftUI

enum Reminder: Equatable {
    case lastMinute, undo(String), away(TimeInterval), returning(String), eyes
}

/// Only offer to exclude seconds actually counted as away. Keep each round separate
/// so an absence spanning a break never deducts break time or an earlier absence.
struct AwayReview {
    var logged: [UUID: TimeInterval] = [:]
    var activeStart: Date?
    var active: TimeInterval = 0
    var total: TimeInterval { logged.values.reduce(active, +) }

    mutating func add(_ seconds: TimeInterval, started: Date?) {
        if started != activeStart { active = 0; activeStart = started }
        active += seconds
    }

    mutating func finished(_ record: RoundRecord) {
        guard record.startedAt == activeStart else { return }
        logged[record.id] = min(active, record.awaySeconds, record.focusSeconds)
        active = 0
    }
}

struct ReminderCard: View {
    @EnvironmentObject var model: AppModel
    let reminder: Reminder

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: icon)
                    .font(Theme.title)
                    .lineLimit(2)
                Spacer()
                CircleIconButton(systemName: "xmark", size: 22, iconSize: 10, help: "Dismiss") {
                    model.dismissReminder()
                }
            }
            HStack {
                switch reminder {
                case .lastMinute:
                    CapsuleButton(title: "+5 min", prominent: true, height: 28) { model.extendFocus() }
                        .help(model.extensionPreview)
                    CapsuleButton(title: "Break now", systemName: "cup.and.saucer.fill", height: 28) { model.takeBreakNow() }
                case .undo:
                    CapsuleButton(title: "Undo", systemName: "arrow.uturn.backward", height: 28) { model.restoreRound() }
                case .away:
                    CapsuleButton(title: "Count it", height: 28) { model.dismissReminder() }
                    CapsuleButton(title: "Exclude time", height: 28) { model.excludeAway() }
                case .eyes:
                    CapsuleButton(title: "Skip this rest", height: 28) { model.skipEyeRest() }
                case .returning:
                    EmptyView()
                }
            }
        }
        .foregroundStyle(Theme.primaryText)
        .padding(Theme.panelPadding)
        .frame(width: Theme.panelWidth)
        .glassSurface(cornerRadius: 18)
    }

    private var title: String {
        switch reminder {
        case .lastMinute: return "Less than a minute until your break"
        case .undo(let text): return text
        case .away(let seconds): return "Count \(TimeText.short(seconds)) away as focus time?"
        case .returning(let task): return "Back to \(task)"
        case .eyes: return "Eye rest in a few seconds"
        }
    }

    private var icon: String {
        switch reminder {
        case .eyes: return "eye"
        case .lastMinute: return "cup.and.saucer"
        case .undo: return "checkmark.circle"
        case .returning: return "scope"
        case .away: return "moon"
        }
    }
}
#endif
