#if canImport(AppKit)
import AppKit
import CryptoKit
import FocusCore

/// Sends this Mac's focus status to the relay and keeps the friend list fresh.
/// One request does both: the reply to a presence update is the whole group.
@MainActor
final class FriendsClient: ObservableObject {
    enum Connection: Equatable {
        case off
        case connecting
        case connected
        case failed(String)
    }

    /// Everyone in the group except this Mac.
    @Published private(set) var friends: [FriendMember] = []
    @Published private(set) var connection: Connection = .off
    /// Your profile photo (a small JPEG), shared with the group.
    @Published private(set) var myPhoto: NSImage?
    /// Friends' photos by "memberID#version".
    @Published private var photos: [String: NSImage] = [:]
    /// The latest cheer from a friend, shown on the pill for a few seconds.
    @Published private(set) var incomingCheer: ReceivedCheer?
    /// When this Mac last cheered each friend (member id), for the relay's 30 s limit.
    @Published private(set) var cheeredAt: [String: Date] = [:]
    /// Called for each cheer that arrives (Focus posts a notification).
    var onCheer: ((ReceivedCheer) -> Void)?

    struct ReceivedCheer: Equatable, Identifiable {
        let id = UUID()
        var name: String
        var emoji: String
        var memberID: String
    }

    static let interval: TimeInterval = 20
    private static let identityFile = "friends-identity.json"
    private static let photoFile = "profile-photo.jpg"

    private let store: JSONStore
    private var identity: FriendIdentity?
    private var inFlight = false
    /// Bumped whenever the membership changes; replies from an older membership are dropped.
    private var generation = 0
    /// A leave that waits for the in-flight update, so the update can't re-add the member after the delete.
    private var pendingLeave: URLRequest?
    private var nextSyncAt = Date.distantPast
    private var lastSentStatus: FriendStatus?
    private var failures = 0
    /// The relay's clock minus ours, from the last reply.
    private var serverClockOffset: TimeInterval = 0
    private var myPhotoData: Data?
    /// The photo version the relay last reported for this Mac; when it differs from ours, the next update uploads.
    private var relayPhotoVersion: String??
    private var loadingPhotos: Set<String> = []
    private var lastSettings: FriendsSettings?
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    init(store: JSONStore) {
        self.store = store
        identity = store.load(FriendIdentity.self, from: Self.identityFile)
        if let data = try? Data(contentsOf: store.url(for: Self.photoFile)) {
            myPhotoData = data
            myPhoto = NSImage(data: data)
        }
    }

    /// Sets (or with nil, removes) your photo. It's cropped square and shrunk to a small JPEG first.
    /// Returns false if the image couldn't be read.
    @discardableResult
    func setPhoto(_ image: NSImage?) -> Bool {
        let url = store.url(for: Self.photoFile)
        if let image {
            guard let data = ProfilePhoto.jpeg(from: image) else { return false }
            do { try data.write(to: url, options: .atomic) } catch { return false }
            myPhotoData = data
            myPhoto = NSImage(data: data)
        } else {
            try? FileManager.default.removeItem(at: url)
            myPhotoData = nil
            myPhoto = nil
        }
        nextSyncAt = .distantPast
        return true
    }

    /// A friend's photo, fetched from the relay once per version. Nil until it loads, or if they have none.
    func photo(for member: FriendMember) -> NSImage? {
        guard let version = member.photoVersion else { return nil }
        let key = "\(member.id)#\(version)"
        if let image = photos[key] { return image }
        if !loadingPhotos.contains(key) { loadPhoto(member: member.id, key: key) }
        return nil
    }

    private func loadPhoto(member id: String, key: String) {
        guard let settings = lastSettings, let server = settings.server, let room = settings.roomKey,
              let identity, identity.room == room else { return }
        loadingPhotos.insert(key)
        var request = URLRequest(url: server.appendingPathComponent("v1/rooms/\(settings.code)/members/\(id)/photo"))
        request.setValue(identity.memberID.uuidString.lowercased(), forHTTPHeaderField: "X-Member-Id")
        request.setValue("Bearer \(identity.token)", forHTTPHeaderField: "Authorization")
        Task { [session] in
            let result = try? await session.data(for: request, delegate: NoRedirects.shared)
            if let (data, response) = result, (response as? HTTPURLResponse)?.statusCode == 200,
               let image = NSImage(data: data) {
                self.photos[key] = image
            } else {
                // Wait before trying again, so a missing photo isn't refetched on every render.
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
            self.loadingPhotos.remove(key)
        }
    }

    private var myPhotoVersion: String? {
        myPhotoData.map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined().prefix(16) }.map(String.init)
    }

    /// The relay's "now", so "offline" doesn't depend on either Mac's clock being right.
    func serverNow(_ now: Date = Date()) -> Date { now.addingTimeInterval(serverClockOffset) }

    /// Called every tick. Syncs on the interval, or right away when the activity changes.
    /// After a failure it waits for the retry time regardless of changes: 20s, then a minute after three in a row.
    /// `status` is costly to build, so it's called only when a sync is due.
    func tick(settings: FriendsSettings, activity: FriendActivity, now: Date, status: () -> FriendStatus) {
        guard settings.isReady, let room = settings.roomKey else {
            if connection != .off {
                generation += 1
                connection = .off
                friends = []
                lastSentStatus = nil
                relayPhotoVersion = nil
            }
            return
        }
        lastSettings = settings
        guard !inFlight else { return }
        if connection == .off { connection = .connecting }
        let changed = failures == 0 && lastSentStatus?.activity != activity
        guard changed || now >= nextSyncAt else { return }
        sync(settings: settings, room: room, status: status(), now: now)
    }

    /// Leaves the group on the relay (best effort) and forgets this Mac's membership in it.
    func leave(settings: FriendsSettings) {
        generation += 1
        if let identity, let room = settings.roomKey, identity.room == room, let server = settings.server {
            var request = URLRequest(url: server.appendingPathComponent(
                "v1/rooms/\(settings.code)/members/\(identity.memberID.uuidString.lowercased())"))
            request.httpMethod = "DELETE"
            request.setValue("Bearer \(identity.token)", forHTTPHeaderField: "Authorization")
            if inFlight { pendingLeave = request } else { send(request) }
        }
        identity = nil
        store.remove(Self.identityFile)
        friends = []
        lastSentStatus = nil
        relayPhotoVersion = nil
        failures = 0
        nextSyncAt = .distantPast
        connection = .off
    }

    private func sync(settings: FriendsSettings, room: String, status: FriendStatus, now: Date) {
        guard let server = settings.server else { return }
        let identity = identity(for: room)
        inFlight = true
        lastSentStatus = status
        nextSyncAt = now.addingTimeInterval(Self.interval)

        struct Body: Encodable {
            var memberId: String
            var token: String
            var name: String
            var status: FriendStatus
            /// Base64 JPEG to set, "" to remove; left out when the relay already has the right photo.
            var photo: String?
        }
        // Unknown (first update for this membership) or different from ours: send the photo.
        let photo: String? = relayPhotoVersion == .some(myPhotoVersion)
            ? nil : (myPhotoData?.base64EncodedString() ?? "")
        var request = URLRequest(url: server.appendingPathComponent("v1/rooms/\(settings.code)/presence"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(Body(
            memberId: identity.memberID.uuidString.lowercased(), token: identity.token,
            name: settings.trimmedName, status: status, photo: photo))
        let me = identity.memberID.uuidString.lowercased()
        let generation = generation
        let sentAt = Date()

        Task { [session] in
            let result: Result<FriendRoom, Error>
            do {
                let (data, response) = try await session.data(for: request, delegate: NoRedirects.shared)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 {
                    result = .success(try JSONDecoder().decode(FriendRoom.self, from: data))
                } else {
                    struct ErrorBody: Decodable { var error: String }
                    let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error ?? "Server error \(code)"
                    result = .failure(RelayError(message: message))
                }
            } catch {
                result = .failure(error)
            }
            self.finish(result, me: me, generation: generation, sentAt: sentAt)
        }
    }

    private func finish(_ result: Result<FriendRoom, Error>, me: String, generation: Int, sentAt: Date) {
        inFlight = false
        if let leave = pendingLeave {
            pendingLeave = nil
            send(leave)
        }
        // The membership changed while this was in flight (left, joined another group, turned off).
        guard generation == self.generation else { return }
        switch result {
        case .success(let room):
            failures = 0
            let received = Date()
            // Halfway through the round trip is the best guess for when the relay stamped its time.
            let midpoint = sentAt.addingTimeInterval(received.timeIntervalSince(sentAt) / 2)
            serverClockOffset = room.serverDate.timeIntervalSince(midpoint)
            friends = room.members.filter { $0.id != me }
            receive(room.cheers ?? [])
            relayPhotoVersion = .some(room.members.first { $0.id == me }?.photoVersion)
            // The relay has an older photo (or one we removed): upload on the next tick.
            if relayPhotoVersion != .some(myPhotoVersion) { nextSyncAt = .distantPast }
            connection = .connected
        case .failure(let error):
                failures += 1
            nextSyncAt = Date().addingTimeInterval(failures >= 3 ? 60 : Self.interval)
            if let relay = error as? RelayError {
                connection = .failed(relay.message.prefix(1).uppercased() + relay.message.dropFirst())
            } else if (error as? URLError)?.code == .notConnectedToInternet {
                connection = .failed("You're offline")
            } else {
                connection = .failed("Can't reach the server")
            }
        }
    }

    /// True while the relay would refuse another cheer to this friend.
    func canCheer(_ member: FriendMember, now: Date = Date()) -> Bool {
        guard let last = cheeredAt[member.id] else { return true }
        return now.timeIntervalSince(last) >= FriendCheer.gap
    }

    /// Sends a cheer (one emoji from `FriendCheer.emoji`). It reaches the friend with their next update.
    func cheer(_ member: FriendMember, emoji: String) {
        guard FriendCheer.emoji.contains(emoji), canCheer(member),
              let settings = lastSettings, settings.isReady, let server = settings.server,
              let room = settings.roomKey, let identity, identity.room == room else { return }
        struct Body: Encodable { var memberId, token, to, emoji: String }
        var request = URLRequest(url: server.appendingPathComponent("v1/rooms/\(settings.code)/cheer"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(Body(
            memberId: identity.memberID.uuidString.lowercased(), token: identity.token, to: member.id, emoji: emoji))
        // Start the cooldown now so a double click can't send twice; give it back if the relay didn't take it.
        cheeredAt[member.id] = Date()
        let id = member.id
        Task { [session] in
            let status = ((try? await session.data(for: request, delegate: NoRedirects.shared))?.1 as? HTTPURLResponse)?.statusCode
            if status != 204 && status != 429 { self.cheeredAt[id] = nil }
        }
    }

    private func receive(_ cheers: [FriendCheer]) {
        let names = Dictionary(friends.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        for cheer in cheers.sorted(by: { $0.at < $1.at }) {
            guard FriendCheer.emoji.contains(cheer.emoji), let name = names[cheer.from] else { continue }
            let received = ReceivedCheer(name: name, emoji: cheer.emoji, memberID: cheer.from)
            incomingCheer = received
            onCheer?(received)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if self?.incomingCheer?.id == received.id { self?.incomingCheer = nil }
            }
        }
    }

    /// The saved identity for this group, or a new one.
    private func identity(for room: String) -> FriendIdentity {
        if let identity, identity.room == room { return identity }
        let fresh = FriendIdentity(room: room)
        identity = fresh
        try? store.save(fresh, to: Self.identityFile)
        // The token is the only thing that lets someone post as you; keep it readable by you alone.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.url(for: Self.identityFile).path)
        return fresh
    }

    private func send(_ request: URLRequest) {
        Task { [session] in _ = try? await session.data(for: request, delegate: NoRedirects.shared) }
    }
}

/// Relay requests carry the member token, so they never follow a redirect to another address.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = NoRedirects()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private struct RelayError: Error {
    var message: String
}

/// Turns any image into the small square JPEG the relay accepts (at most 16 KB).
enum ProfilePhoto {
    static let side: CGFloat = 160

    static func jpeg(from image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let edge = min(w, h)
        guard edge > 0, let square = cg.cropping(to: CGRect(x: (w - edge) / 2, y: (h - edge) / 2, width: edge, height: edge)) else { return nil }
        let px = Int(side)
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(square, in: CGRect(x: 0, y: 0, width: px, height: px))
        guard let small = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: small)
        for quality in [0.85, 0.7, 0.55, 0.4] {
            if let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]), data.count <= 16 * 1024 {
                return data
            }
        }
        return nil
    }

    /// Downloads a photo from a Slack avatar link (the only kind of link accepted).
    static func fromSlack(_ link: String) async -> NSImage? {
        guard let url = SlackPhoto.validated(SlackPhoto.small(link)) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request, delegate: NoRedirects.shared),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 5_000_000 else { return nil }
        return NSImage(data: data)
    }
}
#endif

