// GSEC (R-2701 B1): the welcome message of a group, channel or community (stored in its announcements channel).
//
//   timeline (encrypted)  eu.geopot.gsec.welcome  {"body":"…","version":1}  re-post: {"body":"…","repost_of":"$orig","version":1}
//   state                 eu.geopot.gsec.welcome  ""  {"enabled":true,"event_id":"$orig","version":1}  off: {"enabled":false,"version":1}
// The text is only in the encrypted event; the state carries a flag and an ID. Megolm keys from before a join are not
// shared, so devices of members with PL ≥ 50 re-post the welcome after someone joins (random 5–60 s delay, re-checked,
// at most once per room per 10 minutes per device). The new member sees the newest decryptable welcome sent after
// their join as a card; everybody else never sees welcome events (hidden in the timeline).
import Foundation
import GsecRooms

public enum GsecWelcomeEventType {
    public static let welcome = "eu.geopot.gsec.welcome"
}

public struct GsecWelcomeContent: Equatable, Sendable {
    public static let currentVersion = 1
    public static let maxLength = 1000

    public var body: String
    public var repostOf: String?
    public var version: Int

    public init(body: String, repostOf: String? = nil, version: Int = GsecWelcomeContent.currentVersion) {
        self.body = body
        self.repostOf = repostOf
        self.version = version
    }

    public init?(content: [String: Any]) {
        guard let version = CommunityJSON.int(content["version"]), version >= 1,
              let body = content["body"] as? String, !body.isEmpty else { return nil }
        self.version = version
        self.body = body
        repostOf = (content["repost_of"] as? String).flatMap { $0.hasPrefix("$") ? $0 : nil }
    }

    /// From an event or a content JSON.
    public init?(eventJSON: String?) {
        guard let content = GsecJSON.content(ofEvent: eventJSON) else { return nil }
        self.init(content: content)
    }

    public var content: [String: Any] {
        var content: [String: Any] = ["body": body, "version": version]
        if let repostOf { content["repost_of"] = repostOf }
        return content
    }

    public var json: String { GsecJSON.string(content) }

    /// The text as the admin typed it, trimmed and cut to 1000 characters.
    public static func normalized(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLength))
    }
}

public struct GsecWelcomeState: Equatable, Sendable {
    public var enabled: Bool
    public var eventID: String?
    public var version: Int

    public init(enabled: Bool, eventID: String? = nil, version: Int = GsecWelcomeContent.currentVersion) {
        self.enabled = enabled
        self.eventID = enabled ? eventID : nil
        self.version = version
    }

    public static let off = GsecWelcomeState(enabled: false)

    /// nil for no state / `{}`.
    public init?(content: [String: Any]) {
        guard let version = CommunityJSON.int(content["version"]), version >= 1 else { return nil }
        self.version = version
        enabled = CommunityJSON.bool(content["enabled"]) ?? false
        eventID = enabled ? (content["event_id"] as? String).flatMap { $0.hasPrefix("$") ? $0 : nil } : nil
    }

    public init?(json: String?) {
        guard let content = GsecJSON.object(json) else { return nil }
        self.init(content: content)
    }

    public var content: [String: Any] {
        var content: [String: Any] = ["enabled": enabled, "version": version]
        if enabled, let eventID { content["event_id"] = eventID }
        return content
    }

    public var json: String { GsecJSON.string(content) }

    public var isEnabled: Bool { enabled && eventID != nil }
}

/// A welcome event found in a room timeline (decrypted).
public struct GsecWelcomeEvent: Equatable, Sendable {
    public var eventID: String
    public var senderID: String
    public var timestamp: Date
    public var content: GsecWelcomeContent

    public init(eventID: String, senderID: String, timestamp: Date, content: GsecWelcomeContent) {
        self.eventID = eventID
        self.senderID = senderID
        self.timestamp = timestamp
        self.content = content
    }

    /// The original event ID this event repeats (itself for an original).
    public var originalEventID: String { content.repostOf ?? eventID }
}

/// A join of another user, from the room timeline.
public struct GsecMemberJoin: Equatable, Sendable {
    public var userID: String
    public var timestamp: Date

    public init(userID: String, timestamp: Date) {
        self.userID = userID
        self.timestamp = timestamp
    }
}

// MARK: - Re-posting after joins

public enum GsecWelcomeRepost {
    public static let posterLevel = 50
    public static let minimumInterval: TimeInterval = 10 * 60
    public static let delayRange: ClosedRange<TimeInterval> = 5...60

    /// Whether this device should (after the random delay and a re-check) re-post the welcome: the welcome is on, the
    /// own PL ≥ 50, another user joined after the latest welcome event, and this device has not re-posted in this room
    /// in the last 10 minutes.
    public static func isDue(state: GsecWelcomeState?, ownLevel: Int, ownUserID: String, joins: [GsecMemberJoin],
                             latestWelcomeAt: Date?, lastRepostAt: Date?, now: Date) -> Bool {
        guard let state, state.isEnabled, ownLevel >= posterLevel else { return false }
        if let lastRepostAt, now.timeIntervalSince(lastRepostAt) < minimumInterval { return false }
        return joins.contains { join in
            join.userID != ownUserID && (latestWelcomeAt.map { join.timestamp > $0 } ?? true)
        }
    }

    /// The re-post content: the newest decryptable body, pointing at the original from the state.
    public static func repostContent(state: GsecWelcomeState, events: [GsecWelcomeEvent]) -> GsecWelcomeContent? {
        guard state.isEnabled, let original = state.eventID else { return nil }
        let newest = events.filter { $0.originalEventID == original }.max { $0.timestamp < $1.timestamp }
            ?? events.max { $0.timestamp < $1.timestamp }
        guard let body = newest?.content.body else { return nil }
        return GsecWelcomeContent(body: body, repostOf: original)
    }

    public static func randomDelay<G: RandomNumberGenerator>(using generator: inout G) -> TimeInterval {
        TimeInterval.random(in: delayRange, using: &generator)
    }
}

// MARK: - Showing the welcome card

public enum GsecWelcomeDisplay {
    /// The newest welcome sent at or after the own join — shown once per room, unless dismissed or switched off.
    public static func card(events: [GsecWelcomeEvent], ownJoinedAt: Date?, state: GsecWelcomeState?, isDismissed: Bool) -> GsecWelcomeEvent? {
        guard !isDismissed, let ownJoinedAt, state?.enabled != false else { return nil }
        // GSEC (R-2701, QA BUG5): only for NEW members — whoever was already in the room when the welcome was set
        // (the original event, readable to them) gets no card, neither from the original nor from re-posts.
        // A member who joined later cannot decrypt the original, so it is missing from `events` for them.
        if let originalID = state?.eventID, let original = events.first(where: { $0.eventID == originalID }),
           ownJoinedAt <= original.timestamp {
            return nil
        }
        return events.filter { $0.timestamp >= ownJoinedAt }.max { $0.timestamp < $1.timestamp }
    }
}

/// Dismissed welcome cards and the last re-post time per room (this device only, UserDefaults).
@MainActor
public final class GsecWelcomeStore {
    public static let shared = GsecWelcomeStore(defaults: .standard)

    private let defaults: UserDefaults
    private let dismissedKey = "gsecWelcome.dismissed.v1"
    private let repostKey = "gsecWelcome.lastRepost.v1"

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func isDismissed(_ roomID: String) -> Bool {
        (defaults.stringArray(forKey: dismissedKey) ?? []).contains(roomID)
    }

    public func dismiss(_ roomID: String) {
        var rooms = defaults.stringArray(forKey: dismissedKey) ?? []
        guard !rooms.contains(roomID) else { return }
        rooms.append(roomID)
        defaults.set(rooms, forKey: dismissedKey)
    }

    public func lastRepost(in roomID: String) -> Date? {
        (defaults.dictionary(forKey: repostKey)?[roomID] as? Double).map(Date.init(timeIntervalSince1970:))
    }

    public func recordRepost(in roomID: String, at date: Date) {
        var map = defaults.dictionary(forKey: repostKey) ?? [:]
        map[roomID] = date.timeIntervalSince1970
        defaults.set(map, forKey: repostKey)
    }
}

// MARK: - Settings

/// Sending the welcome (implemented in the app for the room — or the announcements channel of a community).
@MainActor
public protocol GsecWelcomeBackend: AnyObject {
    /// Sends the encrypted timeline event and returns its event ID.
    func sendWelcomeEvent(contentJSON: String) async -> String?
    func sendWelcomeState(contentJSON: String) async -> Bool
}

@MainActor
public final class GsecWelcomeSettingsModel: ObservableObject {
    @Published public var text: String
    @Published public var isEnabled: Bool
    @Published public private(set) var isSaving = false
    @Published public var errorMessage: String?
    @Published public private(set) var savedState: GsecWelcomeState?
    /// The welcome is set for a community (stored in its announcements channel).
    public let isCommunity: Bool
    public weak var backend: GsecWelcomeBackend?
    public var onSaved: (() -> Void)?

    private let originalText: String

    public init(text: String = "", state: GsecWelcomeState?, isCommunity: Bool = false) {
        self.text = text
        originalText = text
        isEnabled = state?.enabled ?? false
        savedState = state
        self.isCommunity = isCommunity
    }

    public var remaining: Int { GsecWelcomeContent.maxLength - text.count }

    public var canSave: Bool {
        guard !isSaving else { return false }
        if isEnabled {
            let normalized = GsecWelcomeContent.normalized(text)
            return !normalized.isEmpty && text.count <= GsecWelcomeContent.maxLength
                && (normalized != GsecWelcomeContent.normalized(originalText) || savedState?.isEnabled != true)
        }
        return savedState?.enabled == true
    }

    /// On: sends the event, then the state pointing at it. Off: sends `{"enabled":false,"version":1}`.
    public func save() async {
        guard canSave, let backend else { return }
        isSaving = true
        defer { isSaving = false }
        if isEnabled {
            let content = GsecWelcomeContent(body: GsecWelcomeContent.normalized(text))
            guard let eventID = await backend.sendWelcomeEvent(contentJSON: content.json) else {
                errorMessage = communitiesTr("welcome_failed")
                return
            }
            let state = GsecWelcomeState(enabled: true, eventID: eventID)
            guard await backend.sendWelcomeState(contentJSON: state.json) else {
                errorMessage = communitiesTr("welcome_failed")
                return
            }
            savedState = state
        } else {
            guard await backend.sendWelcomeState(contentJSON: GsecWelcomeState.off.json) else {
                errorMessage = communitiesTr("welcome_failed")
                return
            }
            savedState = .off
        }
        onSaved?()
    }
}
