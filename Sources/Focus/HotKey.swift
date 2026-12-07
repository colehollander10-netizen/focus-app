#if canImport(AppKit)
import AppKit
import Carbon.HIToolbox
import FocusCore

/// Minimal Carbon RegisterEventHotKey wrapper for one global shortcut.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    var onPress: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private(set) var registrationFailed = false

    func register(_ preset: HotKeyPreset) {
        unregister()
        guard let combo = Self.carbonCombo(for: preset) else { return }
        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: OSType(0x464F_4355), id: 1) // 'FOCU'
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        registrationFailed = status != noErr
    }

    func unregister() {
        if let ref = hotKeyRef {
            _ = UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
    }

    fileprivate func fire() { onPress?() }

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
        case .none: return nil
        }
    }
}

/// C-compatible callback; hops to the main actor.
private func focusHotKeyHandler(_ next: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    Task { @MainActor in HotKeyCenter.shared.fire() }
    return noErr
}
#endif
