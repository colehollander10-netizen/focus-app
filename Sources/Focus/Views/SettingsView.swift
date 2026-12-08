#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI
import UniformTypeIdentifiers

/// Standalone settings window (a SwiftUI `Settings` scene can't be opened reliably from an LSUIElement app on macOS 14+).
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView().environmentObject(AppModel.shared))
            let window = NSWindow(contentViewController: hosting)
            window.title = "Focus Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.titlebarAppearsTransparent = false
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 600, height: 560))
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

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            TrackingSettings()
                .tabItem { Label("Tracking", systemImage: "eye") }
            CategorySettings()
                .tabItem { Label("Apps & Sites", systemImage: "square.grid.2x2") }
            DataSettings()
                .tabItem { Label("Data", systemImage: "externaldrive") }
        }
        .padding(12)
        .frame(width: 600, height: 560)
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
        Form {
            Section("Timer") {
                MinutesStepper(title: "Focus", seconds: $model.settings.timer.focusDuration, range: 1...180)
                MinutesStepper(title: "Short break", seconds: $model.settings.timer.shortBreakDuration, range: 1...60)
                MinutesStepper(title: "Long break", seconds: $model.settings.timer.longBreakDuration, range: 1...90)
                Stepper(value: $model.settings.timer.roundsPerSet, in: 1...12) {
                    LabeledContent("Rounds before long break", value: "\(model.settings.timer.roundsPerSet)")
                }
                Toggle("Start breaks automatically", isOn: $model.settings.timer.autoStartBreaks)
                Toggle("Start next focus round automatically", isOn: $model.settings.timer.autoStartFocus)
            }

            Section("Alerts") {
                Toggle("Notifications at transitions", isOn: $model.settings.notificationsEnabled)
                Toggle("Play sounds", isOn: $model.settings.soundsEnabled)
                if model.settings.soundsEnabled {
                    SoundPicker(title: "Focus round ends", selection: $model.settings.focusEndSound)
                    SoundPicker(title: "Break ends", selection: $model.settings.breakEndSound)
                }
            }

            Section("Display") {
                Picker("Show Focus in", selection: $model.settings.displayMode) {
                    ForEach(DisplayMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Open Focus shortcut", selection: $model.settings.hotKey) {
                    ForEach(HotKeyPreset.allCases) { Text($0.title).tag($0) }
                }
                if HotKeyCenter.shared.registrationFailed {
                    Text("That shortcut is taken by another app. Pick a different one.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Toggle("Launch at login", isOn: _launchAtLogin.binding)
                    .onChange(of: launchAtLogin) { _, enabled in
                        guard enabled != LaunchAtLogin.isEnabled else { return }
                        do {
                            try LaunchAtLogin.setEnabled(enabled)
                            launchError = LaunchAtLogin.requiresApproval
                                ? "Approve Focus in System Settings › General › Login Items." : nil
                        } catch {
                            launchError = "Couldn't change login item: \(error.localizedDescription). Run Focus from Focus.app (scripts/make-app.sh)."
                            launchAtLogin = LaunchAtLogin.isEnabled
                        }
                    }
                if let launchError {
                    Text(launchError).font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct MinutesStepper: View {
    var title: String
    @Binding var seconds: TimeInterval
    var range: ClosedRange<Int>

    var body: some View {
        let minutes = Binding<Int>(
            get: { Int((seconds / 60).rounded()) },
            set: { seconds = TimeInterval(min(max($0, range.lowerBound), range.upperBound) * 60) })
        Stepper(value: minutes, in: range) {
            LabeledContent(title, value: "\(minutes.wrappedValue) min")
        }
    }
}

struct SoundPicker: View {
    var title: String
    @Binding var selection: SoundChoice

    var body: some View {
        HStack {
            Picker(title, selection: $selection) {
                ForEach(SoundChoice.allCases) { Text($0.rawValue).tag($0) }
            }
            Button {
                Sounds.play(selection)
            } label: {
                Image(systemName: "speaker.wave.2.fill")
            }
            .buttonStyle(.borderless)
            .help("Preview")
        }
    }
}

// MARK: - Tracking

struct TrackingSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Track apps during focus rounds", isOn: $model.settings.trackApps)
                Toggle("Track website domains in browsers", isOn: $model.settings.trackBrowserDomains)
                    .disabled(!model.settings.trackApps)
                Text("Reads the active tab's address in Dia, Safari, Chrome, Arc, Brave, Edge and Vivaldi via AppleScript. macOS asks once per browser for Automation permission. Only the domain is stored.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !model.deniedBrowsers.isEmpty {
                    HStack {
                        Text("Permission denied for \(model.deniedBrowsers.map(\.displayName).joined(separator: ", ")).")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Open Automation Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                                NSWorkspace.shared.open(url)
                            }
                            model.retryBrowserPermissions()
                        }
                    }
                }
            } header: {
                Text("Tracking")
            } footer: {
                Text("Everything stays on this Mac in ~/Library/Application Support/Focus.")
            }

            Section {
                Stepper(value: $model.settings.distractionThreshold, in: 5...300, step: 5) {
                    LabeledContent("Call me out after", value: "\(Int(model.settings.distractionThreshold))s on a distracting app or site")
                }
                Toggle("Drop a callout from the menu bar", isOn: $model.settings.nudgeOnDistraction)
                Toggle("Strict mode: close the tab or hide the app if I ignore it", isOn: $model.settings.strictMode)
                    .disabled(!model.settings.nudgeOnDistraction)
            } header: {
                Text("Distractions")
            } footer: {
                Text("The menu bar timer turns orange as soon as you open a distracting app or site. After the delay, a callout drops down. At three times the delay it turns red, shakes, and keeps at it every 20 seconds.")
            }

            Section("Away") {
                Stepper(value: $model.settings.idleThreshold, in: 30...1800, step: 30) {
                    LabeledContent("Count as away after", value: TimeText.short(model.settings.idleThreshold) + " idle")
                }
                Text("Time with no keyboard or mouse input isn't attributed to any app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Categories

struct CategorySettings: View {
    @EnvironmentObject var model: AppModel
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _newDomain = SwiftUICore.State(wrappedValue: "")
    private var newDomain: String { get { _newDomain.wrappedValue } nonmutating set { _newDomain.wrappedValue = newValue } }
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _newDomainCategory = SwiftUICore.State<AppCategory>(wrappedValue: .distracting)
    private var newDomainCategory: AppCategory { get { _newDomainCategory.wrappedValue } nonmutating set { _newDomainCategory.wrappedValue = newValue } }
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _filter = SwiftUICore.State(wrappedValue: "")
    private var filter: String { get { _filter.wrappedValue } nonmutating set { _filter.wrappedValue = newValue } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Focus % counts time on anything not marked Distracting. Site rules override the browser's app rule. Tip: right-click an app in the Session tab to classify it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                TextField("Add a site, e.g. youtube.com", text: _newDomain.binding)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addDomain)
                Picker("", selection: _newDomainCategory.binding) {
                    ForEach(AppCategory.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 120)
                Button("Add Site", action: addDomain)
                    .disabled(DomainNames.normalize(newDomain).isEmpty)
                Menu("Add App") {
                    ForEach(recentApps, id: \.bundleID) { app in
                        Button(app.name) { addApp(bundleID: app.bundleID, name: app.name) }
                    }
                    Divider()
                    Button("Choose from Applications…", action: chooseApp)
                }
                .frame(width: 100)
            }

            TextField("Filter", text: _filter.binding)
                .textFieldStyle(.roundedBorder)

            List {
                ForEach(Array(AppCategory.allCases.reversed())) { category in
                    let rules = filteredRules(category)
                    if !rules.isEmpty {
                        Section(category.title) {
                            ForEach(rules) { rule in
                                RuleRow(rule: rule)
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
        .padding(8)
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
        model.settings.setRule(.domain(domain, newDomainCategory))
        newDomain = ""
    }

    private func addApp(bundleID: String, name: String) {
        model.settings.setRule(.app(bundleID, name, newDomainCategory))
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

    var body: some View {
        HStack(spacing: 10) {
            UsageIcon(
                key: rule.kind == .app ? UsageKey(bundleID: rule.pattern) : UsageKey(bundleID: "com.apple.Safari", domain: rule.pattern),
                name: rule.displayName, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(rule.displayName)
                Text(rule.pattern).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("", selection: Binding(
                get: { rule.category },
                set: { newValue in
                    if let i = model.settings.rules.firstIndex(where: { $0.id == rule.id }) {
                        model.settings.rules[i].category = newValue
                    }
                })
            ) {
                ForEach(AppCategory.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 120)
            Button {
                model.settings.rules.removeAll { $0.id == rule.id }
            } label: {
                Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Remove rule")
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Data

struct DataSettings: View {
    @EnvironmentObject var model: AppModel
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _confirmDelete = SwiftUICore.State(wrappedValue: false)
    private var confirmDelete: Bool { get { _confirmDelete.wrappedValue } nonmutating set { _confirmDelete.wrappedValue = newValue } }

    var body: some View {
        Form {
            Section("Storage") {
                LabeledContent("Location", value: model.store.directory.path)
                LabeledContent("Rounds saved", value: "\(model.history.count)")
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([model.store.directory])
                }
            }
            Section("Reset") {
                Button("Restore default app & site categories") {
                    model.settings.rules = CategoryRule.defaults
                }
                Button("Delete all history…", role: .destructive) { confirmDelete = true }
            }
            Section("About") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
                Text("Space pauses/resumes and Esc collapses while the panel is focused. Right-click the pill for more.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete all focus history?", isPresented: _confirmDelete.binding) {
            Button("Delete History", role: .destructive) { model.deleteHistory() }
        } message: {
            Text("This can't be undone.")
        }
    }
}
#endif
