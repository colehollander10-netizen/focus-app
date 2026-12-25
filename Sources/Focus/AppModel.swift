#if canImport(AppKit)
import AppKit
import EventKit
import Combine
import FocusCore
import SwiftUI
import UniformTypeIdentifiers

enum PanelTab: String, CaseIterable, Identifiable {
    case session, tasks, friends, stats
    var id: String { rawValue }
    var title: String {
        switch self {
        case .session: return "Session"
        case .tasks: return "Tasks"
        case .friends: return "Friends"
        case .stats: return "Stats"
        }
    }
}

/// What the user is looking at right now (for the live row + distraction nudge).
struct CurrentActivity: Equatable {
    var key: UsageKey
    var name: String
    var category: AppCategory
}

/// How hard Focus is calling you out right now.
enum NudgeStage: Int, Comparable {
    /// On task.
    case none
    /// On a distracting app or site, still inside the grace period: the menu bar item turns amber.
    case drifting
    /// Past the threshold: a callout drops from the menu bar.
    case callout
    /// Ignored the callout: it shakes and makes noise.
    case angry

    static func < (lhs: NudgeStage, rhs: NudgeStage) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// The last app you were working in, so "Back to work" knows where to send you.
struct WorkTarget: Equatable {
    var bundleID: String
    var name: String
}

/// Shown in a card under the menu bar when a focus round finishes on time.
struct RoundRecap: Equatable {
    var round: Int
    /// The task this round was for, until you answer "Done" or "Keep going".
    var taskID: UUID?
    var taskTitle: String?
    var focusSeconds: TimeInterval
    /// nil when nothing was tracked (tracking off, or away the whole time).
    var percent: Int?
    var topAppName: String?
    var callouts: Int
    var setComplete: Bool
}

/// "That's a wrap" card shown when you end the day: today's totals in one place.
struct DayWrap: Equatable {
    var focusSeconds: TimeInterval
    var rounds: Int
    /// nil when nothing was tracked today.
    var percent: Int?
    var tasksDone: Int
    var topAppName: String?
}

/// Central app state: timer engine, tracking, tasks, history, settings. Everything UI binds to this.
@MainActor
final class AppModel: NSObject, ObservableObject {
    static let shared = AppModel()

    let ambient = AmbientPlayer()
    @Published var quiet = false
    @Published var focusUnavailable = false
    @Published var breakPhoto: NSImage?
    @Published var manualPresentation = false { didSet { updatePresentation() } }
    @Published private(set) var presenting = false
    @Published var pillHovered = false
    @Published private(set) var completedAt: Date?
    var sharingDetected = false { didSet { if oldValue != sharingDetected { updatePresentation() } } }

    private func updatePresentation() {
        let active = manualPresentation || (settings.comfort.hideWhileSharing && sharingDetected)
        if active != presenting {
            presenting = active
            if active { setExpanded(false); pillHovered = false }
            refreshComfort(at: Date())
        }
    }

    func changeRemaining(_ seconds: TimeInterval, at date: Date) {
        guard !engine.isIdle, engine.remaining(at: date) > 0 else { return }
        recovery = nil
        lastMinuteDismissed = false
        engine.setRemaining(seconds, at: date)
        commit(date)
    }

    // Timer
    @Published private(set) var engine: TimerEngine
    @Published private(set) var now = Date()

    @Published var customTime = ""
    @Published var invalidTime = false
    var pendingIntention: String?
    lazy var eventStore = EKEventStore()
    @Published var nextMeeting: Date?
    @Published var calendarDenied = false

    // A checkpoint belongs to exactly one transition. Restore only the record and
    // task credits produced by that transition, never an old copy of the task list.
    struct Recovery {
        let engine: TimerEngine
        let started: Date?
        let usage: UsageLedger
        let away: TimeInterval
        let callouts: Int
        let previousRecord: UUID?
        let credited: [UUID]
        let natural: Bool
        let expires: Date
        let title: String
        let resume: Bool
        let nextRest: TimeInterval
    }
    @Published private(set) var recovery: Recovery?
    @Published private(set) var eyeRestUntil: Date?
    @Published private(set) var reminder: Reminder?
    @Published private(set) var celebration = 0
    private var celebrationReset: Task<Void, Never>?
    private var eyeRestAt: TimeInterval = 1200
    private var lastMinuteDismissed = false
    private var messageUntil: Date?
    private var awayReview = AwayReview()

    // Tracking
    @Published private(set) var roundUsage = UsageLedger()
    @Published private(set) var sessionUsage = UsageLedger()
    @Published private(set) var currentActivity: CurrentActivity?
    @Published private(set) var distraction: DistractionMonitor.Level = .focused
    @Published private(set) var isAway = false
    @Published private(set) var deniedBrowsers: [Browser] = []
    @Published private(set) var nudgeStage: NudgeStage = .none
    /// Increments each time the angry callout should shake again.
    @Published private(set) var angerPulse = 0
    /// Continuous seconds on the current distraction.
    @Published private(set) var distractedStreak: TimeInterval = 0
    /// Picks the callout's wording; changes once per distraction.
    @Published private(set) var nudgeVariant = 0
    @Published private(set) var lastWorkTarget: WorkTarget?
    @Published private(set) var recap: RoundRecap?
    @Published private(set) var dayWrap: DayWrap?

    // Data
    @Published var settings: AppSettings {
        didSet { if settings != oldValue { settingsDidChange(from: oldValue) } }
    }
    @Published var tasks: TaskList {
        didSet {
            if tasks != oldValue {
                if tasks.focusIDs != oldValue.focusIDs {
                    pendingIntention = nil
                    if recovery?.natural == true { recovery = nil }
                }
                if tasks.items.contains(where: { item in
                    item.isDone && oldValue.items.contains { $0.id == item.id && !$0.isDone }
                }) {
                    celebration += 1
                    celebrationReset?.cancel()
                    celebrationReset = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(2))
                        if !Task.isCancelled { self?.celebration = 0 }
                    }
                }
                persistTasks()
            }
        }
    }
    @Published private(set) var history: [RoundRecord]

    // UI
    /// `$isExpanded` emits before the new value is stored, and the window controller resizes and redraws the
    /// window right then, still showing the old state. Ask views to update again once the value is in place.
    @Published var isExpanded = false { didSet { if oldValue != isExpanded { objectWillChange.send() } } }
    /// False when a script or link opens the panel: it then must not take keyboard focus
    /// from the app you're typing in (Space would start or pause the timer).
    var panelTakesFocus = true

    /// Where the panel opens relative to the floating pill; set by the window controller from the pill's spot.
    @Published var stageLayout = StageLayout()
    /// Drag events from the pill; the window controller moves the window.
    var onPillDrag: ((PillDragPhase) -> Void)?
    @Published var focusNewTask = false
    @Published var selectedTab: PanelTab = .session

    let store: JSONStore
    let friends: FriendsClient
    private var friendsForwarder: AnyCancellable?
    private let tracker = ActivityTracker()
    private let notifier = Notifier()
    private var sampler = UsageSampler(maxGap: 5)
    private var monitor = DistractionMonitor()
    private var categorizer: Categorizer
    private var sessionStartedAt: Date?
    private var roundAwaySeconds: TimeInterval = 0
    private var ticker: Timer?
    private var lastSampleAt = Date.distantPast
    private var lastSnapshotAt = Date.distantPast
    private var bootstrapped = false
    private var lastPublishedSecond = -1
    private var snoozedUntil: [UsageKey: Date] = [:]
    private var lastAngerAt = Date.distantPast
    private var distractionKey: UsageKey?
    private var roundCallouts = 0
    private var recapDismissTask: Task<Void, Never>?

    private override init() {
        let store = JSONStore.applicationSupport()
        self.store = store
        self.friends = FriendsClient(store: store)
        var settings = store.load(AppSettings.self, from: StoreFile.settings) ?? AppSettings()
        if settings.addNewDefaultRules() { try? store.save(settings, to: StoreFile.settings) }
        self.settings = settings
        self.tasks = store.load(TaskList.self, from: StoreFile.tasks) ?? TaskList()
        self.history = store.load([RoundRecord].self, from: StoreFile.history) ?? []
        self.engine = TimerEngine(config: settings.timer)
        self.categorizer = settings.categorizer
        super.init()
        // Views observe the model; pass friend updates through.
        friendsForwarder = friends.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        friends.onCheer = { [weak self] cheer in
            self?.notify(title: "\(cheer.name) cheered you on \(cheer.emoji)", body: "Keep going.")
        }
        monitor.threshold = settings.distractionThreshold
        tracker.browserTrackingEnabled = settings.trackBrowserDomains
        if settings.comfort.scene == .photo {
            breakPhoto = NSImage(contentsOf: store.url(for: "break-photo.jpg"))
        }
        restoreSnapshot()
        if engine.phase == .focus {
            eyeRestAt = (floor(engine.elapsed(at: Date()) / 1200) + 1) * 1200
        }
    }

    /// Called once from applicationDidFinishLaunching.
    func bootstrap() {
        guard !bootstrapped else { return }
        bootstrapped = true
        notifier.requestAuthorization()

        let timer = Timer(timeInterval: 0.5, target: self, selector: #selector(tickTimerFired), userInfo: nil, repeats: true)
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(systemDidWake), name: NSWorkspace.didWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(systemWillSleep), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(systemDidWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        tick()
    }

    // MARK: - Derived

    var phase: Phase { engine.phase }
    /// Floating-pill mode: the pill is Focus's only home, so it's always on screen.
    var pillVisible: Bool { settings.displayMode == .floatingPill }
    var remaining: TimeInterval { engine.remaining(at: now) }
    var progress: Double { engine.progress(at: now) }
    var accent: Color { engine.isPaused ? Theme.paused : Theme.accent(for: engine.phase) }
    var rounds: Int { engine.config.rounds }
    var currentTask: TaskItem? { tasks.currentTask }

    /// "Focus · Round 3 of 4", "Short Break", "Long Break".
    var headerTitle: String {
        switch engine.phase {
        case .focus: return "Focus · Round \(engine.round) of \(rounds)"
        case .shortBreak: return "Short Break · \(engine.completedRounds) of \(rounds) done"
        case .longBreak: return "Long Break · Set complete"
        }
    }

    var doneText: String { "\(engine.completedRounds) of \(rounds) done" }

    /// Hover text for the menu bar item and the pill: phase, then the task, which stays out of the menu bar itself.
    var hoverText: String {
        guard !(engine.isIdle && engine.phase == .focus && engine.completedRounds == 0) else {
            return tasks.focusTitle.map { "Focus · next: \($0)" } ?? "Focus"
        }
        guard let title = tasks.focusTitle else { return headerTitle }
        return "\(headerTitle)\n\(engine.phase == .focus ? "◎" : "Up next:") \(title)"
    }

    /// "Break at 13:50" / "Focus at 14:05" / "Paused" / "Ready".
    var nextTransitionText: String {
        let nextName = engine.nextPhase == .focus ? "Focus" : (engine.nextPhase == .longBreak ? "Long break" : "Break")
        switch engine.runState {
        case .running(let deadline):
            return "\(nextName) at \(Self.clockFormatter.string(from: deadline))"
        case .paused:
            return "Paused"
        case .idle:
            return "\(nextName) after \(TimeText.short(engine.remaining(at: now)))"
        }
    }

    /// Label for the primary action when idle.
    var startTitle: String {
        if engine.isFresh { return "Start focus" }
        switch engine.phase {
        case .focus: return "Start round \(engine.round)"
        case .shortBreak: return "Start break"
        case .longBreak: return "Start long break"
        }
    }

    /// Today's focus breakdown including the in-progress round.
    var todayBreakdown: FocusBreakdown {
        let base = StatsCalculator.usage(of: StatsCalculator.records(history, on: now))
        var ledger = base
        ledger.merge(roundUsage)
        return FocusBreakdown.of(Array(ledger.entries.values), using: categorizer)
    }

    var todaySummary: StatsSummary {
        StatsCalculator.summary(records: history, on: now, categorizer: categorizer,
                                extraUsage: roundUsage, extraFocus: inProgressFocusSeconds, topCount: 5)
    }

    /// Focus seconds in the current (unrecorded) round.
    var inProgressFocusSeconds: TimeInterval {
        engine.phase == .focus && !engine.isIdle ? engine.elapsed(at: now) : 0
    }

    /// Usage to show in the Session tab: this session, or today's if no session has run yet.
    /// Apps and sites in this session. Empty until a round starts, so a reset timer never shows old usage.
    var sessionEntries: [UsageEntry] { engine.isFresh ? [] : sessionUsage.sorted }

    /// Friends in a focus round right now (drives the dot on the Friends tab and the menu bar avatars).
    var friendsFocusingCount: Int {
        let now = friends.serverNow()
        return friends.friends.filter { $0.activity(serverNow: now) == .focusing }.count
    }

    var sessionBreakdown: FocusBreakdown { FocusBreakdown.of(sessionEntries, using: categorizer) }

    func category(for key: UsageKey) -> AppCategory { categorizer.category(for: key) }

    static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    // MARK: - Commands

    func startOrResume() {
        startFocus(at: Date(), duration: nil)
    }

    func startFocus(at now: Date, duration: TimeInterval?) {
        guard !engine.isRunning else { return }
        recovery = nil
        dismissDayWrap()
        if engine.isFresh { sessionUsage.removeAll() }
        let events = duration.map { engine.startFocus(for: $0, at: now) } ?? engine.start(at: now)
        handle(events, now: now)
        commit(now)
    }

    func toggleTimerFromKeyboard() {
        if engine.isIdle && phase == .focus { startPlannedRound() }
        else { togglePause() }
    }

    func togglePause() {
        let now = Date()
        if engine.isIdle { startOrResume(); return }
        recovery = nil
        engine.togglePause(at: now)
        sampler.reset()
        commit(now)
    }

    func stop() {
        let now = Date()
        checkpoint(at: now, stop: true)
        dismissRecap()
        handle(engine.stop(at: now), now: now)
        sessionStartedAt = nil
        clearNudge()
        commit(now)
    }

    /// True when there is anything to wrap up: a round in progress or rounds logged today.
    var canEndDay: Bool {
        !engine.isFresh || !StatsCalculator.records(history, on: now).isEmpty
    }

    /// Stop for the day: saves the round in progress (as unfinished), resets the set, and shows today's totals.
    func endDay() {
        if !engine.isFresh { stop() }
        recovery = nil
        reminder = nil
        dismissRecap()
        setExpanded(false)
        let summary = todaySummary
        let calendar = Calendar.current
        let tasksDone = tasks.items.filter { item in
            item.isDone && item.completedAt.map { calendar.isDateInToday($0) } == true
        }.count
        withAnimation(Theme.spring) {
            dayWrap = DayWrap(
                focusSeconds: summary.focusSeconds, rounds: summary.rounds,
                percent: summary.breakdown.total > 0 ? summary.breakdown.percent : nil,
                tasksDone: tasksDone, topAppName: summary.topApps.first?.displayName)
        }
    }

    func dismissDayWrap() {
        if dayWrap != nil { withAnimation(Theme.spring) { dayWrap = nil } }
    }

    /// Start a focus round for `intention` (find-or-create the task). Empty = a round with no task.
    func startRound(intention: String) {
        tasks.focus(on: intention)
        startOrResume()
    }

    var yesterdayTask: TaskItem? {
        guard let last = history.last, Calendar.current.isDateInYesterday(last.endedAt),
              let title = last.taskTitle else { return nil }
        let titles = title.components(separatedBy: " + ")
        return tasks.items.first { !$0.isDone && ($0.title == title || titles.contains($0.title)) }
    }

    /// Open tasks and recent round titles to offer in the "What are you working on?" field.
    var intentionSuggestions: [String] {
        var seen = Set<String>()
        var out: [String] = []
        func add(_ title: String) {
            let key = title.lowercased()
            guard !seen.contains(key) else { return }
            seen.insert(key)
            out.append(title)
        }
        tasks.items.filter { !$0.isDone }.forEach { add($0.title) }
        let doneTitles = Set(tasks.items.filter(\.isDone).map { $0.title.lowercased() })
        for record in history.reversed() {
            if let title = record.taskTitle, !doneTitles.contains(title.lowercased()) { add(title) }
            if out.count >= 8 { break }
        }
        return out
    }

    /// Recap answer: the round's task is finished.
    func finishRecapTask() {
        guard var recap, let id = recap.taskID else { return }
        if tasks.items.contains(where: { $0.id == id && !$0.isDone }) {
            withAnimation(Theme.quickSpring) { tasks.toggleDone(id) }
        }
        recap.taskID = nil
        recap.taskTitle = nil
        withAnimation(Theme.spring) { self.recap = recap }
        scheduleRecapDismiss(after: 4)
    }

    /// Recap answer: keep the same task for the next round.
    func keepRecapTask() {
        guard var recap else { return }
        if let id = recap.taskID { tasks.setCurrent(id) }
        recap.taskID = nil
        recap.taskTitle = nil
        withAnimation(Theme.spring) { self.recap = recap }
        scheduleRecapDismiss(after: 4)
    }

    /// Mark a focused task done mid-round. When it was the only one, the next open task becomes current.
    func finishTask(_ id: UUID) {
        withAnimation(Theme.quickSpring) { tasks.toggleDone(id) }
    }

    /// Add 5 minutes to the phase in progress, for when you're in flow.
    func extendFiveMinutes() {
        if engine.extend(by: 5 * 60) {
            recovery = nil
            lastMinuteDismissed = false
            commit(Date())
        }
    }

    func dismissRecap() {
        recapDismissTask?.cancel()
        if recap != nil { withAnimation(Theme.spring) { recap = nil } }
    }

    private func showRecap(_ recap: RoundRecap) {
        withAnimation(Theme.spring) { self.recap = recap }
        // Stay longer when it's asking whether the task is done.
        scheduleRecapDismiss(after: recap.taskID == nil ? 14 : 40)
    }

    private func scheduleRecapDismiss(after seconds: Double) {
        recapDismissTask?.cancel()
        recapDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.dismissRecap()
        }
    }

    /// A direct request starts the scheduled break even when automatic starts are off.
    func takeBreakNow() {
        guard engine.phase == .focus, !engine.isIdle else { return }
        let now = Date()
        checkpoint(at: now)
        let events = engine.skip(at: now)
        handle(events, now: now)
        if engine.isIdle { handle(engine.start(at: now), now: now) }
        commit(now)
    }

    /// Skip from the break overlay: only ever ends a break, never a focus round that just started.
    func skipBreak() {
        guard engine.phase != .focus else { return }
        skip()
    }

    func skip() {
        let now = Date()
        recovery = nil
        dismissRecap()
        handle(engine.skip(at: now), now: now)
        commit(now)
    }

    /// Hide or show the floating pill (the pill shortcut). Showing it again keeps its spot.
    func togglePillHidden() {
        guard settings.displayMode == .floatingPill else { return }
        settings.pillHidden.toggle()
    }

    func toggleCompactPill() {
        guard settings.displayMode == .floatingPill else { return }
        settings.comfort.compact.toggle()
        pillHovered = false
        setExpanded(false)
    }

    func resetPillPosition() {
        var updated = settings
        updated.comfort.displayPositions = [:]
        updated.comfort.preferredDisplay = nil
        updated.pillCenter = nil
        settings = updated
    }

    func toggleExpanded() {
        setExpanded(!isExpanded)
    }

    /// Where "Back to work" sends you: the last focus/neutral app, unless that's the browser you're distracted in.
    var backToWorkTitle: String {
        if let target = backToWorkApp { return "Back to \(target.name)" }
        if currentActivity?.key.domain != nil { return "Close tab" }
        return "Hide \(currentActivity?.name ?? "app")"
    }

    /// True when the primary button already closes the tab (no separate "Close tab" button needed).
    var backToWorkClosesTab: Bool { backToWorkApp == nil }

    private var backToWorkApp: WorkTarget? {
        guard let target = lastWorkTarget, let current = currentActivity,
              target.bundleID != current.key.bundleID,
              !NSRunningApplication.runningApplications(withBundleIdentifier: target.bundleID).isEmpty
        else { return nil }
        return target
    }

    func backToWork() {
        if let target = backToWorkApp,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: target.bundleID).first {
            app.activate()
        } else {
            closeDistraction()
            return
        }
        clearNudge()
    }

    /// Close the distracting browser tab, or hide the distracting app.
    func closeDistraction() {
        guard let activity = currentActivity else { return }
        if let browser = Browser(bundleID: activity.key.bundleID), activity.key.domain != nil {
            tracker.closeActiveTab(in: browser)
        } else {
            NSRunningApplication.runningApplications(withBundleIdentifier: activity.key.bundleID).first?.hide()
        }
        clearNudge()
    }

    /// Stop calling out this app/site for 5 minutes. The time still counts as distracted.
    func snoozeDistraction() {
        guard let key = currentActivity?.key else { return }
        snoozedUntil[key] = Date().addingTimeInterval(5 * 60)
        clearNudge()
    }

    /// Seconds spent on `key` in the current round.
    func roundSeconds(on key: UsageKey) -> TimeInterval {
        roundUsage.entries[key.id]?.seconds ?? 0
    }

    private func clearNudge() {
        monitor.reset()
        distractionKey = nil
        if distractedStreak != 0 { distractedStreak = 0 }
        if distraction != .focused { distraction = .focused }
        if nudgeStage != .none { withAnimation(Theme.quickSpring) { nudgeStage = .none } }
    }

    func setExpanded(_ expanded: Bool) {
        guard !expanded || !presenting, expanded != isExpanded else { return }
        withAnimation(Theme.spring) { isExpanded = expanded }
        if expanded && reminder == .lastMinute { reminder = nil }
    }

    /// Classify an app/site from a context menu.
    func setCategory(_ category: AppCategory, for entry: UsageEntry) {
        if let domain = entry.key.domain {
            settings.setRule(.domain(domain, category))
        } else {
            settings.setRule(.app(entry.key.bundleID, entry.appName, category))
        }
    }

    func retryBrowserPermissions() {
        tracker.resetDeniedBrowsers()
        deniedBrowsers = []
    }

    func deleteHistory() {
        recovery = nil
        awayReview = AwayReview()
        history.removeAll()
        persistHistory()
    }

    /// Save every focus round as a CSV file the user picks.
    func exportTimesheet() {
        let csv = Timesheet.csv(history, categorizer: categorizer)
        let panel = NSSavePanel()
        panel.title = "Export Timesheet"
        panel.nameFieldStringValue = "Focus timesheet \(Self.fileDateFormatter.string(from: Date())).csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        let done: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try Data(csv.utf8).write(to: url, options: .atomic)
            } catch {
                let alert = NSAlert()
                alert.messageText = "Couldn't save the timesheet"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
        if let window = NSApp.keyWindow, window.isVisible, window.styleMask.contains(.titled) {
            panel.beginSheetModal(for: window, completionHandler: done)
        } else {
            panel.begin(completionHandler: done)
        }
    }

    private static let fileDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    func deleteRecord(_ id: UUID) {
        recovery = nil
        awayReview.logged[id] = nil
        history.removeAll { $0.id == id }
        persistHistory()
    }

    // MARK: - Time per task

    private struct TaskTimeKey: Equatable { var count: Int; var first: UUID?; var last: UUID? }
    private var taskTimeCache: (key: TaskTimeKey, seconds: [String: TimeInterval])?

    /// Focus time recorded for a task, matched by title across all rounds.
    /// A round on several tasks ("A + B") splits its time evenly between them.
    func trackedSeconds(for task: TaskItem) -> TimeInterval {
        let key = TaskTimeKey(count: history.count, first: history.first?.id, last: history.last?.id)
        if taskTimeCache?.key != key {
            var seconds: [String: TimeInterval] = [:]
            for record in history {
                guard let title = record.taskTitle, record.focusSeconds > 0 else { continue }
                let titles = title.components(separatedBy: " + ")
                for part in titles {
                    seconds[part.lowercased(), default: 0] += record.focusSeconds / Double(titles.count)
                }
                // A single title that itself contains " + " still gets its full time.
                if titles.count > 1 { seconds[title.lowercased(), default: 0] += record.focusSeconds }
            }
            taskTimeCache = (key, seconds)
        }
        return taskTimeCache?.seconds[task.title.lowercased()] ?? 0
    }

    var showCompletion: Bool {
        guard let completedAt, phase.isBreak, !quiet else { return false }
        return now.timeIntervalSince(completedAt) < 1.2
    }

    var showLastMinute: Bool {
        !quiet && engine.isRunning && phase == .focus && engine.phaseDuration > 60 && remaining <= 60
            && settings.lastMinuteReminder && !lastMinuteDismissed
    }

    var extensionPreview: String {
        guard let end = engine.phaseEndDate(at: now) else {
            return "\(TimeText.clock(remaining + 300)) left when you resume"
        }
        return "Break at \(Self.clockFormatter.string(from: end.addingTimeInterval(300)))"
    }

    func extendFocus() {
        guard phase == .focus else { return }
        extendFiveMinutes()
    }

    private func checkpoint(at date: Date, stop: Bool = false, natural: Bool = false) {
        guard !engine.isIdle else { recovery = nil; return }
        let elapsed = engine.elapsed(at: date)
        let focusTitle = elapsed < 1 ? "Round stopped" : "\(TimeText.short(elapsed)) focused"
        let title = engine.phase.isBreak ? "Break stopped" : focusTitle
        var frozen = engine
        frozen.pause(at: date)
        recovery = Recovery(engine: frozen, started: sessionStartedAt, usage: roundUsage,
                            away: roundAwaySeconds, callouts: roundCallouts, previousRecord: history.last?.id,
                            credited: !stop && phase == .focus ? tasks.focusIDs : [],
                            natural: natural, expires: date.addingTimeInterval(natural ? 35 : 10),
                            title: title, resume: engine.isRunning, nextRest: eyeRestAt)
    }

    func restoreRound() {
        let date = Date()
        guard let saved = recovery, saved.expires > date else { return }
        recovery = nil
        dismissRecap()
        if history.last?.id != saved.previousRecord, let record = history.last,
           record.startedAt == saved.engine.phaseStartedAt {
            history.removeLast()
            persistHistory()
            if let seconds = awayReview.logged.removeValue(forKey: record.id) {
                awayReview.activeStart = record.startedAt
                awayReview.active = seconds
            }
            var updated = tasks
            for i in updated.items.indices where saved.credited.contains(updated.items[i].id) {
                updated.items[i].pomodoros = max(0, updated.items[i].pomodoros - 1)
            }
            tasks = updated
        }
        engine = saved.engine
        engine.updateConfig(settings.timer)
        if saved.natural { engine.extend(by: 300) }
        if saved.resume { engine.resume(at: date) }
        sessionStartedAt = saved.started
        roundUsage = saved.usage
        roundAwaySeconds = saved.away
        roundCallouts = saved.callouts
        eyeRestAt = saved.nextRest
        lastMinuteDismissed = false
        sampler.reset()
        commit(date)
    }

    func skipEyeRest() {
        eyeRestUntil = nil
        eyeRestAt = engine.elapsed(at: Date()) + 1200
        if reminder == .eyes { reminder = nil }
    }

    func dismissReminder() {
        switch reminder {
        case .lastMinute: lastMinuteDismissed = true
        case .eyes: skipEyeRest()
        case .undo: recovery = nil
        case .returning: messageUntil = nil
        case .away: awayReview = AwayReview()
        case nil: break
        }
        reminder = nil
    }

    func excludeAway() {
        guard case .away = reminder else { return }
        let date = Date()
        for i in history.indices {
            guard let amount = awayReview.logged[history[i].id] else { continue }
            history[i].focusSeconds = max(0, history[i].focusSeconds - amount)
            history[i].awaySeconds = max(0, history[i].awaySeconds - amount)
        }
        if !awayReview.logged.isEmpty { persistHistory(); taskTimeCache = nil }
        if engine.phaseStartedAt == awayReview.activeStart {
            engine.excludeIdle(awayReview.active, at: date)
            roundAwaySeconds = max(0, roundAwaySeconds - awayReview.active)
        }
        recovery = nil
        awayReview = AwayReview()
        commit(date)
    }

    private func updateReminders(_ date: Date) {
        if let saved = recovery, saved.expires <= date { recovery = nil }
        let running = phase == .focus && engine.isRunning
        let left = engine.remaining(at: date)
        let elapsed = engine.elapsed(at: date)
        let idle = tracker.idleSeconds()
        if let end = eyeRestUntil, end <= date || !running || !settings.eyeRests { skipEyeRest() }
        // A real screen break resets the eye-rest interval. Never cover the screen
        // as someone returns, or interrupt the last minute before a scheduled break.
        if idle >= 60 || awayReview.total >= 300 { eyeRestAt = elapsed + 1200 }
        if idle < settings.idleThreshold && awayReview.total > 0 && awayReview.total < 300 {
            awayReview = AwayReview()
        }
        let eyeDue = !quiet && settings.eyeRests && running && left > 60 && idle < 60 && eyeRestUntil == nil
        if eyeDue && elapsed >= eyeRestAt {
            eyeRestUntil = date.addingTimeInterval(20)
            eyeRestAt = elapsed + 1220
        }
        let next: Reminder?
        if let saved = recovery, !saved.natural {
            next = .undo(saved.title)
        } else if quiet || eyeRestUntil != nil || dayWrap != nil {
            next = nil
        } else if awayReview.total >= 300 && idle < settings.idleThreshold {
            next = .away(awayReview.total)
        } else if eyeDue && eyeRestAt - elapsed <= 10 {
            next = .eyes
        } else if settings.displayMode == .menuBar && showLastMinute && !isExpanded && idle < settings.idleThreshold {
            next = .lastMinute
        } else if running, let until = messageUntil, date < until, let task = tasks.focusTitle {
            next = .returning(task)
        } else {
            next = nil
        }
        if next != reminder { reminder = next }
    }

    // MARK: - Tick

    @objc private func tickTimerFired() { tick() }

    private var sleepBegan: Date?

    @objc private func systemDidWake() {
        if let start = sleepBegan, settings.trackApps, phase == .focus,
           let end = engine.phaseEndDate(at: Date()) {
            let seconds = max(0, min(end, Date()).timeIntervalSince(start))
            roundAwaySeconds += seconds
            awayReview.add(seconds, started: engine.phaseStartedAt)
            eyeRestAt = engine.elapsed(at: Date()) + 1200
        }
        sleepBegan = nil
        sampler.reset()
        tick()
    }

    @objc private func systemWillSleep() {
        sleepBegan = Date()
        sampler.reset()
        saveSnapshot()
    }

    private func tick() {
        let now = Date()
        refreshComfort(at: now)
        // Publish `now` only when the visible countdown changes (or every 30s), so open views
        // re-render once a second at most instead of on every 0.5s tick.
        let shown = TimeText.displaySeconds(engine.remaining(at: now))
        if showCompletion || shown != lastPublishedSecond || now.timeIntervalSince(self.now) >= 30 {
            lastPublishedSecond = shown
            self.now = now
        }
        if let end = engine.phaseEndDate(at: now), now >= end {
            if phase == .focus && now.timeIntervalSince(end) < 30 {
                checkpoint(at: end, natural: true)
            } else {
                recovery = nil
            }
            // Only touch the engine when a phase is due: any mutating call publishes, even one that changes nothing.
            let events = engine.tick(at: now)
            if !events.isEmpty {
                handle(events, now: now)
                commit(now)
            }
        }
        if now.timeIntervalSince(lastSampleAt) >= 0.95 {
            lastSampleAt = now
            sampleActivity(now)
            updateReminders(now)
        }
        if engine.isRunning && now.timeIntervalSince(lastSnapshotAt) > 15 {
            saveSnapshot()
        }
        let activity = friendActivity
        friends.tick(settings: settings.friends, activity: activity, now: now) { friendStatus(activity) }
    }

    private var friendActivity: FriendActivity {
        guard engine.isRunning else { return .idle }
        switch engine.phase {
        case .focus: return nudgeStage >= .callout ? .distracted : .focusing
        case .shortBreak, .longBreak: return .onBreak
        }
    }

    /// What friends see: whether you're focusing, today's focus time and today's focus score. Nothing else.
    /// Reads the whole history, so it's built only when an update is about to be sent.
    private func friendStatus(_ activity: FriendActivity) -> FriendStatus {
        let today = todayBreakdown
        return FriendStatus(
            activity: activity,
            todayFocusSeconds: max(0, min(Int(todaySummary.focusSeconds), 86_400)),
            focusPercent: today.total > 0 ? today.percent : nil)
    }

    /// Joins a friend group from a focus://join link. Links can come from anyone, so this asks first:
    /// joining sends your status to the link's server.
    func joinFriends(code: String, server: String?) {
        let normalized = FriendCode.normalize(code)
        guard FriendCode.isValid(normalized) else { return }
        var friendSettings = settings.friends
        let previous = friendSettings
        friendSettings.code = normalized
        if let server, !server.isEmpty { friendSettings.serverURL = server }
        guard let host = friendSettings.server?.host else { return }
        if previous.code == normalized && previous.server == friendSettings.server && previous.enabled { return }

        let alert = NSAlert()
        alert.messageText = "Join this friend group?"
        alert.informativeText = "Everyone in the group will see whether you're focusing, your focus time today "
            + "and your focus score, through \(host). App and site names stay on this Mac."
            + (previous.isReady ? " You'll leave your current group." : "")
        alert.addButton(withTitle: "Join")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        if previous.isReady { friends.leave(settings: previous) }
        friendSettings.enabled = true
        settings.friends = friendSettings
        if friendSettings.trimmedName.isEmpty {
            SettingsWindowController.shared.show(pane: .friends)
        } else {
            selectedTab = .friends
            setExpanded(true)
        }
    }

    private func sampleActivity(_ now: Date) {
        let tracking = settings.trackApps && engine.phase == .focus && engine.isRunning
        guard tracking else {
            sampler.reset()
            if currentActivity != nil { currentActivity = nil }
            if isAway { isAway = false }
            clearNudge()
            return
        }
        let denied = tracker.deniedBrowsers
        if denied != deniedBrowsers { deniedBrowsers = denied }
        let dt = sampler.sample(at: now)
        let away = tracker.idleSeconds() >= settings.idleThreshold
        if away != isAway { isAway = away }
        if away {
            roundAwaySeconds += dt
            awayReview.add(dt, started: engine.phaseStartedAt)
        }

        guard let sample = tracker.currentSample() else {
            // Our own UI (settings window) is frontmost: don't count it either way.
            if currentActivity != nil { currentActivity = nil }
            clearNudge()
            return
        }
        // A browser tab we can't name yet (just switched, new tab, internal page): don't credit the
        // browser itself, or "Dia" shows up next to the sites you were actually on.
        if sample.key.domain == nil, settings.trackBrowserDomains,
           let browser = Browser(bundleID: sample.key.bundleID), !denied.contains(browser) {
            if currentActivity != nil { currentActivity = nil }
            clearNudge()
            return
        }

        let category = categorizer.category(for: sample.key)
        let activity = CurrentActivity(key: sample.key, name: sample.displayName, category: category)
        if activity != currentActivity { currentActivity = activity }

        if away {
            clearNudge()
        } else {
            roundUsage.add(sample.key, appName: sample.appName, seconds: dt)
            sessionUsage.add(sample.key, appName: sample.appName, seconds: dt)
            if category != .distracting {
                let target = WorkTarget(bundleID: sample.key.bundleID, name: sample.appName)
                if target != lastWorkTarget { lastWorkTarget = target }
            }
            let level = monitor.update(isDistracting: category == .distracting, at: now)
            if level != distraction { distraction = level }
            updateNudge(level: level, key: sample.key, now: now)
        }
    }

    /// Escalate: orange in the menu bar, then a callout, then an angry callout that shakes and sounds off.
    private func updateNudge(level: DistractionMonitor.Level, key: UsageKey, now: Date) {
        let seconds: TimeInterval
        switch level {
        case .focused:
            clearNudge()
            return
        case .drifting(let s), .distracted(let s):
            seconds = s
        }
        if key != distractionKey {
            distractionKey = key
            nudgeVariant = Int.random(in: 0..<1000)
        }
        distractedStreak = seconds
        let threshold = max(settings.distractionThreshold, 3)
        var stage: NudgeStage = seconds >= threshold * 3 ? .angry : (seconds >= threshold ? .callout : .drifting)
        if let until = snoozedUntil[key], until > now { stage = .drifting }
        if quiet || !settings.nudgeOnDistraction { stage = min(stage, .drifting) }

        if stage == .angry {
            let firstTime = nudgeStage != .angry
            if firstTime || now.timeIntervalSince(lastAngerAt) >= 20 {
                lastAngerAt = now
                angerPulse += 1
                if !quiet && settings.soundsEnabled { Sounds.play(named: firstTime ? "Funk" : "Basso", volume: 0.5) }
            }
            if settings.strictMode && firstTime {
                nudgeStage = .angry
                closeDistraction()
                notify(title: "Closed \(currentActivity?.name ?? "that")", body: "Strict mode is on. Back to work.")
                return
            }
        }
        if stage >= .callout && nudgeStage < .callout { roundCallouts += 1 }
        if stage != nudgeStage {
            withAnimation(Theme.spring) { nudgeStage = stage }
        }
    }

    // MARK: - Events

    private func handle(_ events: [EngineEvent], now: Date) {
        let naturalEnd = events.contains {
            if case .phaseEnded(let summary) = $0 { return summary.natural }
            return false
        }
        for event in events {
            switch event {
            case .phaseStarted(let phase, let round, _):
                if phase == .focus {
                    lastMinuteDismissed = false
                    eyeRestAt = 1200
                    customTime = ""
                    invalidTime = false
                    pendingIntention = nil
                    if round > 1 || sessionStartedAt != nil {
                        messageUntil = now.addingTimeInterval(6)
                    }
                    if !quiet && settings.soundsEnabled && !naturalEnd {
                        Sounds.play(named: "Tink", volume: 0.18)
                    }
                    roundUsage.removeAll()
                    roundAwaySeconds = 0
                    roundCallouts = 0
                    sampler.reset()
                    monitor.reset()
                    dismissRecap()
                    if sessionStartedAt == nil { sessionStartedAt = now }
                }
            case .phaseEnded(let summary):
                if summary.phase == .focus { recordFocusRound(summary) }
                if summary.natural {
                    if summary.phase == .focus { completedAt = now }
                    announceEnd(of: summary)
                }
            case .phaseReady(let phase, let round):
                if naturalEnd {
                    notify(
                        title: phase == .focus ? "Ready for round \(round)?" : "Time for a break",
                        body: phase == .focus ? "Press start when you're ready to focus." : "Round complete. Start your \(phase.title.lowercased()) when ready.")
                }
            }
        }
    }

    private func recordFocusRound(_ summary: PhaseSummary) {
        defer {
            roundUsage.removeAll()
            roundAwaySeconds = 0
            clearNudge()
        }
        // Ignore accidental starts.
        guard summary.elapsed >= 30 || !roundUsage.isEmpty && summary.elapsed >= 10 else { return }
        let completed = !summary.stopped
        let record = RoundRecord(
            startedAt: summary.startedAt, endedAt: summary.endedAt, plannedSeconds: summary.planned,
            focusSeconds: summary.elapsed, completed: completed, roundIndex: summary.round,
            taskTitle: tasks.focusTitle, usage: roundUsage.sorted, awaySeconds: roundAwaySeconds)
        awayReview.finished(record)
        history.append(record)
        persistHistory()
        if completed { tasks.creditPomodoro() }
        // Only for rounds that just ended, not ones recovered from a stale session at launch.
        if !quiet && summary.natural && Date().timeIntervalSince(summary.endedAt) < 120 {
            let breakdown = FocusBreakdown.of(record.usage, using: categorizer)
            let top = record.usage.max { $0.seconds < $1.seconds }
            let task = tasks.currentTask
            showRecap(RoundRecap(
                round: summary.round, taskID: task?.id, taskTitle: task?.title, focusSeconds: summary.elapsed,
                percent: breakdown.total > 0 ? breakdown.percent : nil,
                topAppName: top?.displayName, callouts: roundCallouts,
                setComplete: engine.phase == .longBreak))
        }
    }

    private func announceEnd(of summary: PhaseSummary) {
        let next = engine.phase
        let auto = engine.isRunning
        if !quiet && settings.soundsEnabled {
            if summary.phase == .focus || auto { Sounds.play(summary.phase == .focus ? settings.focusEndSound : settings.breakEndSound) }
        }
        guard auto else { return } // phaseReady posts its own notification
        switch summary.phase {
        case .focus:
            let mins = Int((engine.config.duration(for: next) / 60).rounded())
            notify(
                title: next == .longBreak ? "Set complete — long break" : "Round \(summary.round) complete",
                body: "Nice work. Take \(mins) min\(mins == 1 ? "" : "s") to recharge.")
        case .shortBreak, .longBreak:
            let task = tasks.focusTitle.map { " · \($0)" } ?? ""
            notify(title: "Back to focus", body: "Round \(engine.round) of \(rounds)\(task)")
        }
    }

    private func notify(title: String, body: String) {
        guard !quiet, settings.notificationsEnabled else { return }
        notifier.post(title: title, body: body)
    }

    /// Publish engine changes and persist.
    private func commit(_ now: Date) {
        self.now = now
        refreshComfort(at: now)
        updateReminders(now)
        saveSnapshot()
    }

    // MARK: - Settings

    private func settingsDidChange(from old: AppSettings) {
        if settings.pillHidden || settings.displayMode != old.displayMode { pillHovered = false }
        if settings.comfort != old.comfort {
            updatePresentation()
            refreshComfort(at: Date())
            updateReminders(Date())
        }
        if settings.eyeRests != old.eyeRests {
            skipEyeRest()
        }
        if !settings.trackApps {
            awayReview = AwayReview()
            if case .away = reminder { reminder = nil }
        }
        if settings.timer != old.timer { engine.updateConfig(settings.timer) }
        if settings.lastMinuteReminder != old.lastMinuteReminder || settings.displayMode != old.displayMode {
            updateReminders(Date())
        }
        if settings.rules != old.rules { categorizer = settings.categorizer }
        monitor.threshold = settings.distractionThreshold
        tracker.browserTrackingEnabled = settings.trackBrowserDomains
        persistSettings()
    }

    // MARK: - Persistence

    private func persistSettings() {
        try? store.save(settings, to: StoreFile.settings)
    }

    private func persistTasks() {
        try? store.save(tasks, to: StoreFile.tasks)
    }

    private func persistHistory() {
        try? store.save(history, to: StoreFile.history)
    }

    func saveSnapshot() {
        lastSnapshotAt = Date()
        if engine.isFresh && sessionUsage.isEmpty {
            store.remove(StoreFile.snapshot)
            return
        }
        let snap = SessionSnapshot(engine: engine, roundUsage: roundUsage, sessionUsage: sessionUsage,
                                   sessionStartedAt: sessionStartedAt, roundAwaySeconds: roundAwaySeconds, savedAt: lastSnapshotAt)
        try? store.save(snap, to: StoreFile.snapshot)
    }

    private func restoreSnapshot() {
        guard let snap = store.load(SessionSnapshot.self, from: StoreFile.snapshot) else { return }
        // A new day starts a new session: a session saved on an earlier day is dropped unless a round is still running.
        if !Calendar.current.isDateInToday(snap.savedAt), !snap.engine.isRunning {
            store.remove(StoreFile.snapshot)
            return
        }
        var restored = snap.engine
        restored.updateConfig(settings.timer)
        let now = Date()
        // If the app was gone for a long time, don't pretend the timer kept auto-advancing.
        if case .running(let deadline) = restored.runState, now.timeIntervalSince(deadline) > 10 * 60 {
            let events = restored.tick(at: now)
            engine = restored
            roundUsage = snap.roundUsage
            sessionUsage = snap.sessionUsage
            roundAwaySeconds = snap.roundAwaySeconds
            sessionStartedAt = snap.sessionStartedAt
            for case .phaseEnded(let summary) in events where summary.phase == .focus {
                recordFocusRound(summary)
            }
            engine.resetPhase()
            return
        }
        engine = restored
        roundUsage = snap.roundUsage
        sessionUsage = snap.sessionUsage
        sessionStartedAt = snap.sessionStartedAt
        roundAwaySeconds = snap.roundAwaySeconds
    }
}

/// Short system sounds for transitions.
enum Sounds {
    @MainActor
    static func play(_ choice: SoundChoice) {
        play(named: choice.rawValue, volume: 0.32)
    }

    @MainActor
    static func play(named name: String, volume: Float) {
        guard let sound = NSSound(named: NSSound.Name(name)) else { return }
        sound.volume = volume
        sound.play()
    }
}
#endif
