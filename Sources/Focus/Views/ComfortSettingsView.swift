#if canImport(AppKit)
import FocusCore
import SwiftUI

struct ComfortSettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SettingsSection(title: "Timer and glass") {
            SettingsRow(title: "Glass color") {
                CapsuleMenu(options: GlassPalette.allCases, selection: $model.settings.comfort.palette,
                            title: { $0.rawValue }, dot: { $0.glass })
            }
            ToggleRow(title: "Scroll to adjust time", detail: "Scroll over the digits to change minutes. Double-click to edit.",
                      isOn: $model.settings.comfort.scrollAdjust)
            if model.settings.displayMode == .floatingPill {
                ToggleRow(title: "Compact pill", detail: "Press ⌘K in the panel to switch sizes. Hover to see controls.",
                          isOn: $model.settings.comfort.compact)
                ToggleRow(title: "Snap to edges and center", isOn: $model.settings.comfort.snap)
                ToggleRow(title: "Hold Option to click through", detail: "Hold ⌥ to reach the window behind the pill.",
                          isOn: $model.settings.comfort.passThrough)
            }
            SettingsRow(title: "Break background", divider: model.settings.comfort.scene == .photo) {
                CapsuleMenu(options: BreakScene.allCases, selection: Binding(get: { model.settings.comfort.scene }, set: { scene in
                    if scene == .photo && model.breakPhoto == nil { model.choosePhoto() }
                    else { model.settings.comfort.scene = scene }
                })) { $0.rawValue }
            }
            if model.settings.comfort.scene == .photo {
                SettingsRow(title: "Personal photo", divider: false) {
                    CapsuleButton(title: "Choose photo…", height: 26) { model.choosePhoto() }
                }
            }
        }
        SettingsSection(title: "Quiet time") {
            ToggleRow(title: "Presentation Mode", detail: "Hide the pill, alerts and break screens. Use the menu bar to return.",
                      isOn: $model.manualPresentation)
            ToggleRow(title: "Hide automatically while sharing",
                      detail: "For mirrored displays and detected SharePlay windows. Use Presentation Mode for other apps.",
                      isOn: $model.settings.comfort.hideWhileSharing)
            ToggleRow(title: "Follow Mac Focus", detail: model.focusUnavailable
                      ? "Focus status is unavailable. Check Privacy & Security → Focus or use quiet hours."
                      : "Silence interruptions when macOS shares a Focus status.",
                      isOn: Binding(get: { model.settings.comfort.followFocus }, set: model.requestFocusStatus))
            ToggleRow(title: "Quiet hours", detail: "Silence sounds, reminders and full-screen breaks. Tracking continues.",
                      isOn: $model.settings.comfort.quietHours, divider: model.settings.comfort.quietHours)
            if model.settings.comfort.quietHours {
                SettingsRow(title: "Quiet from", divider: false) {
                    HStack {
                        DatePicker("Start", selection: time($model.settings.comfort.quietStart), displayedComponents: .hourAndMinute)
                        Text("to")
                        DatePicker("End", selection: time($model.settings.comfort.quietEnd), displayedComponents: .hourAndMinute)
                    }.labelsHidden()
                }
            }
        }
        SettingsSection(title: "Background audio") {
            SettingsRow(title: "Soundscape", detail: "Plays during focus. Fades out on pauses and breaks.",
                        divider: model.settings.comfort.soundscape != .off) {
                CapsuleMenu(options: Soundscape.allCases, selection: $model.settings.comfort.soundscape) { $0.rawValue }
            }
            if model.settings.comfort.soundscape != .off {
                SettingsRow(title: "Volume", divider: false) {
                    Slider(value: $model.settings.comfort.volume, in: 0...1, step: 0.05)
                        .frame(width: 145).accessibilityLabel("Soundscape volume")
                }
            }
        }
    }

    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60,
                                  second: 0, of: Date()) ?? Date()
        }, set: { date in
            minutes.wrappedValue = Calendar.current.component(.hour, from: date) * 60 + Calendar.current.component(.minute, from: date)
        })
    }
}
#endif
