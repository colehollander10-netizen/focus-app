#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// Local task list: add, check off, reorder (drag), pick the task for the current round.
struct TasksTabView: View {
    @EnvironmentObject var model: AppModel
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _draft = SwiftUICore.State(wrappedValue: "")
    private var draft: String { get { _draft.wrappedValue } nonmutating set { _draft.wrappedValue = newValue } }
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.secondaryText)
                TextField("Add to the backlog and press Return", text: _draft.binding)
                    .textFieldStyle(.plain)
                    .font(Theme.text(13, .medium))
                    .foregroundStyle(Theme.primaryText)
                    .focused($fieldFocused)
                    .onSubmit(addDraft)
                if !draft.isEmpty {
                    Button(action: addDraft) {
                        Image(systemName: "return")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.fill))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(fieldFocused ? model.accent.opacity(0.6) : Theme.hairline))

            if model.tasks.items.isEmpty {
                EmptyStateView(
                    systemName: "checklist",
                    title: "Backlog is empty",
                    message: "Park things here for later. To start now, type what you're working on above the timer.")
            } else {
                List {
                    ForEach(model.tasks.items) { item in
                        TaskRow(item: item, isCurrent: model.tasks.currentTaskID == item.id)
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    .onMove { source, destination in
                        model.tasks.move(fromOffsets: source, toOffset: destination)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 34)

                HStack {
                    Text("\(model.tasks.openCount) open · drag to reorder")
                    Spacer()
                    if model.tasks.items.contains(where: \.isDone) {
                        Button("Clear completed") {
                            withAnimation(Theme.quickSpring) { model.tasks.clearCompleted() }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.secondaryText)
                    }
                }
                .font(Theme.text(11, .medium))
                .foregroundStyle(Theme.tertiaryText)
                .padding(.horizontal, 4)
            }
        }
    }

    private func addDraft() {
        withAnimation(Theme.quickSpring) {
            _ = model.tasks.add(draft)
        }
        draft = ""
        fieldFocused = true
    }
}

struct TaskRow: View {
    @EnvironmentObject var model: AppModel
    var item: TaskItem
    var isCurrent: Bool
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _hovering = SwiftUICore.State(wrappedValue: false)
    private var hovering: Bool { get { _hovering.wrappedValue } nonmutating set { _hovering.wrappedValue = newValue } }
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _editing = SwiftUICore.State(wrappedValue: false)
    private var editing: Bool { get { _editing.wrappedValue } nonmutating set { _editing.wrappedValue = newValue } }
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _editText = SwiftUICore.State(wrappedValue: "")
    private var editText: String { get { _editText.wrappedValue } nonmutating set { _editText.wrappedValue = newValue } }
    @FocusState private var editFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(Theme.quickSpring) { model.tasks.toggleDone(item.id) }
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(item.isDone ? Color.clear : Color.white.opacity(0.35), lineWidth: 1.5)
                    if item.isDone {
                        Circle().fill(Theme.focusGreen)
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.black)
                    }
                }
                .frame(width: 18, height: 18)
                .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle())

            if editing {
                TextField("Task", text: _editText.binding)
                    .textFieldStyle(.plain)
                    .font(Theme.text(13, .medium))
                    .focused($editFocused)
                    .onSubmit(commitEdit)
                    .onAppear { editFocused = true }
                    .onChange(of: editFocused) { _, focused in if !focused { commitEdit() } }
            } else {
                Text(item.title)
                    .font(Theme.text(13, isCurrent ? .semibold : .medium))
                    .foregroundStyle(item.isDone ? Theme.tertiaryText : Theme.primaryText)
                    .strikethrough(item.isDone, color: Theme.tertiaryText)
                    .lineLimit(1)
                    .onTapGesture(count: 2) { beginEdit() }
            }

            Spacer(minLength: 6)

            if item.pomodoros > 0 {
                Label("\(item.pomodoros)", systemImage: "timer")
                    .labelStyle(.titleAndIcon)
                    .font(Theme.text(11, .medium).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .help("\(item.pomodoros) round\(item.pomodoros == 1 ? "" : "s") spent on this")
            }

            if hovering && !item.isDone && !isCurrent {
                Button {
                    withAnimation(Theme.quickSpring) { model.tasks.setCurrent(item.id) }
                } label: {
                    Text("Focus on this")
                        .font(Theme.text(11, .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Capsule().fill(Theme.fillHover))
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }

            if isCurrent && !item.isDone {
                Image(systemName: "scope")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(model.accent)
                    .help("Current task")
            }

            if hovering {
                Button {
                    withAnimation(Theme.quickSpring) { model.tasks.remove(item.id) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.tertiaryText)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Delete")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isCurrent && !item.isDone ? model.accent.opacity(0.12) : (hovering ? Theme.fill : Color.clear)))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.1)) { hovering = h } }
        .contextMenu {
            if !item.isDone {
                Button("Focus on This") { model.tasks.setCurrent(item.id) }
            }
            Button(item.isDone ? "Mark as Not Done" : "Mark as Done") { model.tasks.toggleDone(item.id) }
            Button("Rename") { beginEdit() }
            Divider()
            Button("Move Up") { model.tasks.move(item.id, by: -1) }
            Button("Move Down") { model.tasks.move(item.id, by: 1) }
            Divider()
            Button("Delete") { model.tasks.remove(item.id) }
        }
    }

    private func beginEdit() {
        editText = item.title
        editing = true
    }

    private func commitEdit() {
        guard editing else { return }
        model.tasks.rename(item.id, to: editText)
        editing = false
    }
}
#endif
