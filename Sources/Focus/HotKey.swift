#if canImport(AppKit)
import AppKit
import Carbon.HIToolbox
import FocusCore

/// Minimal Carbon RegisterEventHotKey wrapper for a few global shortcuts, one per slot.
@MainActor
final class HotKeyCenter {
    enum Slot: UInt32, CaseIterable {
        /// Open or close the panel.
        case panel = 1
        /// Hide or show the floating pill.
        case pill = 2
    }

    static let shared = HotKeyCenter()

    private var handlers: [Slot: () -> Void] = [:]
    private var refs: [Slot: EventHotKeyRef] = [:]
    private var failed: Set<Slot> = []
    private var handlerRef: EventHandlerRef?

    func onPress(_ slot: Slot, _ handler: @escaping () -> Void) { handlers[slot] = handler }

    func registrationFailed(_ slot: Slot) -> Bool { failed.contains(slot) }

    func register(_ preset: HotKeyPreset, for slot: Slot) {
        unregister(slot)
        failed.remove(slot)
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

    fileprivate func fire(_ id: UInt32) {
        guard let slot = Slot(rawValue: id) else { return }
        handlers[slot]?()
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        _ = InstallEventHandler(GetApplicationEventTarget(), focusHotKeyHandler, 1, &spec, nil, &handlerRef)
    }

    static func carbonCombo(for preset: HotKeyPreset) -> (keyCode: UInt32, modifiers: UInt32)? {
        switch preset {
        case .optionSpace: return (UInt32(kVK_Space), UInt32(optionKey))
        case .controlOptionSpace: return (UInt32(kVK_Space), UInt32(controlKey | optionKey))
        case .commandShiftF: return (UInt32(kVK_ANSI_F), UInt32(cmdKey | shiftKey))
        case .controlOptionF: return (UInt32(kVK_ANSI_F), UInt32(controlKey | optionKey))
        case .controlOptionH: return (UInt32(kVK_ANSI_H), UInt32(controlKey | optionKey))
        case .controlOptionP: return (UInt32(kVK_ANSI_P), UInt32(controlKey | optionKey))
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
    let id = hotKeyID.id
    Task { @MainActor in HotKeyCenter.shared.fire(id) }
    return noErr
}
#endif
