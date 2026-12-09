import Foundation

/// One finished (or abandoned) focus round, persisted to history.
public struct RoundRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var startedAt: Date
    public var endedAt: Date
    public var plannedSeconds: TimeInterval
    /// Seconds actually spent in focus (excludes pauses).
    public var focusSeconds: TimeInterval
    /// True when the round ran to completion or was skipped forward; false when stopped.
    public var completed: Bool
    public var roundIndex: Int
    public var taskTitle: String?
    public var usage: [UsageEntry]
    /// Time the user was idle (no keyboard/mouse) during the round.
    public var awaySeconds: TimeInterval

    public init(
        id: UUID = UUID(), startedAt: Date, endedAt: Date, plannedSeconds: TimeInterval,
        focusSeconds: TimeInterval, completed: Bool, roundIndex: Int, taskTitle: String? = nil,
        usage: [UsageEntry] = [], awaySeconds: TimeInterval = 0
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.plannedSeconds = plannedSeconds
        self.focusSeconds = focusSeconds
        self.completed = completed
        self.roundIndex = roundIndex
        self.taskTitle = taskTitle
        self.usage = usage
        self.awaySeconds = awaySeconds
    }

    private enum CodingKeys: String, CodingKey {
        case id, startedAt, endedAt, plannedSeconds, focusSeconds, completed, roundIndex, taskTitle, usage, awaySeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt) ?? startedAt
        plannedSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .plannedSeconds) ?? 0
        focusSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .focusSeconds) ?? 0
        completed = try c.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        roundIndex = try c.decodeIfPresent(Int.self, forKey: .roundIndex) ?? 1
        taskTitle = try c.decodeIfPresent(String.self, forKey: .taskTitle)
        usage = try c.decodeIfPresent([UsageEntry].self, forKey: .usage) ?? []
        awaySeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .awaySeconds) ?? 0
    }
}

/// A to-do item in the Tasks tab.
public struct TaskItem: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var isDone: Bool
    public var createdAt: Date
    public var completedAt: Date?
    /// Focus rounds completed while this was the current task.
    public var pomodoros: Int

    public init(id: UUID = UUID(), title: String, isDone: Bool = false, createdAt: Date = Date(), completedAt: Date? = nil, pomodoros: Int = 0) {
        self.id = id
        self.title = title
        self.isDone = isDone
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.pomodoros = pomodoros
    }

    private enum CodingKeys: String, CodingKey { case id, title, isDone, createdAt, completedAt, pomodoros }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        isDone = try c.decodeIfPresent(Bool.self, forKey: .isDone) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        pomodoros = try c.decodeIfPresent(Int.self, forKey: .pomodoros) ?? 0
    }
}

/// The task list plus the tasks the current round is attached to.
/// A round can focus on several tasks; the first one is the primary ("current") task.
public struct TaskList: Codable, Equatable, Sendable {
    public static let maxFocused = 3

    public var items: [TaskItem] = []
    /// Focused open tasks, primary first. At most `maxFocused`.
    public private(set) var focusIDs: [UUID] = []

    public init(items: [TaskItem] = [], currentTaskID: UUID? = nil) {
        self.items = items
        self.focusIDs = currentTaskID.map { [$0] } ?? []
    }

    private enum CodingKeys: String, CodingKey { case items, currentTaskID, focusIDs }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([TaskItem].self, forKey: .items) ?? []
        if let ids = try c.decodeIfPresent([UUID].self, forKey: .focusIDs) {
            focusIDs = ids
        } else {
            focusIDs = (try c.decodeIfPresent(UUID.self, forKey: .currentTaskID)).map { [$0] } ?? []
        }
        let open = Set(items.filter { !$0.isDone }.map(\.id))
        focusIDs = Array(focusIDs.filter { open.contains($0) }.prefix(Self.maxFocused))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(items, forKey: .items)
        try c.encodeIfPresent(currentTaskID, forKey: .currentTaskID)
        try c.encode(focusIDs, forKey: .focusIDs)
    }

    /// The primary task. Setting it replaces the whole focus set.
    public var currentTaskID: UUID? {
        get { focusIDs.first }
        set { focusIDs = newValue.map { [$0] } ?? [] }
    }

    public var currentTask: TaskItem? {
        guard let id = currentTaskID else { return nil }
        return items.first { $0.id == id }
    }

    /// Every focused task, primary first.
    public var focusedTasks: [TaskItem] {
        focusIDs.compactMap { id in items.first { $0.id == id } }
    }

    public func isFocused(_ id: UUID) -> Bool { focusIDs.contains(id) }

    public var canAddFocus: Bool { focusIDs.count < Self.maxFocused }

    /// Add an open task to the focus set, or take it out. Returns false when the set is full.
    @discardableResult
    public mutating func toggleFocus(_ id: UUID) -> Bool {
        if let i = focusIDs.firstIndex(of: id) {
            focusIDs.remove(at: i)
            return true
        }
        guard canAddFocus, let item = items.first(where: { $0.id == id }), !item.isDone else { return false }
        focusIDs.append(id)
        return true
    }

    /// Drop `id` from the focus set; fall back to the next open task only when nothing else is focused.
    private mutating func unfocus(_ id: UUID) {
        guard let i = focusIDs.firstIndex(of: id) else { return }
        focusIDs.remove(at: i)
        if focusIDs.isEmpty, let next = items.first(where: { !$0.isDone })?.id { focusIDs = [next] }
    }

    @discardableResult
    public mutating func add(_ title: String, at now: Date = Date()) -> TaskItem? {
        let trimmed = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !trimmed.isEmpty else { return nil }
        let item = TaskItem(title: trimmed, createdAt: now)
        // New tasks go after the last open task, above completed ones.
        let insertAt = items.lastIndex(where: { !$0.isDone }).map { $0 + 1 } ?? 0
        items.insert(item, at: insertAt)
        if currentTaskID == nil { currentTaskID = item.id }
        return item
    }

    public mutating func toggleDone(_ id: UUID, at now: Date = Date()) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items.remove(at: i)
        item.isDone.toggle()
        item.completedAt = item.isDone ? now : nil
        // Completed tasks sink to the top of the done section; reopened ones go to the end of the open section.
        let boundary = items.lastIndex(where: { !$0.isDone }).map { $0 + 1 } ?? 0
        items.insert(item, at: boundary)
        if item.isDone { unfocus(id) }
    }

    public mutating func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        unfocus(id)
    }

    public mutating func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].title = trimmed
    }

    public mutating func setCurrent(_ id: UUID?) {
        guard let id else { currentTaskID = nil; return }
        guard let item = items.first(where: { $0.id == id }), !item.isDone else { return }
        currentTaskID = id
    }

    /// Reorder using List.onMove semantics.
    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.sorted().map { items[$0] }
        var remaining: [TaskItem] = []
        var insertAt = destination
        for (i, item) in items.enumerated() {
            if source.contains(i) {
                if i < destination { insertAt -= 1 }
            } else {
                remaining.append(item)
            }
        }
        insertAt = min(max(insertAt, 0), remaining.count)
        remaining.insert(contentsOf: moving, at: insertAt)
        items = remaining
    }

    public mutating func move(_ id: UUID, by offset: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let j = min(max(i + offset, 0), items.count - 1)
        guard i != j else { return }
        let item = items.remove(at: i)
        items.insert(item, at: j)
    }

    /// Make `title` the current task: reuse an open task with the same title, or add one.
    /// An empty title clears the current task (a round with no task).
    @discardableResult
    public mutating func focus(on title: String, at now: Date = Date()) -> TaskItem? {
        let trimmed = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !trimmed.isEmpty else {
            currentTaskID = nil
            return nil
        }
        if let existing = items.first(where: { !$0.isDone && $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            // Typing a task that is already in the focus set keeps the whole set.
            if !isFocused(existing.id) { currentTaskID = existing.id }
            return existing
        }
        guard let item = add(trimmed, at: now) else { return nil }
        currentTaskID = item.id
        return item
    }

    public mutating func clearCompleted() {
        items.removeAll { $0.isDone }
    }

    /// Credit a completed round to every focused task.
    public mutating func creditPomodoro() {
        for id in focusIDs {
            if let i = items.firstIndex(where: { $0.id == id }) { items[i].pomodoros += 1 }
        }
    }

    /// "Write report + Review PRs", for history and notifications.
    public var focusTitle: String? {
        let titles = focusedTasks.map(\.title)
        return titles.isEmpty ? nil : titles.joined(separator: " + ")
    }

    public var openCount: Int { items.filter { !$0.isDone }.count }
}
