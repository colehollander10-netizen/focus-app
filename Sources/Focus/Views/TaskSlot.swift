#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// One fixed-height row under the header for the round's task:
/// idle → "What are you working on?" (Return starts the round), focus → the task with a Done button,
/// break → what's up next. Fixed height so the panel never changes size.
struct TaskSlot: View {
    @EnvironmentObject var model: AppModel

    static let height: CGFloat = 38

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
            Image(systemName: "scope")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(model.accent)
            if let task = model.currentTask {
                Text(task.title)
                    .font(Theme.text(14, .medium))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button { model.finishCurrentTask() } label: {
                    Label("Done", systemImage: "checkmark")
                        .font(Theme.text(11.5, .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(Theme.fillHover))
                }
                .buttonStyle(PressScaleStyle())
                .help("Mark “\(task.title)” done. The next open task becomes current.")
            } else {
                Text("No task for this round")
                    .font(Theme.text(14, .medium))
                    .foregroundStyle(Theme.tertiaryText)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(model.accent.opacity(0.10)))
    }

    private var upNext: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.tertiaryText)
            Text("Up next:")
                .font(Theme.text(13, .medium))
                .foregroundStyle(Theme.tertiaryText)
            Text(model.currentTask?.title ?? "pick a task when the break ends")
                .font(Theme.text(13, .medium))
                .foregroundStyle(model.currentTask == nil ? Theme.tertiaryText : Theme.secondaryText)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.fill))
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
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(focused ? model.accent : Theme.tertiaryText)
            TextField("What are you working on?", text: _draft.binding)
                .textFieldStyle(.plain)
                .font(Theme.text(14, .medium))
                .foregroundStyle(Theme.primaryText)
                .focused($focused)
                .onSubmit { model.startRound(intention: draft) }
                .onKeyPress(.upArrow) { cycle(-1); return .handled }
                .onKeyPress(.downArrow) { cycle(1); return .handled }
            if focused {
                Text(model.intentionSuggestions.isEmpty ? "↩ start" : "↑↓ recent · ↩ start")
                    .font(Theme.text(11, .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.fill))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(focused ? model.accent.opacity(0.6) : Theme.hairline))
        .animation(Theme.quickSpring, value: focused)
        .onAppear {
            draft = model.currentTask?.title ?? ""
            // Opening the panel by click or hotkey lands you in the field: type, Return, go.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 120_000_000)
                focused = true
            }
        }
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
