#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// One fixed-height row under the header for the round's task:
/// idle → "What are you working on?" (Return starts the round), focus → the task with a Done button,
/// break → what's up next. Fixed height so the panel never changes size.
struct TaskSlot: View {
    @EnvironmentObject var model: AppModel

    static let height: CGFloat = 30

    var body: some View {
        let engine = model.engine
        Group {
            if engine.phase == .focus && engine.isIdle {
                IntentionField()
            } else if engine.phase == .focus {
                activeTask
            } else {
                upNext
            }
        }
        .frame(height: Self.height)
        .animation(Theme.quickSpring, value: engine.isIdle)
    }

    private var activeTask: some View {
        HStack(spacing: 8) {
            let focused = model.tasks.focusedTasks
            if focused.count > 1 {
                FocusChecklist(tasks: focused)
            } else if let task = model.currentTask {
                Image(systemName: "scope")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(model.accent)
                Text(task.title)
                    .font(Theme.bodyMedium)
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button { model.finishTask(task.id) } label: {
                    Label("Done", systemImage: "checkmark")
                        .font(Theme.captionMedium)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Capsule().fill(Theme.fill))
                }
                .buttonStyle(PressScaleStyle())
                .help("Mark “\(task.title)” done. The next open task becomes current.")
            } else {
                Text("No task for this round")
                    .font(Theme.body)
                    .foregroundStyle(Theme.tertiaryText)
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.fill))
    }

    private var upNext: some View {
        HStack(spacing: 8) {
            Text("Up next")
                .font(Theme.body)
                .foregroundStyle(Theme.tertiaryText)
            Text(model.tasks.focusTitle ?? "pick a task when the break ends")
                .font(Theme.body)
                .foregroundStyle(model.tasks.focusTitle == nil ? Theme.tertiaryText : Theme.secondaryText)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.fill))
    }
}

/// Several focused tasks on one row, each with its own check circle.
private struct FocusChecklist: View {
    @EnvironmentObject var model: AppModel
    var tasks: [TaskItem]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(tasks) { task in
                Button { model.finishTask(task.id) } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .strokeBorder(model.accent.opacity(0.9), lineWidth: 1.2)
                            .frame(width: 12, height: 12)
                        Text(task.title)
                            .font(Theme.bodyMedium)
                            .foregroundStyle(Theme.primaryText)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .help("Mark “\(task.title)” done")
                .accessibilityLabel("Mark \(task.title) done")
            }
            Spacer(minLength: 0)
        }
    }
}

/// "What are you working on?" Return starts the round with that task (found or created).
/// ↑/↓ cycle through open tasks and recent round titles.
struct IntentionField: View {
    @EnvironmentObject var model: AppModel
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _draft = SwiftUICore.State(wrappedValue: "")
    private var draft: String { get { _draft.wrappedValue } nonmutating set { _draft.wrappedValue = newValue } }
    private var _index = SwiftUICore.State<Int?>(wrappedValue: nil)
    private var index: Int? { get { _index.wrappedValue } nonmutating set { _index.wrappedValue = newValue } }
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "scope")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(focused ? Theme.secondaryText : Theme.tertiaryText)
            TextField("What are you working on?", text: _draft.binding)
                .textFieldStyle(.plain)
                .font(Theme.body)
                .foregroundStyle(Theme.primaryText)
                .focused($focused)
                .onSubmit { model.pendingIntention = draft; model.startPlannedRound() }
                .onChange(of: draft) { _, title in model.pendingIntention = title }
                .onChange(of: model.currentTask?.id) { _, _ in
                    if model.engine.isIdle { draft = model.currentTask?.title ?? "" }
                }
                .onKeyPress(.upArrow) { cycle(-1); return .handled }
                .onKeyPress(.downArrow) { cycle(1); return .handled }
            if focused {
                Text(extraCount > 0 ? "+\(extraCount) more · ↩ start"
                     : model.intentionSuggestions.isEmpty ? "↩ start" : "↑↓ recent · ↩ start")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.tertiaryText)
                    .transition(.opacity)
            } else if extraCount > 0 {
                Text("+\(extraCount) more")
                    .font(Theme.captionMedium)
                    .foregroundStyle(Theme.secondaryText)
                    .help(model.tasks.focusTitle ?? "")
            }
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.fill))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                .strokeBorder(focused ? Color.white.opacity(0.22) : Color.clear, lineWidth: 0.5))
        .animation(Theme.quickSpring, value: focused)
        .onAppear {
            draft = model.pendingIntention ?? model.currentTask?.title ?? ""
            // Opening the panel by click or hotkey lands you in the field: type, Return, go.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 120_000_000)
                if model.selectedTab != .tasks && model.isExpanded { focused = true }
            }
        }
    }

    /// Other tasks in the focus set; they stay focused while the typed text matches one of them.
    private var extraCount: Int {
        let titles = model.tasks.focusedTasks.map(\.title)
        guard titles.contains(where: { $0.caseInsensitiveCompare(draft.trimmingCharacters(in: .whitespaces)) == .orderedSame }) else { return 0 }
        return titles.count - 1
    }

    private func cycle(_ step: Int) {
        let options = model.intentionSuggestions
        guard !options.isEmpty else { return }
        let next = ((index ?? (step > 0 ? -1 : options.count)) + step + options.count) % options.count
        index = next
        draft = options[next]
    }
}
#endif
