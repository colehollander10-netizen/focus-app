#if canImport(AppKit)
import AppKit
import Carbon.HIToolbox
import FocusCore
import Combine

/// Minimal Carbon RegisterEventHotKey wrapper for a few global shortcuts, one per slot.
@MainActor
final class HotKeyCenter: ObservableObject {
    enum Slot: UInt32, CaseIterable {
        /// Open or close the panel.
        case panel = 1
        /// Hide or show the floating pill.
        case pill = 2
        case pause, extend, takeBreak, restore, presentation, compact

        var title: String {
            switch self {
            case .panel: return "Open or close the panel"
            case .pill: return "Hide or show the pill"
            case .pause: return "Start, pause or resume"
            case .extend: return "Add 5 minutes of focus"
            case .takeBreak: return "Break now"
            case .restore: return "Undo stop or return to focus"
            case .compact: return "Toggle compact pill"
            case .presentation: return "Toggle presentation mode"
            }
        }

        var key: WritableKeyPath<AppSettings, HotKeyPreset> {
            switch self {
            case .panel: return \.hotKey
            case .pill: return \.pillHotKey
            case .pause: return \.pauseHotKey
            case .extend: return \.extendHotKey
            case .takeBreak: return \.breakHotKey
            case .restore: return \.restoreHotKey
            case .compact: return \.compactHotKey
            case .presentation: return \.presentHotKey
            }
        }

        static func bindings(_ settings: AppSettings) -> [Slot: HotKeyPreset] {
            var result: [Slot: HotKeyPreset] = [:]
            for slot in allCases {
                if settings.displayMode != .floatingPill && (slot == .pill || slot == .compact) { continue }
                result[slot] = settings[keyPath: slot.key]
            }
            return result
        }
    }

    static let shared = HotKeyCenter()

    private var handlers: [Slot: () -> Void] = [:]
    private var refs: [Slot: EventHotKeyRef] = [:]
    @Published private var failed: Set<Slot> = []
    private var handlerRef: EventHandlerRef?

    func onPress(_ slot: Slot, _ handler: @escaping () -> Void) { handlers[slot] = handler }

    func registrationFailed(_ slot: Slot) -> Bool { failed.contains(slot) }

    private var registered: [Slot: HotKeyPreset] = [:]
    private var held: Set<Slot> = []

    func apply(_ bindings: [Slot: HotKeyPreset]) {
        for slot in Slot.allCases where registered[slot] != bindings[slot] {
            unregister(slot)
            held.remove(slot)
            failed.remove(slot)
            registered[slot] = nil
        }
        for slot in Slot.allCases {
            guard let preset = bindings[slot], registered[slot] == nil else { continue }
            register(preset, for: slot)
            if !failed.contains(slot) { registered[slot] = preset }
        }
    }

    private func register(_ preset: HotKeyPreset, for slot: Slot) {
        guard let combo = Self.carbonCombo(for: preset) else { return }
        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: OSType(0x464F_4355), id: slot.rawValue) // 'FOCU'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs[slot] = ref } else { failed.insert(slot) }
    }

    func unregister(_ slot: Slot) {
        if let ref = refs.removeValue(forKey: slot) { _ = UnregisterEventHotKey(ref) }
    }

    fileprivate func fire(_ id: UInt32, pressed: Bool) {
        guard let slot = Slot(rawValue: id) else { return }
        guard pressed else { held.remove(slot); return }
        guard held.insert(slot).inserted else { return }
        handlers[slot]?()
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        let specs = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        _ = InstallEventHandler(GetApplicationEventTarget(), focusHotKeyHandler, specs.count, specs, nil, &handlerRef)
    }

    static func carbonCombo(for preset: HotKeyPreset) -> (keyCode: UInt32, modifiers: UInt32)? {
        switch preset {
        case .optionSpace: return (UInt32(kVK_Space), UInt32(optionKey))
        case .controlOptionSpace: return (UInt32(kVK_Space), UInt32(controlKey | optionKey))
        case .commandShiftF: return (UInt32(kVK_ANSI_F), UInt32(cmdKey | shiftKey))
        case .controlOptionF: return (UInt32(kVK_ANSI_F), UInt32(controlKey | optionKey))
        case .controlOptionH: return (UInt32(kVK_ANSI_H), UInt32(controlKey | optionKey))
        case .controlOptionP: return (UInt32(kVK_ANSI_P), UInt32(controlKey | optionKey))
        case .controlOptionB: return (UInt32(kVK_ANSI_B), UInt32(controlKey | optionKey))
        case .controlOption5: return (UInt32(kVK_ANSI_5), UInt32(controlKey | optionKey))
        case .controlOptionR: return (UInt32(kVK_ANSI_R), UInt32(controlKey | optionKey))
        case .controlOptionK: return (UInt32(kVK_ANSI_K), UInt32(controlKey | optionKey))
        case .controlOptionM: return (UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey))
        case .none: return nil
        }
    }
}

/// C-compatible callback; reads which shortcut fired, then hops to the main actor.
private func focusHotKeyHandler(_ next: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
    guard status == noErr else { return status }
    guard hotKeyID.signature == 0x464F_4355 else { return OSStatus(eventNotHandledErr) }
    let id = hotKeyID.id
    let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
    MainActor.assumeIsolated { HotKeyCenter.shared.fire(id, pressed: pressed) }
    return noErr
}
#endif
