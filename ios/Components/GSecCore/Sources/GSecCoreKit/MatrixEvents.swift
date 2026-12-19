// GSEC (LORA-CORE, LORA-PHASE2): the hidden key exchange through gsec (spec §8) — exactly the same JSON on Android.
// The card is an `m.room.message` / `m.notice` in encrypted DMs; gsec hides it, other clients see the body.
import Foundation

/// `eu.geopot.gsec.meshcore_card`: the radio public key of the sender, sent automatically into encrypted DMs.
public struct GSecCoreCard: Equatable, Sendable, Codable {
    public static let key = "eu.geopot.gsec.meshcore_card"
    public static let body = "📡 gsec LoRa (gSecCore)"
    public static let version = 1

    public var publicKeyHex: String
    public var name: String
    public var userID: String

    public init(publicKeyHex: String, name: String, userID: String) {
        self.publicKeyHex = publicKeyHex
        self.name = name
        self.userID = userID
    }

    public var publicKey: Data { GSecCoreHex.decode(publicKeyHex) ?? Data() }

    /// The content of the m.room.message event.
    public var content: [String: Any] {
        ["msgtype": "m.notice",
         "body": Self.body,
         Self.key: ["v": Self.version, "pubkey": publicKeyHex, "name": name, "user_id": userID] as [String: Any]]
    }

    /// The card inside an event content; nil when missing or malformed (the pubkey must be 64 lowercase hex).
    public static func parse(content: [String: Any]) -> GSecCoreCard? {
        guard let card = content[key] as? [String: Any],
              let pubkey = card["pubkey"] as? String, GSecCoreHex.isLowercaseHex(pubkey, bytes: GSecCoreLimits.publicKeyBytes),
              let userID = card["user_id"] as? String, !userID.isEmpty else { return nil }
        let name = (card["name"] as? String) ?? ""
        return GSecCoreCard(publicKeyHex: pubkey, name: name, userID: userID)
    }
}

/// `eu.geopot.gsec.meshcore_channel`: a private channel shared into a room by older builds. Phase 2 never sends it and
/// never adds anything from it (§6): it is only recognised so the timeline hides it.
public enum GSecCoreChannelShare {
    public static let key = "eu.geopot.gsec.meshcore_channel"
}

/// §8: what the timeline does with gsec LoRa events.
public enum GSecCoreHiddenEvent {
    /// Cheap check of the body first (the timeline factory runs for every message).
    public static func mayBeGSecCore(body: String) -> Bool {
        body.hasPrefix("📡 gsec LoRa")
    }

    /// An `m.notice` whose body starts with „📡 gsec LoRa“ and that carries a card or a channel share: never shown.
    public static func isHidden(msgtype: String?, body: String, content: [String: Any]) -> Bool {
        guard msgtype == nil || msgtype == "m.notice", mayBeGSecCore(body: body) else { return false }
        return content[GSecCoreCard.key] != nil || content[GSecCoreChannelShare.key] != nil
    }

    /// The same check on the full event JSON (as the SDK keeps it).
    public static func isHidden(eventJSON: String?) -> Bool {
        guard let event = GSecCoreJSON.object(eventJSON), let content = event["content"] as? [String: Any],
              let body = content["body"] as? String else { return false }
        return isHidden(msgtype: content["msgtype"] as? String, body: body, content: content)
    }

    /// The card of an event (full JSON), if any.
    public static func card(eventJSON: String?) -> GSecCoreCard? {
        guard let event = GSecCoreJSON.object(eventJSON), let content = event["content"] as? [String: Any] else { return nil }
        return GSecCoreCard.parse(content: content)
    }
}

/// A card as seen by the app: where it is, who sent it, when.
public struct GSecCoreEventContext: Equatable, Sendable {
    public var roomID: String
    public var isRoomEncrypted: Bool
    /// A DM: at most 2 active (joined or invited) members.
    public var isDirectRoom: Bool
    public var senderID: String
    public var ownUserID: String
    /// origin_server_ts in milliseconds.
    public var timestamp: UInt64

    public init(roomID: String, isRoomEncrypted: Bool, isDirectRoom: Bool, senderID: String, ownUserID: String, timestamp: UInt64) {
        self.roomID = roomID
        self.isRoomEncrypted = isRoomEncrypted
        self.isDirectRoom = isDirectRoom
        self.senderID = senderID
        self.ownUserID = ownUserID
        self.timestamp = timestamp
    }
}

public enum GSecCoreAcceptance {
    /// §8 point 2: an encrypted DM, sender == card.user_id, sender != me, pubkey 64 hex (parse), newer than the stored card.
    public static func acceptsCard(_ card: GSecCoreCard, context: GSecCoreEventContext, storedCardTimestamp: Int64?) -> Bool {
        guard context.isRoomEncrypted, context.isDirectRoom, context.senderID == card.userID, context.senderID != context.ownUserID,
              GSecCoreHex.isLowercaseHex(card.publicKeyHex, bytes: GSecCoreLimits.publicKeyBytes) else { return false }
        if let storedCardTimestamp, storedCardTimestamp >= Int64(clamping: context.timestamp) { return false }
        return true
    }
}

public enum GSecCoreJSON {
    public static func object(_ json: String?) -> [String: Any]? {
        guard let data = json?.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Compact JSON with sorted keys (same bytes for the same content on every run).
    public static func string(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
              let string = String(data: data, encoding: .utf8) else { return "{}" }
        return string
    }
}
