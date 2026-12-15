#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI
import UniformTypeIdentifiers

/// Standalone settings window (a SwiftUI `Settings` scene can't be opened reliably from an LSUIElement app on macOS 14+).
/// Dark glass, like the panel: transparent title bar, the content runs under it.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(pane: SettingsPage? = nil) {
        if let pane { SettingsNavigation.shared.page = pane }
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView().environmentObject(AppModel.shared))
            hosting.sizingOptions = []
            let window = NSWindow(contentViewController: hosting)
            window.title = "Focus Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: .darkAqua)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: SettingsMetrics.width, height: SettingsMetrics.height))
            window.center()
            window.delegate = self
            self.window = window
        }
        // The gear lives in a non-activating panel, where macOS 14's cooperative activate() may be ignored.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}

enum SettingsMetrics {
    static let width: CGFloat = 720
    static let height: CGFloat = 560
    static let sidebarWidth: CGFloat = 190
}

/// Which settings page is showing; shared so links (focus://join) can open a specific page.
@MainActor
final class SettingsNavigation: ObservableObject {
    static let shared = SettingsNavigation()
    @Published var page: SettingsPage = .general
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, shortcuts, tracking, apps, friends, history, data
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .shortcuts: return "Shortcuts"
        case .tracking: return "Tracking"
        case .apps: return "Apps & Sites"
        case .friends: return "Friends"
        case .history: return "History"
        case .data: return "Data"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .shortcuts: return "keyboard"
        case .tracking: return "eye"
        case .apps: return "square.grid.2x2"
        case .friends: return "person.2"
        case .history: return "clock.arrow.circlepath"
        case .data: return "externaldrive"
        }
    }
}

struct SettingsView: View {
    @ObservedObject private var navigation = SettingsNavigation.shared
    private var page: SettingsPage { get { navigation.page } nonmutating set { navigation.page = newValue } }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Theme.hairline).frame(width: 0.5)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(page.title)
                        .font(Theme.text(22, .bold))
                        .foregroundStyle(Theme.primaryText)
                        .padding(.bottom, 18)
                    Group {
                        switch page {
                        case .general: GeneralSettings()
                        case .shortcuts: ShortcutSettings()
                        case .tracking: TrackingSettings()
                        case .apps: CategorySettings()
                        case .friends: FriendsSettingsPage()
                        case .history: HistorySettings()
                        case .data: DataSettings()
                        }
                    }
                    .transition(.opacity)
                }
                .padding(.horizontal, 32)
                .padding(.top, 44)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(page)
        }
        .frame(width: SettingsMetrics.width, height: SettingsMetrics.height)
        .background(SettingsBackground())
        .environment(\.colorScheme, .dark)
        .animation(Theme.quickSpring, value: page)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsPage.allCases) { item in
                SidebarItem(page: item, selected: item == page) { page = item }
            }
            Spacer()
            Text("Focus \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                .font(Theme.text(11, .medium))
                .foregroundStyle(Theme.tertiaryText)
                .padding(.horizontal, 12)
        }
        .padding(.horizontal, 10)
        .padding(.top, 52) // clears the window buttons
        .padding(.bottom, 16)
        .frame(width: SettingsMetrics.sidebarWidth, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(Color.black.opacity(0.18))
    }
}

/// Window background: the same dark blurred glass as the panel, without the rounded mask.
private struct SettingsBackground: View {
    var body: some View {
        ZStack {
            VisualEffectBackground(material: .hudWindow, cornerRadius: 0)
            LinearGradient(
                colors: [Color(white: 0.13).opacity(0.86), Color(white: 0.08).opacity(0.92)],
                startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

private struct SidebarItem: View {
    var page: SettingsPage
    var selected: Bool
    var action: () -> Void
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _hovering = SwiftUICore.State(wrappedValue: false)
    private var hovering: Bool { get { _hovering.wrappedValue } nonmutating set { _hovering.wrappedValue = newValue } }

    init(page: SettingsPage, selected: Bool, action: @escaping () -> Void) {
        self.page = page
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: page.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                Text(page.title)
                    .font(Theme.text(13, .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? Theme.primaryText : Theme.secondaryText)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Color.white.opacity(0.12) : (hovering ? Color.white.opacity(0.05) : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.1)) { hovering = h } }
    }
}

// MARK: - Building blocks

/// A titled group of rows on a soft card, like the panel's cards.
struct SettingsSection<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title.uppercased())
                    .font(Theme.text(11, .semibold))
                    .kerning(0.6)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 4)
            }
            VStack(spacing: 0) { content }
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
            if let footer {
                Text(footer)
                    .font(Theme.text(11.5))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.bottom, 22)
    }
}

/// One row: label (and optional detail) on the left, a control on the right.
struct SettingsRow<Trailing: View>: View {
    var title: String
    var detail: String?
    var divider = true
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.text(13, .medium))
                        .foregroundStyle(Theme.primaryText)
                    if let detail {
                        Text(detail)
                            .font(Theme.text(11.5))
                            .foregroundStyle(Theme.tertiaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                trailing
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            if divider {
                Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.leading, 14)
            }
        }
    }
}

struct ToggleRow: View {
    var title: String
    var detail: String?
    @Binding var isOn: Bool
    var divider = true

    var body: some View {
        SettingsRow(title: title, detail: detail, divider: divider) {
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .tint(Theme.focusGreen)
        }
    }
}

/// "–  25 min  +" capsule.
struct ValueStepper: View {
    @Binding var value: Int
    var range: ClosedRange<Int>
    var step = 1
    var label: (Int) -> String

    var body: some View {
        HStack(spacing: 0) {
            button("minus", enabled: value > range.lowerBound) { value = max(range.lowerBound, value - step) }
            Text(label(value))
                .font(Theme.text(12.5, .semibold).monospacedDigit())
                .foregroundStyle(Theme.primaryText)
                .frame(minWidth: 64)
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.2), value: value)
            button("plus", enabled: value < range.upperBound) { value = min(range.upperBound, value + step) }
        }
        .frame(height: 28)
        .background(Capsule().fill(Color.white.opacity(0.08)))
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))
    }

    private func button(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .foregroundStyle(enabled ? Theme.secondaryText : Theme.tertiaryText.opacity(0.5))
        .disabled(!enabled)
    }
}

/// Small capsule segmented control, the same look as the panel's tab bar.
struct CapsuleSegmented<Value: Hashable & Identifiable>: View {
    var options: [Value]
    @Binding var selection: Value
    var title: (Value) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                Button {
                    withAnimation(Theme.quickSpring) { selection = option }
                } label: {
                    Text(title(option))
                        .font(Theme.text(12, .semibold))
                        .foregroundStyle(selection == option ? Theme.primaryText : Theme.secondaryText)
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background(Capsule().fill(selection == option ? Color.white.opacity(0.16) : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.black.opacity(0.25)))
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))
    }
}

/// Compact pop-up menu that shows the current value and a chevron, in a capsule.
struct CapsuleMenu<Value: Hashable & Identifiable>: View {
    var options: [Value]
    @Binding var selection: Value
    var title: (Value) -> String
    var dot: ((Value) -> Color)? = nil

    var body: some View {
        Menu {
            ForEach(options) { option in
                Button {
                    selection = option
                } label: {
                    if option == selection { Label(title(option), systemImage: "checkmark") } else { Text(title(option)) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot(selection)).frame(width: 6, height: 6) }
                Text(title(selection))
                    .font(Theme.text(12, .semibold))
                    .foregroundStyle(Theme.primaryText)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// Plain text field on a dark rounded fill.
struct SettingsTextField: View {
    var placeholder: String
    @Binding var text: String
    var systemImage: String?
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
            }
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(Theme.text(13))
                .foregroundStyle(Theme.primaryText)
                .onSubmit(onSubmit)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
    }
}

/// Orange inline note under a control.
private struct WarningNote: View {
    var text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(Theme.text(11.5, .medium))
            .foregroundStyle(Theme.warning)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - General

struct GeneralSettings: View {
    @EnvironmentObject var model: AppModel
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _launchAtLogin = SwiftUICore.State(wrappedValue: LaunchAtLogin.isEnabled)
    private var launchAtLogin: Bool { get { _launchAtLogin.wrappedValue } nonmutating set { _launchAtLogin.wrappedValue = newValue } }
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _launchError = SwiftUICore.State<String?>(wrappedValue: nil)
    private var launchError: String? { get { _launchError.wrappedValue } nonmutating set { _launchError.wrappedValue = newValue } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(title: "Timer") {
                SettingsRow(title: "Focus") {
                    ValueStepper(value: minutes($model.settings.timer.focusDuration, 1...180), range: 1...180, label: Self.min)
                }
                SettingsRow(title: "Short break") {
                    ValueStepper(value: minutes($model.settings.timer.shortBreakDuration, 1...60), range: 1...60, label: Self.min)
                }
                SettingsRow(title: "Long break") {
                    ValueStepper(value: minutes($model.settings.timer.longBreakDuration, 1...90), range: 1...90, label: Self.min)
                }
                SettingsRow(title: "Rounds before a long break") {
                    ValueStepper(value: $model.settings.timer.roundsPerSet, range: 1...12) { "\($0)" }
                }
                SettingsRow(title: "Daily plan", detail: "Shown in the morning. Your timer still follows the usual rounds.") {
                    ValueStepper(value: Binding(get: { model.settings.comfort.plannedRounds ?? 0 },
                                                set: { model.settings.comfort.plannedRounds = $0 == 0 ? nil : $0 }),
                                 range: 0...24) { $0 == 0 ? "One set" : "\($0) \($0 == 1 ? "round" : "rounds")" }
                }
                ToggleRow(title: "Start breaks automatically", isOn: $model.settings.timer.autoStartBreaks)
                ToggleRow(
                    title: "Full-screen breaks",
                    detail: "Cover the screen with the break countdown. Press Esc to hide it.",
                    isOn: $model.settings.fullscreenBreaks)
                ToggleRow(title: "Start the next round automatically", isOn: $model.settings.timer.autoStartFocus, divider: false)
            }

            SettingsSection(title: "Reminders") {
                ToggleRow(title: "One minute left", detail: "Offer more time or an early break.", isOn: $model.settings.lastMinuteReminder)
                ToggleRow(title: "Break suggestions", detail: "Show a quiet suggestion during full-screen breaks.", isOn: $model.settings.breakSuggestions)
                ToggleRow(title: "Eye rests", detail: "After 20 minutes of focus, dim the screen for 20 seconds. Esc skips it. The timer keeps running.", isOn: $model.settings.eyeRests)
                ToggleRow(title: "Focus until my next meeting", detail: model.calendarHint,
                          isOn: Binding(get: { model.settings.calendarSuggestions }, set: { model.setCalendarSuggestions($0) }), divider: false)
            }

            SettingsSection(title: "Alerts") {
                ToggleRow(title: "Notifications", detail: "A banner when a round or break ends.", isOn: $model.settings.notificationsEnabled)
                ToggleRow(title: "Sounds", isOn: $model.settings.soundsEnabled, divider: model.settings.soundsEnabled)
                if model.settings.soundsEnabled {
                    SettingsRow(title: "Round ends") { SoundPicker(selection: $model.settings.focusEndSound) }
                    SettingsRow(title: "Break ends", divider: false) { SoundPicker(selection: $model.settings.breakEndSound) }
                }
            }

            ComfortSettingsView()
            if let updater = Updates.shared.updater { UpdateSettings(updater: updater) }

            SettingsSection(title: "Appearance") {
                SettingsRow(title: "Show Focus in") {
                    CapsuleSegmented(options: DisplayMode.allCases, selection: $model.settings.displayMode) { $0.title }
                }
                SettingsRow(title: "Keyboard shortcuts", divider: false) {
                    CapsuleButton(title: "Customize…", systemName: "keyboard", height: 28) {
                        SettingsNavigation.shared.page = .shortcuts
                    }
                }
            }

            SettingsSection(title: "Startup") {
                if LaunchAtLogin.managedByInstaller {
                    SettingsRow(title: "Open at login", detail: "On. The installer set Focus to open at login and restart if it quits unexpectedly.", divider: false) {
                        Text("On").font(Theme.captionMedium).foregroundStyle(Theme.secondaryText)
                    }
                } else {
                    ToggleRow(title: "Open at login", isOn: _launchAtLogin.binding, divider: launchError != nil)
                        .onChange(of: launchAtLogin) { _, enabled in
                            guard enabled != LaunchAtLogin.isEnabled else { return }
                            do {
                                try LaunchAtLogin.setEnabled(enabled)
                                launchError = LaunchAtLogin.requiresApproval
                                    ? "Approve Focus in System Settings › General › Login Items." : nil
                            } catch {
                                launchError = "Couldn't change the login item: \(error.localizedDescription)"
                                launchAtLogin = LaunchAtLogin.isEnabled
                            }
                        }
                    if let launchError { WarningNote(text: launchError) }
                }
            }
        }
    }

    static func min(_ value: Int) -> String { "\(value) min" }

    private func minutes(_ seconds: Binding<TimeInterval>, _ range: ClosedRange<Int>) -> Binding<Int> {
        Binding(
            get: { Int((seconds.wrappedValue / 60).rounded()) },
            set: { seconds.wrappedValue = TimeInterval(Swift.min(Swift.max($0, range.lowerBound), range.upperBound) * 60) })
    }
}

struct SoundPicker: View {
    @Binding var selection: SoundChoice

    var body: some View {
        HStack(spacing: 6) {
            CircleIconButton(systemName: "play.fill", size: 26, iconSize: 9, help: "Preview") {
                Sounds.play(selection)
            }
            CapsuleMenu(options: SoundChoice.allCases, selection: $selection) { $0.rawValue }
        }
    }
}

// MARK: - Tracking

struct TrackingSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(title: "Tracking", footer: "Everything stays on this Mac, in ~/Library/Application Support/Focus.") {
                ToggleRow(title: "Track apps during focus rounds", isOn: $model.settings.trackApps)
                ToggleRow(
                    title: "Track websites",
                    detail: "Reads the active tab's address in Dia, Safari, Chrome, Arc, Brave, Edge and Vivaldi. Only the domain is stored.",
                    isOn: $model.settings.trackBrowserDomains,
                    divider: !model.deniedBrowsers.isEmpty)
                    .disabled(!model.settings.trackApps)
                    .opacity(model.settings.trackApps ? 1 : 0.45)
                if !model.deniedBrowsers.isEmpty {
                    SettingsRow(
                        title: "Permission needed",
                        detail: "Focus can't read tabs in \(model.deniedBrowsers.map(\.displayName).joined(separator: ", ")).",
                        divider: false
                    ) {
                        CapsuleButton(title: "Open Settings", height: 28) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                                NSWorkspace.shared.open(url)
                            }
                            model.retryBrowserPermissions()
                        }
                    }
                }
            }

            SettingsSection(
                title: "Distractions",
                footer: "The timer turns amber as soon as you open a distracting app or site. After the delay a callout drops down. At three times the delay it shakes."
            ) {
                SettingsRow(title: "Call me out after") {
                    ValueStepper(value: seconds($model.settings.distractionThreshold), range: 5...300, step: 5) { "\($0)s" }
                }
                ToggleRow(title: "Show a callout", isOn: $model.settings.nudgeOnDistraction)
                ToggleRow(
                    title: "Strict mode",
                    detail: "Close the tab or hide the app if I ignore the callout.",
                    isOn: $model.settings.strictMode,
                    divider: false)
                    .disabled(!model.settings.nudgeOnDistraction)
                    .opacity(model.settings.nudgeOnDistraction ? 1 : 0.45)
            }

            SettingsSection(title: "Away", footer: "Time with no keyboard or mouse input doesn't count toward any app.") {
                SettingsRow(title: "Count me as away after", divider: false) {
                    ValueStepper(value: seconds($model.settings.idleThreshold), range: 30...1800, step: 30) {
                        TimeText.short(TimeInterval($0))
                    }
                }
            }
        }
    }

    private func seconds(_ value: Binding<TimeInterval>) -> Binding<Int> {
        Binding(get: { Int(value.wrappedValue) }, set: { value.wrappedValue = TimeInterval($0) })
    }
}

// MARK: - Apps & Sites

struct CategorySettings: View {
    @EnvironmentObject var model: AppModel
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _newDomain = SwiftUICore.State(wrappedValue: "")
    private var newDomain: String { get { _newDomain.wrappedValue } nonmutating set { _newDomain.wrappedValue = newValue } }
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _newCategory = SwiftUICore.State<AppCategory>(wrappedValue: .distracting)
    private var newCategory: AppCategory { get { _newCategory.wrappedValue } nonmutating set { _newCategory.wrappedValue = newValue } }
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _filter = SwiftUICore.State(wrappedValue: "")
    private var filter: String { get { _filter.wrappedValue } nonmutating set { _filter.wrappedValue = newValue } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Focus % counts time on anything not marked Distracting. A site's rule wins over its browser's. You can also right-click an app in the Session tab.")
                .font(Theme.text(12.5))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 16)

            SettingsSection(title: "Add") {
                HStack(spacing: 8) {
                    SettingsTextField(placeholder: "Site, e.g. youtube.com", text: _newDomain.binding, systemImage: "globe", onSubmit: addDomain)
                    CapsuleMenu(options: AppCategory.allCases, selection: _newCategory.binding, title: { $0.title }, dot: Theme.color(for:))
                    CapsuleButton(title: "Add", height: 30, action: addDomain)
                        .disabled(DomainNames.normalize(newDomain).isEmpty)
                        .opacity(DomainNames.normalize(newDomain).isEmpty ? 0.5 : 1)
                    Menu {
                        ForEach(recentApps, id: \.bundleID) { app in
                            Button(app.name) { addApp(bundleID: app.bundleID, name: app.name) }
                        }
                        Divider()
                        Button("Choose from Applications…", action: chooseApp)
                    } label: {
                        Label("App", systemImage: "plus")
                            .font(Theme.text(12.5, .semibold))
                            .foregroundStyle(Theme.primaryText)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(Capsule().fill(Theme.fill))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Add an app as \(newCategory.title)")
                }
                .padding(10)
            }

            SettingsTextField(placeholder: "Filter", text: _filter.binding, systemImage: "magnifyingglass")
                .padding(.bottom, 18)

            ForEach(Array(AppCategory.allCases.reversed())) { category in
                let rules = filteredRules(category)
                if !rules.isEmpty {
                    SettingsSection(title: "\(category.title) · \(rules.count)") {
                        LazyVStack(spacing: 0) {
                            ForEach(rules) { rule in
                                RuleRow(rule: rule, divider: rule.id != rules.last?.id)
                            }
                        }
                    }
                }
            }
        }
    }

    private func filteredRules(_ category: AppCategory) -> [CategoryRule] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return model.settings.rules
            .filter { $0.category == category }
            .filter { q.isEmpty || $0.displayName.lowercased().contains(q) || $0.pattern.lowercased().contains(q) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    private struct RecentApp { var bundleID: String; var name: String }

    /// Running apps + apps seen in history, so classifying is one click.
    private var recentApps: [RecentApp] {
        var seen = Set(model.settings.rules.filter { $0.kind == .app }.map { $0.pattern.lowercased() })
        var result: [RecentApp] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier, !seen.contains(id.lowercased()), id != Bundle.main.bundleIdentifier else { continue }
            seen.insert(id.lowercased())
            result.append(RecentApp(bundleID: id, name: app.localizedName ?? id))
        }
        for record in model.history.suffix(100) {
            for entry in record.usage where entry.key.domain == nil && !seen.contains(entry.key.bundleID.lowercased()) {
                seen.insert(entry.key.bundleID.lowercased())
                result.append(RecentApp(bundleID: entry.key.bundleID, name: entry.appName))
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func addDomain() {
        let domain = DomainNames.normalize(newDomain)
        guard !domain.isEmpty else { return }
        model.settings.setRule(.domain(domain, newCategory))
        newDomain = ""
    }

    private func addApp(bundleID: String, name: String) {
        model.settings.setRule(.app(bundleID, name, newCategory))
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { continue }
            let name = AppIconCache.shared.appName(for: id) ?? url.deletingPathExtension().lastPathComponent
            addApp(bundleID: id, name: name)
        }
    }
}

struct RuleRow: View {
    @EnvironmentObject var model: AppModel
    var rule: CategoryRule
    var divider = true
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _hovering = SwiftUICore.State(wrappedValue: false)
    private var hovering: Bool { get { _hovering.wrappedValue } nonmutating set { _hovering.wrappedValue = newValue } }

    init(rule: CategoryRule, divider: Bool = true) {
        self.rule = rule
        self.divider = divider
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                UsageIcon(
                    key: rule.kind == .app ? UsageKey(bundleID: rule.pattern) : UsageKey(bundleID: "com.apple.Safari", domain: rule.pattern),
                    name: rule.displayName, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(rule.displayName)
                        .font(Theme.text(13, .medium))
                        .foregroundStyle(Theme.primaryText)
                    if rule.pattern.caseInsensitiveCompare(rule.displayName) != .orderedSame {
                        Text(rule.pattern)
                            .font(Theme.text(11))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }
                Spacer()
                CapsuleMenu(
                    options: AppCategory.allCases,
                    selection: Binding(
                        get: { rule.category },
                        set: { newValue in
                            if let i = model.settings.rules.firstIndex(where: { $0.id == rule.id }) {
                                model.settings.rules[i].category = newValue
                            }
                        }),
                    title: { $0.title },
                    dot: Theme.color(for:))
                Button {
                    model.settings.rules.removeAll { $0.id == rule.id }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Theme.fill))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .opacity(hovering ? 1 : 0)
                .help("Remove rule")
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .contentShape(Rectangle())
            .onHover { h in withAnimation(.easeOut(duration: 0.1)) { hovering = h } }
            if divider {
                Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.leading, 44)
            }
        }
    }
}

// MARK: - Data

struct DataSettings: View {
    @EnvironmentObject var model: AppModel
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _confirmDelete = SwiftUICore.State(wrappedValue: false)
    private var confirmDelete: Bool { get { _confirmDelete.wrappedValue } nonmutating set { _confirmDelete.wrappedValue = newValue } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(
                title: "Your data",
                footer: "History, tasks and settings live outside the app, so updates never touch them. Each install also saves a copy in Backups first."
            ) {
                SettingsRow(title: "Rounds saved") {
                    Text("\(model.history.count)")
                        .font(Theme.text(13, .semibold).monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                }
                SettingsRow(title: "Location", detail: model.store.directory.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"), divider: false) {
                    CapsuleButton(title: "Show in Finder", height: 28) {
                        NSWorkspace.shared.activateFileViewerSelecting([model.store.directory])
                    }
                }
            }

            SettingsSection(title: "Export") {
                SettingsRow(title: "Timesheet", detail: "Save every round as a CSV file for Numbers, Excel or Sheets.", divider: false) {
                    CapsuleButton(title: "Export…", height: 28) { model.exportTimesheet() }
                        .disabled(model.history.isEmpty)
                }
            }

            SettingsSection(title: "Reset") {
                SettingsRow(title: "App & site categories", detail: "Put back the built-in Focus and Distracting lists.") {
                    CapsuleButton(title: "Restore", height: 28) { model.settings.rules = CategoryRule.defaults }
                }
                SettingsRow(title: "History", detail: "Delete every saved round. This can't be undone.", divider: false) {
                    CapsuleButton(title: "Delete…", tint: Theme.destructive, height: 28) { confirmDelete = true }
                }
            }

        }
        .confirmationDialog("Delete all focus history?", isPresented: _confirmDelete.binding) {
            Button("Delete History", role: .destructive) { model.deleteHistory() }
        } message: {
            Text("This can't be undone.")
        }
    }

}

struct ShortcutSettings: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var hotKeys = HotKeyCenter.shared

    var body: some View {
        let bindings = HotKeyCenter.Slot.bindings(model.settings)
        let assigned = HotKeyCenter.Slot.allCases.map { model.settings[keyPath: $0.key] }
        let slots = HotKeyCenter.Slot.allCases.filter { bindings[$0] != nil }
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(title: "From any app", footer: "Choose None to turn a shortcut off. Each combination can control one action.") {
                ForEach(slots, id: \.rawValue) { slot in
                    if let selected = bindings[slot] {
                        let choices = HotKeyPreset.allCases.filter {
                            $0 == .none || $0 == selected || !assigned.contains($0)
                        }
                        SettingsRow(title: slot.title, divider: slot != slots.last) {
                            CapsuleMenu(options: choices, selection: Binding(
                                get: { model.settings[keyPath: slot.key] },
                                set: { model.settings[keyPath: slot.key] = $0 }
                            )) { $0.title }
                        }
                        if hotKeys.registrationFailed(slot) {
                            WarningNote(text: "This shortcut is unavailable. Choose another combination.")
                        }
                    }
                }
            }
            SettingsSection(title: "With the panel open", footer: "Space and numbers work normally while typing. On a full-screen break, Esc hides the overlay and ⌘R returns to focus while the option is visible.") {
                shortcut("Start, pause or resume", "Space  /  ⌘↩")
                shortcut("Add 5 minutes of focus", "⌘+")
                shortcut("Break now", "⌘B")
                shortcut("Edit remaining time", "⌘T")
                shortcut("Undo stop or return to focus", "⌘R")
                if model.settings.displayMode == .floatingPill {
                    shortcut("Toggle compact pill", "⌘K")
                }
                shortcut("New task", "⌘N")
                shortcut("Switch tabs", "1–4  /  ⌘1–4")
                shortcut("Open history", "⌘5")
                shortcut("Settings", "⌘,")
                shortcut("Keyboard shortcuts", "⌘/")
                shortcut("Close panel", "Esc", divider: false)
            }
        }
    }

    private func shortcut(_ title: String, _ keys: String, divider: Bool = true) -> some View {
        SettingsRow(title: title, divider: divider) {
            Text(keys)
                .font(Theme.text(12, .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.86))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.fill))
        }
    }
}
#endif
