#if canImport(AppKit)
import AppKit
import FocusCore
import Intents
import SwiftUI
import UniformTypeIdentifiers

extension GlassPalette {
    var glass: Color {
        switch self {
        case .graphite: return Color(white: 0.06).opacity(0.52)
        case .porcelain: return Color(red: 0.37, green: 0.41, blue: 0.49).opacity(0.69)
        case .midnight: return Color(red: 0.04, green: 0.09, blue: 0.24).opacity(0.74)
        case .sand: return Color(red: 0.36, green: 0.24, blue: 0.15).opacity(0.7)
        }
    }
}

extension AppModel {
    func requestFocusStatus(_ enable: Bool) {
        guard enable else { settings.comfort.followFocus = false; return }
        INFocusStatusCenter.default.requestAuthorization { [weak self] status in
            Task { @MainActor [weak self] in
                self?.focusUnavailable = status != .authorized
                self?.settings.comfort.followFocus = status == .authorized
            }
        }
    }

    func refreshComfort(at date: Date) {
        let prefs = settings.comfort
        let status = prefs.followFocus && INFocusStatusCenter.default.authorizationStatus == .authorized
            ? INFocusStatusCenter.default.focusStatus.isFocused : nil
        if prefs.followFocus && focusUnavailable != (status == nil) { focusUnavailable = status == nil }
        let focused = status == true
        let silent = presenting || focused || prefs.isQuiet(at: date)
        if quiet != silent {
            quiet = silent
            if silent {
                dismissRecap()
                skipEyeRest()
            }
        }
        ambient.update(sound: !silent && engine.isRunning && phase == .focus ? prefs.soundscape : .off,
                       volume: Float(prefs.volume))
    }

    func choosePhoto() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.image]
        picker.allowsMultipleSelection = false
        picker.message = "Choose a picture for full-screen breaks. Focus keeps a local copy."
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 3840
                  ] as CFDictionary),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.9])
            else { throw CocoaError(.fileReadCorruptFile) }
            try data.write(to: store.url(for: "break-photo.jpg"), options: .atomic)
            breakPhoto = NSImage(data: data)
            settings.comfort.scene = .photo
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func adjustTime(by minutes: Int) {
        let date = Date()
        let left = engine.remaining(at: date)
        guard !engine.isIdle, left > 0 else { return }
        let target = min(43200, max(1, left + Double(minutes * 60)))
        guard minutes < 0 ? target < left : target > left else { return }
        changeRemaining(target, at: date)
    }

    func editTime() {
        guard !engine.isIdle, let start = engine.phaseStartedAt else { return }
        let phase = engine.phase
        let alert = NSAlert()
        alert.messageText = "Time remaining"
        alert.informativeText = "Enter minutes, a countdown like 12:30, or an end time like until 3:30."
        let field = NSTextField(string: TimeText.clock(engine.remaining(at: Date())))
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 26)
        alert.accessoryView = field
        alert.addButton(withTitle: "Set time")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        field.selectText(nil)
        while alert.runModal() == .alertFirstButtonReturn {
            let date = Date()
            guard engine.phaseStartedAt == start, engine.phase == phase, engine.remaining(at: date) > 0 else { return }
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = text.split(separator: ":", omittingEmptySubsequences: false)
            var value = RoundTime.duration(text, at: date)
            if (2...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isNumber) }) {
                let numbers = parts.compactMap { Int($0) }
                if numbers.count == parts.count && numbers.dropFirst().allSatisfy({ $0 < 60 }) {
                    value = Double(numbers.reduce(0) { $0 * 60 + $1 })
                }
            }
            if let value, (1...43200).contains(value) {
                changeRemaining(value, at: date)
                return
            }
            alert.informativeText = "Use a time between one second and 12 hours. Try 15m or 01:30."
        }
    }
}

/// A transparent event target over the digits. Forward ordinary clicks and drags to SwiftUI.
struct TimeGestures: NSViewRepresentable {
    let model: AppModel
    func makeNSView(context: Context) -> Target { Target(model: model) }
    func updateNSView(_ nsView: Target, context: Context) {}

    final class Target: NSView {
        weak var model: AppModel?
        private var delta: CGFloat = 0
        private var lastScroll: TimeInterval = 0

        init(model: AppModel) {
            self.model = model
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        private var monitor: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            super.viewWillMove(toWindow: newWindow)
            guard newWindow != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .scrollWheel]) { [weak self] event in
                let handled = MainActor.assumeIsolated {
                    guard let self, let window = self.window, event.window === window,
                          let model = self.model, !model.engine.isIdle,
                          self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return false }
                    if event.type == .scrollWheel && model.settings.comfort.scrollAdjust {
                        self.scrollWheel(with: event)
                        return true
                    }
                    if event.type == .leftMouseDown && event.clickCount == 2 {
                        DispatchQueue.main.async { [weak model] in model?.editTime() }
                        return true
                    }
                    return false
                }
                return handled ? nil : event
            }
        }

        override func scrollWheel(with event: NSEvent) {
            guard event.momentumPhase.isEmpty, let model, model.settings.comfort.scrollAdjust else { return }
            let dy = event.scrollingDeltaY * (event.isDirectionInvertedFromDevice ? -1 : 1)
            if event.timestamp - lastScroll > 0.35 || dy * delta < 0 { delta = 0 }
            lastScroll = event.timestamp
            delta += dy
            let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 36 : 1
            guard abs(delta) >= threshold else { return }
            model.adjustTime(by: delta > 0 ? 1 : -1)
            delta = 0
        }
    }
}

struct CountdownInteraction: ViewModifier {
    @EnvironmentObject var model: AppModel
    func body(content: Content) -> some View {
        content
            .background { if !model.engine.isIdle { TimeGestures(model: model).opacity(0.001) } }
            .help(model.engine.isIdle ? "Start a round to edit the countdown" :
                  (model.settings.comfort.scrollAdjust ? "Scroll to adjust by a minute. Double-click to edit." : "Double-click to edit."))
            .accessibilityAction(named: "Edit time") { model.editTime() }
    }
}
#endif
