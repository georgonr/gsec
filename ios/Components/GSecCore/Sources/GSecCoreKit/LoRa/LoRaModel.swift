// GSEC (LORA-PHASE2): the LoRa data model of phase 2 (spec lora-faza2-spec.md §2). LoRa has its own contacts,
// conversations and groups, separate from the Matrix chats. Names and values are the same as on Android.
import Foundation

/// MeshCore node type (`AdvertDataHelpers.h`).
public enum LoRaNodeType: Int, Sendable, CaseIterable {
    case chat = 1
    case repeater = 2
    case room = 3
    case sensor = 4
}

/// §3.1 — the persisted state of a message (the raw values are stored in the database).
public enum LoRaMessageState: Int, Sendable, CaseIterable {
    case queued = 0
    case sending = 1
    case awaitingAck = 2
    case delivered = 3
    case unconfirmed = 4
    case failed = 5
    case received = 6
    case sentGroup = 7
}

/// §6 — a “Group” (MeshCore channel).
public enum LoRaGroupKind: Int, Sendable {
    case `private` = 0
    case `public` = 1
    case hashtag = 2
}

/// §2.3 — the route of a contact from `out_path_len`.
public enum LoRaRoute: Equatable, Sendable {
    case direct
    case hops(Int)
    case unknown

    public init(outPathLength: Int) {
        if outPathLength == 0xFF || outPathLength < 0 {
            self = .unknown
        } else if outPathLength & 63 == 0 {
            self = .direct
        } else {
            self = .hops(outPathLength & 63)
        }
    }
}

/// A conversation: `c:<pubkey64>` (a person), `g:<secret32>` (a group) or `p:<…>` (an unresolved sender, a migrated
/// room or slot — read only).
public enum LoRaConversationID: Hashable, Sendable {
    case contact(String)
    case group(String)
    case pending(String)

    public init?(rawValue: String) {
        if rawValue.hasPrefix("c:") {
            self = .contact(String(rawValue.dropFirst(2)))
        } else if rawValue.hasPrefix("g:") {
            self = .group(String(rawValue.dropFirst(2)))
        } else if rawValue.hasPrefix("p:") {
            self = .pending(String(rawValue.dropFirst(2)))
        } else {
            return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .contact(let key): "c:" + key
        case .group(let secret): "g:" + secret
        case .pending(let rest): "p:" + rest
        }
    }

    public var isGroup: Bool { if case .group = self { true } else { false } }
    /// Messages can be written (a person or a group); `p:` conversations are read only.
    public var isWritable: Bool { if case .pending = self { false } else { true } }
    /// A `p:` conversation that waits to be moved (an unresolved sender or a slot of the old storage): not listed.
    public var isHidden: Bool {
        if case .pending(let rest) = self { return rest.hasPrefix("slot") }
        return false
    }
}

// MARK: - Rows of the database

public struct LoRaContactRecord: Equatable, Sendable {
    public var publicKey: String
    public var type: Int
    public var name: String
    public var alias: String?
    public var isSaved: Bool
    /// Phone clock, never in the future.
    public var heardAtMs: Int64?
    public var outPathLength: Int
    public var outPath: Data?
    public var advertHops: Int?
    public var advertSNR: Double?
    public var lastMessageSNR: Double?
    public var gsecUserID: String?
    public var gsecRoomID: String?
    public var gsecCardTimestamp: Int64?
    public var createdMs: Int64

    public init(publicKey: String, type: Int, name: String, alias: String? = nil, isSaved: Bool = false, heardAtMs: Int64? = nil,
                outPathLength: Int = 0xFF, outPath: Data? = nil, advertHops: Int? = nil, advertSNR: Double? = nil,
                lastMessageSNR: Double? = nil, gsecUserID: String? = nil, gsecRoomID: String? = nil,
                gsecCardTimestamp: Int64? = nil, createdMs: Int64) {
        self.publicKey = publicKey
        self.type = type
        self.name = name
        self.alias = alias
        self.isSaved = isSaved
        self.heardAtMs = heardAtMs
        self.outPathLength = outPathLength
        self.outPath = outPath
        self.advertHops = advertHops
        self.advertSNR = advertSNR
        self.lastMessageSNR = lastMessageSNR
        self.gsecUserID = gsecUserID
        self.gsecRoomID = gsecRoomID
        self.gsecCardTimestamp = gsecCardTimestamp
        self.createdMs = createdMs
    }

    public var displayName: String {
        if let alias, !alias.isEmpty { return alias }
        if !name.isEmpty { return name }
        return String(publicKey.prefix(12))
    }

    public var route: LoRaRoute { LoRaRoute(outPathLength: outPathLength) }
    public var nodeType: LoRaNodeType? { LoRaNodeType(rawValue: type) }
    public var prefix12: String { String(publicKey.prefix(12)) }
}

public struct LoRaBoardRecord: Equatable, Sendable {
    public var boardKey: String
    public var name: String
    public var sinceLastmod: UInt32
    public var maxContacts: Int
    public var maxChannels: Int
    public var lastSeenMs: Int64

    public init(boardKey: String, name: String, sinceLastmod: UInt32 = 0, maxContacts: Int = 0, maxChannels: Int = 0, lastSeenMs: Int64 = 0) {
        self.boardKey = boardKey
        self.name = name
        self.sinceLastmod = sinceLastmod
        self.maxContacts = maxContacts
        self.maxChannels = maxChannels
        self.lastSeenMs = lastSeenMs
    }
}

/// One row of a board's contact table (mirror).
public struct LoRaBoardContact: Equatable, Sendable {
    public var boardKey: String
    public var publicKey: String
    /// Board clock.
    public var lastmod: UInt32
    /// Their clock: never shown, echoed back on an update.
    public var lastAdvert: UInt32
    public var flags: UInt8

    public init(boardKey: String, publicKey: String, lastmod: UInt32, lastAdvert: UInt32, flags: UInt8) {
        self.boardKey = boardKey
        self.publicKey = publicKey
        self.lastmod = lastmod
        self.lastAdvert = lastAdvert
        self.flags = flags
    }

    public var isFavourite: Bool { flags & 1 == 1 }
}

public struct LoRaGroupRecord: Equatable, Sendable {
    public var secretHex: String
    public var name: String
    public var kind: LoRaGroupKind
    public var publicAck: Bool
    public var createdMs: Int64

    public init(secretHex: String, name: String, kind: LoRaGroupKind, publicAck: Bool = false, createdMs: Int64) {
        self.secretHex = secretHex
        self.name = name
        self.kind = kind
        self.publicAck = publicAck
        self.createdMs = createdMs
    }
}

public struct LoRaConversationRecord: Equatable, Sendable {
    public var id: String
    public var lastMessageMs: Int64
    public var lastReadMs: Int64
    public var unread: Int

    public init(id: String, lastMessageMs: Int64 = 0, lastReadMs: Int64 = 0, unread: Int = 0) {
        self.id = id
        self.lastMessageMs = lastMessageMs
        self.lastReadMs = lastReadMs
        self.unread = unread
    }

    public var conversationID: LoRaConversationID? { LoRaConversationID(rawValue: id) }
}

public struct LoRaMessageRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var conversationID: String
    public var isOutgoing: Bool
    /// Incoming 1:1: pubkey64 (or prefix12 when unresolved).
    public var senderKey: String?
    /// Incoming group: the unverified name from the text.
    public var senderName: String?
    /// Group: without the "name: " prefix.
    public var text: String
    /// u32 seconds; outgoing: the same for all attempts.
    public var radioTimestamp: UInt32
    public var displayMs: Int64
    public var seq: Int64
    public var state: LoRaMessageState
    /// Index of the last attempt sent (0…3).
    public var attempt: Int
    /// Expected acks of all attempts.
    public var ackCodes: [UInt32]
    public var lastFlood: Bool
    /// Wall clock when the current wait ends.
    public var dueMs: Int64?
    public var rttMs: Int?
    public var snr: Double?
    /// Incoming: 255 = came direct, else hops.
    public var pathLength: Int?
    public var dedupKey: String?

    public init(id: String = UUID().uuidString, conversationID: String, isOutgoing: Bool, senderKey: String? = nil,
                senderName: String? = nil, text: String, radioTimestamp: UInt32, displayMs: Int64, seq: Int64 = 0,
                state: LoRaMessageState, attempt: Int = 0, ackCodes: [UInt32] = [], lastFlood: Bool = false, dueMs: Int64? = nil,
                rttMs: Int? = nil, snr: Double? = nil, pathLength: Int? = nil, dedupKey: String? = nil) {
        self.id = id
        self.conversationID = conversationID
        self.isOutgoing = isOutgoing
        self.senderKey = senderKey
        self.senderName = senderName
        self.text = text
        self.radioTimestamp = radioTimestamp
        self.displayMs = displayMs
        self.seq = seq
        self.state = state
        self.attempt = attempt
        self.ackCodes = ackCodes
        self.lastFlood = lastFlood
        self.dueMs = dueMs
        self.rttMs = rttMs
        self.snr = snr
        self.pathLength = pathLength
        self.dedupKey = dedupKey
    }

    /// "1a2b3c4d,…" (8 lower-hex digits each).
    public var ackCodesText: String { ackCodes.map { String(format: "%08x", $0) }.joined(separator: ",") }

    public static func parseAckCodes(_ text: String) -> [UInt32] {
        text.split(separator: ",").compactMap { UInt32($0, radix: 16) }
    }

    public var displayDate: Date { Date(timeIntervalSince1970: TimeInterval(displayMs) / 1000) }
}

// MARK: - What the screens use

/// §2.3 — a person in Kontakty.
public struct LoRaContact: Equatable, Sendable, Identifiable {
    public var publicKey: String
    public var type: LoRaNodeType
    public var displayName: String
    public var heardAt: Date?
    public var route: LoRaRoute
    public var gsecUserID: String?
    public var isOnBoard: Bool
    public var isFavourite: Bool

    public var id: String { publicKey }

    public init(publicKey: String, type: LoRaNodeType, displayName: String, heardAt: Date?, route: LoRaRoute, gsecUserID: String?,
                isOnBoard: Bool, isFavourite: Bool) {
        self.publicKey = publicKey
        self.type = type
        self.displayName = displayName
        self.heardAt = heardAt
        self.route = route
        self.gsecUserID = gsecUserID
        self.isOnBoard = isOnBoard
        self.isFavourite = isFavourite
    }
}
