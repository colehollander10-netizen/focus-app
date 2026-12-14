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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(width: 16)
                TextField("Add a task", text: _draft.binding)
                    .textFieldStyle(.plain)
                    .font(Theme.body)
                    .foregroundStyle(Theme.primaryText)
                    .focused($fieldFocused)
                    .onSubmit(addDraft)
                    .task(id: model.focusNewTask) {
                        guard model.focusNewTask else { return }
                        // Wait until the new tab's field belongs to the panel.
                        await Task.yield()
                        guard !Task.isCancelled, model.isExpanded, model.selectedTab == .tasks else { return }
                        fieldFocused = true
                        model.focusNewTask = false
                    }
                if !draft.isEmpty {
                    Button(action: addDraft) {
                        Image(systemName: "return")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
            .frame(height: Theme.rowHeight)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fieldFocused ? Theme.fill : Color.clear))

            if model.tasks.items.isEmpty {
                EmptyStateView(
                    systemName: "checklist",
                    title: "Backlog is empty",
                    message: "Park things here for later. To start now, type what you're working on above the timer.")
            } else {
                List {
                    ForEach(model.tasks.items) { item in
                        TaskRow(item: item, isCurrent: model.tasks.isFocused(item.id))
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
                .environment(\.defaultMinListRowHeight, Theme.rowHeight)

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
                .font(Theme.caption)
                .foregroundStyle(Theme.tertiaryText)
                .padding(.horizontal, 6)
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

    /// With something already focused, the hover button adds to the set instead of replacing it.
    private var addsToFocus: Bool { !model.tasks.focusIDs.isEmpty }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(Theme.quickSpring) { model.tasks.toggleDone(item.id) }
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(item.isDone ? Color.clear : Color.white.opacity(0.3), lineWidth: 1)
                    if item.isDone {
                        Circle().fill(Color.white.opacity(0.35))
                        Image(systemName: "checkmark")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(.black.opacity(0.8))
                    }
                }
                .frame(width: 14, height: 14)
                .frame(width: 16)
                .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle())

            if editing {
                TextField("Task", text: _editText.binding)
                    .textFieldStyle(.plain)
                    .font(Theme.body)
                    .focused($editFocused)
                    .onSubmit(commitEdit)
                    .onAppear { editFocused = true }
                    .onChange(of: editFocused) { _, focused in if !focused { commitEdit() } }
            } else {
                Text(item.title)
                    .font(isCurrent ? Theme.bodyMedium : Theme.body)
                    .foregroundStyle(item.isDone ? Theme.tertiaryText : Theme.primaryText)
                    .strikethrough(item.isDone, color: Theme.tertiaryText)
                    .lineLimit(1)
                    .onTapGesture(count: 2) { beginEdit() }
            }

            Spacer(minLength: 6)

            let tracked = model.trackedSeconds(for: item)
            if tracked >= 60 || item.pomodoros > 0 {
                Text(TimeText.short(tracked))
                    .font(Theme.caption)
                    .foregroundStyle(Theme.tertiaryText)
                    .help("\(TimeText.short(tracked)) focused on this across \(item.pomodoros) completed round\(item.pomodoros == 1 ? "" : "s")")
            }

            if hovering && !item.isDone && !isCurrent && (addsToFocus ? model.tasks.canAddFocus : true) {
                Button {
                    withAnimation(Theme.quickSpring) {
                        if addsToFocus { model.tasks.toggleFocus(item.id) } else { model.tasks.setCurrent(item.id) }
                    }
                } label: {
                    Text(addsToFocus ? "Add to focus" : "Focus on this")
                        .font(Theme.captionMedium)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(Capsule().fill(Theme.fill))
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }

            if isCurrent && !item.isDone {
                Button {
                    withAnimation(Theme.quickSpring) { _ = model.tasks.toggleFocus(item.id) }
                } label: {
                    Image(systemName: "scope")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(model.accent)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Focusing on this. Click to stop.")
                .accessibilityLabel("Stop focusing on \(item.title)")
            }

            if hovering {
                Button {
                    withAnimation(Theme.quickSpring) { model.tasks.remove(item.id) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.tertiaryText)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Delete")
            }
        }
        .padding(.horizontal, 6)
        .frame(height: Theme.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isCurrent && !item.isDone ? model.accent.opacity(0.10) : (hovering ? Theme.fill : Color.clear)))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.1)) { hovering = h } }
        .contextMenu {
            if !item.isDone {
                Button("Focus Only on This") { model.tasks.setCurrent(item.id) }
                if isCurrent {
                    Button("Stop Focusing on This") { model.tasks.toggleFocus(item.id) }
                } else if model.tasks.canAddFocus && !model.tasks.focusIDs.isEmpty {
                    Button("Add to Focus") { model.tasks.toggleFocus(item.id) }
                }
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
