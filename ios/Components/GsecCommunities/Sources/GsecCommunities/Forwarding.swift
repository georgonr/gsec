// GSEC (R-2701 B3): forwarding a channel post keeps its source.
//
// The forwarded m.room.message keeps the original content (msgtype, body, file, …) and adds, inside the content (so it
// is encrypted with the message):
//   "eu.geopot.gsec.forwarded_from": {"event_id":"$p","room_id":"!c:geopot.eu","via":["geopot.eu"],"version":1}
// m.text / m.notice bodies also get a readable footer for other clients:
//   "\n\n— <channel name>: https://geopot.eu/r/<room>/<event>?via=geopot.eu"   (U+2014, same in SK and EN)
// A channel with eu.geopot.gsec.no_forward on stays unforwardable (GsecOrganize); other rooms forward as before.
import Foundation
import GsecLinks
import GsecRooms

public struct GsecForwardedFrom: Equatable, Sendable {
    public static let key = "eu.geopot.gsec.forwarded_from"
    public static let currentVersion = 1
    public static let footerDash = "\u{2014}"

    public var eventID: String
    public var roomID: String
    public var via: [String]
    public var version: Int

    public init(eventID: String, roomID: String, via: [String], version: Int = GsecForwardedFrom.currentVersion) {
        self.eventID = eventID
        self.roomID = roomID
        self.via = via
        self.version = version
    }

    /// Reads the source from a message content (nil when it was not forwarded from a channel).
    public init?(messageContent content: [String: Any]) {
        guard let ref = content[Self.key] as? [String: Any],
              let version = CommunityJSON.int(ref["version"]), version >= 1,
              let roomID = ref["room_id"] as? String, roomID.hasPrefix("!"),
              let eventID = ref["event_id"] as? String, eventID.hasPrefix("$") else { return nil }
        self.init(eventID: eventID, roomID: roomID, via: CommunityJSON.strings(ref["via"]), version: version)
    }

    public init?(eventJSON: String?) {
        guard let json = eventJSON, json.contains(Self.key), let content = GsecJSON.content(ofEvent: json) else { return nil }
        self.init(messageContent: content)
    }

    public var content: [String: Any] {
        ["event_id": eventID, "room_id": roomID, "via": via, "version": version]
    }

    /// https://geopot.eu/r/<room>/<event>?via=…
    public var permalink: String? {
        GsecLinks.eventPermalink(eventID, roomID: roomID, via: via)
    }
}

public enum GsecForwarding {
    static let footerMsgtypes: Set<String> = ["m.text", "m.notice"]

    /// The content to send for a forwarded channel post. `originalContent` is the post's current content (for an edited
    /// post the `m.new_content` of the latest edit). Relations and edit fields are dropped, as in any forward.
    public static func forwardedContent(originalContent: [String: Any], channelRoomID: String, channelName: String,
                                        postEventID: String, via: [String]) -> [String: Any] {
        var content = originalContent
        for key in ["m.relates_to", "m.new_content", GsecForwardedFrom.key] { content[key] = nil }
        let source = GsecForwardedFrom(eventID: postEventID, roomID: channelRoomID, via: via)
        content[GsecForwardedFrom.key] = source.content
        if let msgtype = content["msgtype"] as? String, footerMsgtypes.contains(msgtype),
           let body = content["body"] as? String, let link = source.permalink {
            content["body"] = body + footer(channelName: channelName, link: link)
        }
        return content
    }

    /// The current content of a post from its event JSON and the latest edit's JSON (if any).
    public static func currentContent(originalEventJSON: String?, latestEditJSON: String?) -> [String: Any]? {
        if let edit = GsecJSON.content(ofEvent: latestEditJSON), let newContent = edit["m.new_content"] as? [String: Any] {
            return newContent
        }
        return GsecJSON.content(ofEvent: originalEventJSON)
    }

    public static func footer(channelName: String, link: String) -> String {
        "\n\n\(GsecForwardedFrom.footerDash) \(channelName): \(link)"
    }

    /// The channel name in a forwarded body's footer (receivers that are not in the channel).
    public static func channelName(fromBody body: String) -> String? {
        guard let range = body.range(of: "\n\n\(GsecForwardedFrom.footerDash) ", options: .backwards) else { return nil }
        let footer = body[range.upperBound...]
        guard let separator = footer.range(of: ": https://", options: .backwards) else { return nil }
        let name = footer[..<separator.lowerBound].trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// The body without the footer added when forwarding (to show the post text only).
    public static func bodyWithoutFooter(_ body: String, source: GsecForwardedFrom) -> String {
        guard let link = source.permalink, let range = body.range(of: "\n\n\(GsecForwardedFrom.footerDash) ", options: .backwards),
              body[range.upperBound...].hasSuffix(link) else { return body }
        return String(body[..<range.lowerBound])
    }

    /// "Forwarded from <channel>".
    public static func label(channelName: String?) -> String {
        if let channelName, !channelName.isEmpty { return communitiesTr("forwarded_from", channelName) }
        return communitiesTr("forwarded_from_channel")
    }
}

/// Forwarded-from sources of the messages shown right now, by event ID (filled while building timeline items, read by
/// the bubble views).
@MainActor
public final class GsecForwardedSources: ObservableObject {
    public static let shared = GsecForwardedSources()

    public struct Entry: Equatable, Sendable {
        public var source: GsecForwardedFrom
        public var channelName: String?
    }

    @Published public private(set) var entries: [String: Entry] = [:]

    public init() { }

    public func entry(for eventID: String) -> Entry? { entries[eventID] }

    public func record(eventID: String, source: GsecForwardedFrom, channelName: String?) {
        let entry = Entry(source: source, channelName: channelName)
        if entries[eventID] != entry { entries[eventID] = entry }
    }
}
