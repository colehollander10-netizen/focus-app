#if canImport(AppKit)
import AppKit
import EventKit
import FocusCore
import SwiftUI

enum RoundTime {
    /// Bare clock times use the next occurrence within twelve hours.
    static func duration(_ input: String, at now: Date) -> TimeInterval? {
        let text = input.lowercased().filter { !$0.isWhitespace }
        if text.hasPrefix("until") {
            var clock = String(text.dropFirst(5))
            let am = clock.hasSuffix("am"), pm = clock.hasSuffix("pm")
            if am || pm { clock.removeLast(2) }
            let parts = clock.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[1].count == 2, var hour = Int(parts[0]),
                  (0...23).contains(hour), let minute = Int(parts[1]), (0...59).contains(minute) else { return nil }
            let ambiguous = !am && !pm && (1...12).contains(hour) && !clock.hasPrefix("0")
            if am || pm {
                guard (1...12).contains(hour) else { return nil }
                hour = hour % 12 + (pm ? 12 : 0)
            }
            let hours = ambiguous ? [hour % 12, hour % 12 + 12] : [hour]
            return hours.compactMap {
                Calendar.current.nextDate(after: now, matching: DateComponents(hour: $0, minute: minute, second: 0),
                                          matchingPolicy: .strict)?.timeIntervalSince(now)
            }.filter { $0 >= 1 && $0 <= 43200 }.min()
        }
        var rest = text[...]
        var minutes = 0
        if let h = rest.firstIndex(of: "h") {
            guard let hours = Int(rest[..<h]), (0...12).contains(hours) else { return nil }
            minutes = hours * 60
            rest = rest[rest.index(after: h)...]
        }
        if !rest.isEmpty {
            if rest.last == "m" { rest = rest.dropLast() }
            guard let value = Int(rest), (0...720).contains(value) else { return nil }
            minutes += value
        }
        return (1...720).contains(minutes) ? Double(minutes * 60) : nil
    }
}

extension AppModel {
    func setCalendarSuggestions(_ enabled: Bool) {
        guard enabled else {
            settings.calendarSuggestions = false
            nextMeeting = nil
            return
        }
        Task { @MainActor in
            let granted = (try? await eventStore.requestFullAccessToEvents()) == true
            settings.calendarSuggestions = granted
            calendarDenied = !granted
            refreshMeeting()
        }
    }

    var calendarHint: String {
        if calendarDenied || (settings.calendarSuggestions && EKEventStore.authorizationStatus(for: .event) != .fullAccess) {
            return "Allow calendar access in System Settings → Privacy & Security → Calendars."
        }
        return "Use Calendar to suggest an end time. Focus only uses the time on this Mac."
    }

    func refreshMeeting() {
        guard settings.calendarSuggestions, EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            nextMeeting = nil
            return
        }
        let date = Date()
        let limit = date.addingTimeInterval(12 * 3600)
        let predicate = eventStore.predicateForEvents(withStart: date, end: limit, calendars: nil)
        nextMeeting = eventStore.events(matching: predicate).filter { event in
            !event.isAllDay && event.startDate > date && event.startDate <= limit &&
            event.status != .canceled && event.availability != .free &&
            !(event.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined }
        }.map(\.startDate).min()
    }

    func startPlannedRound(until meeting: Date? = nil) {
        guard engine.isIdle, phase == .focus else { return }
        let date = Date()
        var duration: TimeInterval?
        if let meeting {
            refreshMeeting()
            guard nextMeeting == meeting, meeting > Date() else { return }
            duration = meeting.timeIntervalSince(date)
        } else if !customTime.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let seconds = RoundTime.duration(customTime, at: date) else {
                invalidTime = true
                return
            }
            duration = seconds
        }
        if let intention = pendingIntention { tasks.focus(on: intention) }
        startFocus(at: date, duration: duration)
    }
}

struct RoundPlanner: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "clock")
            TextField("45m, 1h 15m, until 3:30", text: $model.customTime)
                .textFieldStyle(.plain)
                .onSubmit { model.startPlannedRound() }
                .onChange(of: model.customTime) { _, _ in model.invalidTime = false }
                .accessibilityLabel("Custom time for this round")
            if model.invalidTime {
                Text("Try 45m").foregroundStyle(Theme.warning)
            } else if let date = model.nextMeeting, date > model.now, model.customTime.isEmpty {
                Button { model.startPlannedRound(until: date) } label: {
                    Label(AppModel.clockFormatter.string(from: date), systemImage: "calendar")
                        .padding(.horizontal, 7).frame(height: 24).background(Capsule().fill(Theme.fillHover))
                }
                .buttonStyle(PressScaleStyle())
                .help("Focus until your next calendar event")
            }
        }
        .font(Theme.body)
        .foregroundStyle(Theme.primaryText)
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius).fill(Theme.fill))
        .onAppear { model.refreshMeeting() }
    }
}
#endif
