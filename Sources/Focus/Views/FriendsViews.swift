#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Avatar

/// The friend's photo (initials until it loads, or if they have none), with a ring:
/// green focusing, orange distracted, teal on a break.
struct FriendAvatar: View {
    var id: String
    var name: String
    var image: NSImage?
    /// nil when the friend is offline.
    var activity: FriendActivity?
    var size: CGFloat = 24
    /// Draws a dark gap around the disc, for avatars that overlap in a stack.
    var separated = false

    var body: some View {
        let ring = Self.ringColor(activity)
        let ringWidth = max(1.5, size * 0.08)
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Circle().fill(Self.color(for: id).gradient)
                    Text(Self.initials(name))
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        // Always leave room for the ring, so avatars line up whether or not one is drawn.
        .padding(ringWidth + 1)
        .overlay {
            if let ring { Circle().strokeBorder(ring, lineWidth: ringWidth) }
        }
        .padding(separated ? 1 : 0)
        .background { if separated { Circle().fill(Color.black.opacity(0.85)) } }
        .saturation(activity == nil ? 0 : 1)
        .opacity(activity == nil ? 0.5 : 1)
    }

    static func ringColor(_ activity: FriendActivity?) -> Color? {
        switch activity {
        case .focusing: return Theme.focusGreen
        case .distracted: return Theme.warning
        case .onBreak: return Theme.breakBlue
        case .idle, nil: return nil
        }
    }

    /// A stable color per member, from a palette that reads well under white initials.
    static func color(for id: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.35, green: 0.47, blue: 0.95), Color(red: 0.62, green: 0.40, blue: 0.92),
            Color(red: 0.93, green: 0.36, blue: 0.53), Color(red: 0.20, green: 0.66, blue: 0.80),
            Color(red: 0.95, green: 0.55, blue: 0.20), Color(red: 0.30, green: 0.70, blue: 0.45),
        ]
        var hash: UInt32 = 5381
        for byte in id.utf8 { hash = (hash &* 33) &+ UInt32(byte) }
        return palette[Int(hash % UInt32(palette.count))]
    }

    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
        let letters = words.prefix(2).compactMap(\.first)
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }
}

// MARK: - Panel tab

struct FriendsTabView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let settings = model.settings.friends
        let client = model.friends
        if !settings.isReady {
            EmptyStateView(
                systemName: "person.2",
                title: "Focus with friends",
                message: "See who's focusing and how their day is going. Only your status, focus time and score are shared.",
                action: ("Set Up", { SettingsWindowController.shared.show(pane: .friends) }))
        } else if client.friends.isEmpty {
            switch client.connection {
            case .failed(let message):
                EmptyStateView(
                    systemName: "wifi.exclamationmark",
                    title: message,
                    message: "Focus keeps trying in the background.",
                    action: ("Settings", { SettingsWindowController.shared.show(pane: .friends) }))
            case .connected:
                EmptyStateView(
                    systemName: "person.badge.plus",
                    title: "No one else here yet",
                    message: "Send your invite link. Friends who open it join this group.",
                    action: ("Copy Invite Link", { copyInvite(settings) }))
            case .off, .connecting:
                EmptyStateView(systemName: "ellipsis", title: "Connecting", message: "Looking for your friends.")
            }
        } else {
            let now = client.serverNow(model.now)
            let rows = client.friends
                .map { (member: $0, activity: $0.activity(serverNow: now)) }
                .sorted { a, b in
                    let ra = Self.rank(a.activity), rb = Self.rank(b.activity)
                    if ra != rb { return ra < rb }
                    return a.member.status.todayFocusSeconds > b.member.status.todayFocusSeconds
                }
            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(rows, id: \.member.id) { row in
                            FriendRow(member: row.member, activity: row.activity, photo: client.photo(for: row.member),
                                      canCheer: client.canCheer(row.member, now: model.now)) { emoji in
                                client.cheer(row.member, emoji: emoji)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    if case .failed(let message) = client.connection {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                        Text(message)
                    }
                    Spacer()
                    Button("Copy Invite Link") { copyInvite(settings) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.secondaryText)
                }
                .font(Theme.caption)
                .foregroundStyle(Theme.tertiaryText)
                .padding(.horizontal, 6)
            }
        }
    }

    /// Focusing first, then distracted, on a break, not focusing, offline.
    private static func rank(_ activity: FriendActivity?) -> Int {
        switch activity {
        case .focusing: return 0
        case .distracted: return 1
        case .onBreak: return 2
        case .idle: return 3
        case nil: return 4
        }
    }

    private func copyInvite(_ settings: FriendsSettings) {
        guard let link = settings.inviteLink else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link.absoluteString, forType: .string)
    }
}

/// Photo · name and status · focus time today and focus score.
struct FriendRow: View {
    var member: FriendMember
    var activity: FriendActivity?
    var photo: NSImage?
    /// False for 30 s after cheering this friend (the relay's limit).
    var canCheer = true
    var onCheer: (String) -> Void = { _ in }
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _hovering = SwiftUICore.State(wrappedValue: false)
    private var hovering: Bool { get { _hovering.wrappedValue } nonmutating set { _hovering.wrappedValue = newValue } }

    init(member: FriendMember, activity: FriendActivity?, photo: NSImage?, canCheer: Bool = true,
         onCheer: @escaping (String) -> Void = { _ in }) {
        self.member = member
        self.activity = activity
        self.photo = photo
        self.canCheer = canCheer
        self.onCheer = onCheer
    }

    var body: some View {
        HStack(spacing: 10) {
            FriendAvatar(id: member.id, name: member.name, image: photo, activity: activity, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(member.name)
                    .font(Theme.bodyMedium)
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Text(statusText)
                    .font(Theme.caption)
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if hovering && activity != nil {
                cheerButtons.transition(.opacity)
            } else {
                stats.transition(.opacity)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 42)
        .hoverHighlight()
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
    }

    /// One tap sends a cheer. It shows on their pill with their next update.
    @ViewBuilder private var cheerButtons: some View {
        if canCheer {
            HStack(spacing: 2) {
                ForEach(FriendCheer.emoji, id: \.self) { emoji in
                    Button { onCheer(emoji) } label: {
                        Text(emoji)
                            .font(.system(size: 15))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Theme.fill))
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressScaleStyle())
                    .help("Cheer \(member.name) on")
                    .accessibilityLabel("Cheer \(member.name) on with \(emoji)")
                }
            }
        } else {
            Text("Cheer sent")
                .font(Theme.captionMedium)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var stats: some View {
        let status = member.status
        return VStack(alignment: .trailing, spacing: 1) {
                Text(TimeText.short(TimeInterval(status.todayFocusSeconds)))
                    .font(Theme.bodyMedium.monospacedDigit())
                    .foregroundStyle(Theme.primaryText)
                Text(status.focusPercent.map { "\($0)% score" } ?? "no score yet")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.tertiaryText)
            }
            .help("Focus time today and focus score (share of focus time spent off distracting apps and sites)")
    }

    private var statusText: String {
        switch activity {
        case .focusing: return "Focusing"
        case .distracted: return "Distracted"
        case .onBreak: return "On a break"
        case .idle: return "Not focusing"
        case nil: return "Offline · \(member.lastSeen.formatted(.relative(presentation: .named)))"
        }
    }

    private var statusColor: Color {
        switch activity {
        case .focusing: return Theme.focusGreen
        case .distracted: return Theme.warning
        case .onBreak: return Theme.breakBlue
        case .idle, nil: return Theme.tertiaryText
        }
    }
}

/// Up to three photos of friends who are focusing right now, for the menu bar item.
struct MenuBarFriends: View {
    @EnvironmentObject var model: AppModel
    var size: CGFloat = 12

    var body: some View {
        let now = model.friends.serverNow(model.now)
        let focusing = model.friends.friends.filter { $0.activity(serverNow: now) == .focusing }
        if !focusing.isEmpty {
            HStack(spacing: -size / 3) {
                ForEach(Array(focusing.prefix(3).enumerated()), id: \.element.id) { index, member in
                    FriendAvatar(id: member.id, name: member.name, image: model.friends.photo(for: member),
                                 activity: .focusing, size: size, separated: true)
                        .zIndex(Double(3 - index))
                }
            }
            .help(focusing.map(\.name).joined(separator: ", ") + " focusing")
        }
    }
}

/// The pill's friend slot: a cheer bubble for a few seconds when one arrives, otherwise who's focusing.
struct PillFriends: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            if let cheer = model.friends.incomingCheer {
                HStack(spacing: 4) {
                    Text(cheer.emoji).font(.system(size: 13))
                    Text(cheer.name)
                        .font(Theme.captionMedium)
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 64, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(Capsule().fill(Theme.fill))
                .help("\(cheer.name) cheered you on")
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else {
                MenuBarFriends(size: 20)
                    .transition(.opacity)
            }
        }
        .animation(Theme.spring, value: model.friends.incomingCheer)
    }
}

// MARK: - Settings page

struct FriendsSettingsPage: View {
    @EnvironmentObject var model: AppModel
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _copied = SwiftUICore.State(wrappedValue: false)
    private var copied: Bool { get { _copied.wrappedValue } nonmutating set { _copied.wrappedValue = newValue } }
    private var _slackLink = SwiftUICore.State(wrappedValue: "")
    private var slackLink: String { get { _slackLink.wrappedValue } nonmutating set { _slackLink.wrappedValue = newValue } }
    private var _importing = SwiftUICore.State(wrappedValue: false)
    private var importing: Bool { get { _importing.wrappedValue } nonmutating set { _importing.wrappedValue = newValue } }
    private var _photoError = SwiftUICore.State<String?>(wrappedValue: nil)
    private var photoError: String? { get { _photoError.wrappedValue } nonmutating set { _photoError.wrappedValue = newValue } }

    var body: some View {
        let settings = model.settings.friends
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(
                title: "Sharing",
                footer: "Friends see whether you're focusing, your focus time today and your focus score. App and site names, tasks and timers never leave this Mac."
            ) {
                ToggleRow(title: "Share my focus with friends", isOn: $model.settings.friends.enabled)
                SettingsRow(title: "Your name", detail: "What friends see next to your photo.") {
                    SettingsTextField(placeholder: "Name", text: $model.settings.friends.displayName)
                        .frame(width: 200)
                }
                SettingsRow(title: "Photo", detail: "A square photo works best.") {
                    HStack(spacing: 8) {
                        FriendAvatar(id: "me", name: model.settings.friends.trimmedName,
                                     image: model.friends.myPhoto, activity: .idle, size: 28)
                        if model.friends.myPhoto != nil {
                            CapsuleButton(title: "Remove", height: 28) { model.friends.setPhoto(nil) }
                        }
                        CapsuleButton(title: "Choose…", height: 28) { choosePhoto() }
                    }
                    .fixedSize()
                }
                SettingsRow(title: "Use your Slack photo", detail: slackDetail, divider: false) {
                    SettingsTextField(placeholder: "Paste the image link", text: _slackLink.binding, onSubmit: importSlackPhoto)
                        .frame(width: 200)
                        .disabled(importing)
                }
            }

            SettingsSection(
                title: "Group",
                footer: "Everyone with the same friend code sees each other. Treat it like a password."
            ) {
                SettingsRow(title: "Friend code", detail: "Or paste a friend's invite link here.") {
                    HStack(spacing: 6) {
                        SettingsTextField(placeholder: "k7qm-3xvd-9fhw-tz2p", text: codeBinding)
                            .frame(width: 190)
                        CapsuleButton(title: "New", height: 28) { newGroup() }
                            .fixedSize()
                            .help("Start a new group with a fresh code")
                    }
                }
                SettingsRow(title: "Server", detail: "The relay that passes status between Macs.") {
                    SettingsTextField(placeholder: "https://…workers.dev", text: serverBinding)
                        .frame(width: 260)
                }
                SettingsRow(title: "Invite", detail: inviteDetail(settings), divider: false) {
                    HStack(spacing: 6) {
                        if settings.isReady {
                            CapsuleButton(title: "Leave", tint: Theme.destructive, height: 28) { leave() }
                        }
                        CapsuleButton(title: copied ? "Copied" : "Copy Link", height: 28) { copyInvite() }
                            .disabled(settings.inviteLink == nil)
                            .opacity(settings.inviteLink == nil ? 0.45 : 1)
                    }
                }
            }
        }
    }

    private var slackDetail: String {
        if let photoError { return photoError }
        if importing { return "Downloading…" }
        return "In Slack, right-click your profile photo › Copy Image Address, then paste it here and press Return."
    }

    private func choosePhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a photo for your friends to see"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        photoError = NSImage(contentsOf: url).map { model.friends.setPhoto($0) } == true ? nil : "Focus couldn't read that image."
    }

    private func importSlackPhoto() {
        let link = slackLink
        guard SlackPhoto.validated(SlackPhoto.small(link)) != nil else {
            photoError = "That isn't a Slack photo link (it starts with https://avatars.slack-edge.com/)."
            return
        }
        importing = true
        photoError = nil
        Task { @MainActor in
            let image = await ProfilePhoto.fromSlack(link)
            importing = false
            if let image, model.friends.setPhoto(image) {
                slackLink = ""
            } else {
                photoError = "Couldn't download that photo. Check the link and try again."
            }
        }
    }

    private var codeBinding: Binding<String> {
        Binding(
            get: { model.settings.friends.code },
            set: { if !model.settings.friends.applyInvite($0) { model.settings.friends.code = FriendCode.normalize($0) } })
    }

    // A pasted invite link fills in both fields, wherever it lands.
    private var serverBinding: Binding<String> {
        Binding(
            get: { model.settings.friends.serverURL },
            set: { if !model.settings.friends.applyInvite($0) { model.settings.friends.serverURL = $0 } })
    }

    private func inviteDetail(_ settings: FriendsSettings) -> String {
        if settings.server == nil { return "Add the server address first." }
        if !FriendCode.isValid(settings.code) { return "Pick New for a friend code, or paste one a friend sent you." }
        if settings.trimmedName.isEmpty { return "Add your name to connect." }
        if !settings.enabled { return "Turn on sharing to connect." }
        switch model.friends.connection {
        case .connected: return "Connected. Send the link to a friend; opening it on their Mac joins this group."
        case .failed(let message): return message
        case .off, .connecting: return "Connecting…"
        }
    }

    private func newGroup() {
        if model.settings.friends.isReady { model.friends.leave(settings: model.settings.friends) }
        model.settings.friends.code = FriendCode.generate()
    }

    private func leave() {
        model.friends.leave(settings: model.settings.friends)
        model.settings.friends.code = ""
        model.settings.friends.enabled = false
    }

    private func copyInvite() {
        guard let link = model.settings.friends.inviteLink else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link.absoluteString, forType: .string)
        withAnimation(Theme.quickSpring) { copied = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            withAnimation(Theme.quickSpring) { copied = false }
        }
    }
}
#endif
