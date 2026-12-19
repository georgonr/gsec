// GSEC (LORA-PHASE2): the one-time migration of the phase-1 JSON (Application Support/gseccore/<hash>/state.json,
// builds 26.12 … b19) into the database v1 (spec §9). The JSON types below only decode the old file. LoRa messages that
// were kept under Matrix rooms move into LoRa conversations; nothing is shown in the chats any more. On success the old
// file is renamed to state.json.migrated-v1 (never deleted); on an error the migration runs again at the next start.
import Foundation

enum LegacyJSON {
    struct LinkedContact: Decodable {
        var userID: String
        var publicKeyHex: String
        var name: String
        var roomID: String
        var cardTimestamp: UInt64
    }

    struct ChannelLink: Decodable {
        var roomID: String
        var name: String
        var secretHex: String
        var timestamp: UInt64
    }

    enum Conversation: Decodable {
        case room(String)
        case channel(secretHex: String)
        case contact(prefixHex: String)

        private enum CodingKeys: String, CodingKey { case room, channel, contact }
        private enum ChannelKeys: String, CodingKey { case secretHex }
        private enum ContactKeys: String, CodingKey { case prefixHex }
        private struct Unkeyed: Decodable {
            let value: String
            init(from decoder: Decoder) throws {
                var container = try decoder.unkeyedContainer()
                value = try container.decode(String.self)
            }
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if container.contains(.room) {
                // Swift's synthesized enum coding: {"room": {"_0": "<id>"}}
                if let nested = try? container.nestedContainer(keyedBy: AnyKey.self, forKey: .room),
                   let value = try? nested.decode(String.self, forKey: AnyKey("_0")) {
                    self = .room(value)
                } else {
                    self = .room(try container.decode(Unkeyed.self, forKey: .room).value)
                }
            } else if container.contains(.channel) {
                let nested = try container.nestedContainer(keyedBy: ChannelKeys.self, forKey: .channel)
                self = .channel(secretHex: try nested.decode(String.self, forKey: .secretHex))
            } else {
                let nested = try container.nestedContainer(keyedBy: ContactKeys.self, forKey: .contact)
                self = .contact(prefixHex: try nested.decode(String.self, forKey: .prefixHex))
            }
        }
    }

    enum Route: Decodable {
        case direct(publicKeyHex: String)
        case channel(secretHex: String)

        private enum CodingKeys: String, CodingKey { case direct, channel }
        private enum DirectKeys: String, CodingKey { case publicKeyHex }
        private enum ChannelKeys: String, CodingKey { case secretHex }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if container.contains(.direct) {
                let nested = try container.nestedContainer(keyedBy: DirectKeys.self, forKey: .direct)
                self = .direct(publicKeyHex: try nested.decode(String.self, forKey: .publicKeyHex))
            } else {
                let nested = try container.nestedContainer(keyedBy: ChannelKeys.self, forKey: .channel)
                self = .channel(secretHex: try nested.decode(String.self, forKey: .secretHex))
            }
        }
    }

    struct Message: Decodable {
        var id: String
        var conversation: Conversation
        var isOutgoing: Bool
        var senderName: String
        var text: String
        var date: Date
        var status: String
        var snr: Double?
        var route: Route?
        var expectedAck: UInt32?
        var radioTimestamp: UInt32?
        var attempt: UInt8?
    }

    struct State: Decodable {
        var contacts: [String: LinkedContact]?
        var cardsSent: [String: String]?
        var channelLinks: [String: ChannelLink]?
        var messages: [Message]?
    }

    struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ string: String) { stringValue = string }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}

public enum LoRaLegacyMigration {
    public static let fileName = "state.json"
    public static let migratedSuffix = ".migrated-v1"
    public static let migratedFromValue = "ios-json-v0"

    /// Runs when `directory/state.json` exists and the database has no `migrated_from` yet. Returns whether it migrated.
    @discardableResult
    public static func run(directory: URL, store: LoRaStore, nowMs: Int64) -> Bool {
        let url = directory.appendingPathComponent(fileName)
        guard store.meta(LoRaStore.MetaKey.migratedFrom) == nil, FileManager.default.fileExists(atPath: url.path) else { return false }
        guard let data = try? Data(contentsOf: url) else { return false }
        let decoder = JSONDecoder()
        guard let state = try? decoder.decode(LegacyJSON.State.self, from: data) else {
            gSecCoreLog.error("LoRa migration: the old state could not be read")
            return false
        }
        do {
            try store.transaction { try migrate(state, into: store, nowMs: nowMs) }
        } catch {
            gSecCoreLog.error("LoRa migration failed, it runs again at the next start")
            return false
        }
        try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension(String(migratedSuffix.dropFirst())))
        gSecCoreLog.info("LoRa messages migrated from the old storage (\(state.messages?.count ?? 0))")
        return true
    }

    static func migrate(_ state: LegacyJSON.State, into store: LoRaStore, nowMs: Int64) throws {
        let contacts = Array((state.contacts ?? [:]).values).sorted { $0.cardTimestamp < $1.cardTimestamp }
        let channelLinks = state.channelLinks ?? [:]
        var pendingContacts = store.metaList(LoRaStore.MetaKey.pendingContacts)
        var pendingGroups = store.metaList(LoRaStore.MetaKey.pendingGroups)

        // Linked contacts ⇒ contact (type 1, saved, gsec account).
        for linked in contacts where GSecCoreHex.isLowercaseHex(linked.publicKeyHex, bytes: 32) {
            var record = store.contact(linked.publicKeyHex)
                ?? LoRaContactRecord(publicKey: linked.publicKeyHex, type: 1, name: linked.name, createdMs: nowMs)
            record.isSaved = true
            record.gsecUserID = linked.userID
            record.gsecRoomID = linked.roomID
            record.gsecCardTimestamp = Int64(clamping: linked.cardTimestamp)
            if record.name.isEmpty { record.name = linked.name }
            store.upsertContact(record)
            if !pendingContacts.contains(linked.publicKeyHex) { pendingContacts.append(linked.publicKeyHex) }
        }
        // channelLinks ⇒ grp (private), written onto the next board.
        for link in channelLinks.values where GSecCoreHex.isLowercaseHex(link.secretHex, bytes: 16) {
            if store.group(link.secretHex) == nil {
                store.upsertGroup(LoRaGroupRecord(secretHex: link.secretHex, name: link.name, kind: .private,
                                                  createdMs: Int64(clamping: link.timestamp)))
            }
            if !pendingGroups.contains(link.secretHex) { pendingGroups.append(link.secretHex) }
        }

        func contactConversation(prefix: String) -> String {
            if let match = contacts.first(where: { $0.publicKeyHex.hasPrefix(prefix.lowercased()) }) { return "c:" + match.publicKeyHex }
            if let known = store.contact(prefix12: prefix, boardKey: nil) { return "c:" + known.publicKey }
            return "p:" + prefix.lowercased()
        }

        // Messages, in the old order.
        var seq = store.nextSeq
        for old in state.messages ?? [] {
            let conversationID: String
            if case .direct(let key)? = old.route {
                conversationID = "c:" + key.lowercased()
            } else if case .channel(let secret)? = old.route {
                conversationID = "g:" + secret.lowercased()
            } else {
                switch old.conversation {
                case .room(let roomID):
                    if let linked = contacts.last(where: { $0.roomID == roomID }) {
                        conversationID = "c:" + linked.publicKeyHex
                    } else if let link = channelLinks[roomID] {
                        conversationID = "g:" + link.secretHex
                    } else {
                        conversationID = "p:room:" + roomID
                    }
                case .contact(let prefix):
                    conversationID = contactConversation(prefix: prefix)
                case .channel(let secret):
                    if secret.hasPrefix("slot-") {
                        conversationID = "p:slot" + secret.dropFirst("slot-".count)
                    } else {
                        conversationID = "g:" + secret.lowercased()
                    }
                }
            }
            // A person with a conversation is a saved contact.
            if conversationID.hasPrefix("c:") {
                let key = String(conversationID.dropFirst(2))
                if var record = store.contact(key) {
                    if !record.isSaved { record.isSaved = true; store.upsertContact(record) }
                } else if GSecCoreHex.isLowercaseHex(key, bytes: 32) {
                    let name = old.isOutgoing ? String(key.prefix(12)) : old.senderName
                    store.upsertContact(LoRaContactRecord(publicKey: key, type: 1, name: name, isSaved: true, createdMs: nowMs))
                }
            }
            if conversationID.hasPrefix("g:") {
                let secret = String(conversationID.dropFirst(2))
                if store.group(secret) == nil, GSecCoreHex.isLowercaseHex(secret, bytes: 16) {
                    let kind = GSecCoreChannels.kind(name: "", secret: GSecCoreHex.decode(secret) ?? Data())
                    let name = kind == .public ? GSecCoreChannels.publicName : String(secret.prefix(8))
                    store.upsertGroup(LoRaGroupRecord(secretHex: secret, name: name, kind: LoRaGroupKind(kind), createdMs: nowMs))
                }
            }
            let state: LoRaMessageState = switch old.status {
            case "delivered": .delivered
            case "received": .received
            default: old.isOutgoing ? .unconfirmed : .received // sent / sending / failed ⇒ unconfirmed
            }
            let displayMs = Int64((old.date.timeIntervalSince1970 * 1000).rounded())
            let radioTimestamp = old.radioTimestamp ?? UInt32(clamping: max(0, displayMs / 1000))
            var senderKey: String?
            if !old.isOutgoing, conversationID.hasPrefix("c:") { senderKey = String(conversationID.dropFirst(2)) }
            if !old.isOutgoing, case .contact(let prefix) = old.conversation, conversationID.hasPrefix("p:") { senderKey = prefix }
            let record = LoRaMessageRecord(id: old.id, conversationID: conversationID, isOutgoing: old.isOutgoing, senderKey: senderKey,
                                           senderName: old.isOutgoing ? nil : old.senderName, text: old.text,
                                           radioTimestamp: radioTimestamp, displayMs: displayMs, seq: seq, state: state,
                                           attempt: min(Int(old.attempt ?? 0), LoRaRules.maxAttempt),
                                           ackCodes: old.expectedAck.map { [$0] } ?? [], snr: old.snr)
            seq += 1
            guard store.insertMessage(record) else { throw LoRaDatabaseError(code: -1, message: "insert") }
            store.touchConversation(conversationID, lastMessageMs: displayMs, unreadIncrement: 0)
        }

        if let cardsSent = state.cardsSent, !cardsSent.isEmpty,
           let json = try? JSONSerialization.data(withJSONObject: cardsSent, options: [.sortedKeys]) {
            store.setMeta(LoRaStore.MetaKey.cardsSent, String(decoding: json, as: UTF8.self))
        }
        store.setMetaList(LoRaStore.MetaKey.pendingContacts, pendingContacts)
        store.setMetaList(LoRaStore.MetaKey.pendingGroups, pendingGroups)
        // loraOnlyRooms is dropped: “LoRa only” no longer exists.
        store.setMeta(LoRaStore.MetaKey.migratedFrom, migratedFromValue)
    }
}

extension LoRaGroupKind {
    init(_ kind: GSecCoreChannelKind) {
        switch kind {
        case .private: self = .private
        case .public: self = .public
        case .hashtag: self = .hashtag
        }
    }
}
