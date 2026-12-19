// GSEC (LORA-PHASE2): the LoRa database of one account (spec §2): schema v1 (the same DDL as Android), typed access.
// File: Application Support/gseccore/<hex of the first 16 B of SHA-256(userID)>/lora.sqlite, data protection
// „complete until first user authentication“ (writes while the phone is locked in the background). WAL. Deleted with
// the account (logout). Never contains the BLE PIN.
import CryptoKit
import Foundation

public final class LoRaStore {
    public static let schemaVersion = 1
    public static let fileName = "lora.sqlite"

    public static let schema = """
    CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
    CREATE TABLE board (
      board_key      TEXT PRIMARY KEY NOT NULL,
      name           TEXT NOT NULL,
      since_lastmod  INTEGER NOT NULL DEFAULT 0,
      max_contacts   INTEGER NOT NULL DEFAULT 0,
      max_channels   INTEGER NOT NULL DEFAULT 0,
      last_seen_ms   INTEGER NOT NULL DEFAULT 0
    );
    CREATE TABLE contact (
      public_key     TEXT PRIMARY KEY NOT NULL,
      type           INTEGER NOT NULL,
      name           TEXT NOT NULL,
      alias          TEXT,
      is_saved       INTEGER NOT NULL DEFAULT 0,
      heard_at_ms    INTEGER,
      out_path_len   INTEGER NOT NULL DEFAULT 255,
      out_path       BLOB,
      advert_hops    INTEGER,
      advert_snr     REAL,
      last_msg_snr   REAL,
      gsec_user_id   TEXT,
      gsec_room_id   TEXT,
      gsec_card_ts   INTEGER,
      created_ms     INTEGER NOT NULL
    );
    CREATE TABLE board_contact (
      board_key      TEXT NOT NULL,
      public_key     TEXT NOT NULL,
      lastmod        INTEGER NOT NULL,
      last_advert    INTEGER NOT NULL,
      flags          INTEGER NOT NULL,
      PRIMARY KEY (board_key, public_key)
    );
    CREATE TABLE grp (
      secret_hex     TEXT PRIMARY KEY NOT NULL,
      name           TEXT NOT NULL,
      kind           INTEGER NOT NULL,
      public_ack     INTEGER NOT NULL DEFAULT 0,
      created_ms     INTEGER NOT NULL
    );
    CREATE TABLE board_slot (board_key TEXT NOT NULL, slot INTEGER NOT NULL, secret_hex TEXT NOT NULL,
      PRIMARY KEY (board_key, slot));
    CREATE TABLE conversation (
      id             TEXT PRIMARY KEY NOT NULL,
      last_message_ms INTEGER NOT NULL DEFAULT 0,
      last_read_ms   INTEGER NOT NULL DEFAULT 0,
      unread         INTEGER NOT NULL DEFAULT 0
    );
    CREATE TABLE message (
      id             TEXT PRIMARY KEY NOT NULL,
      conversation_id TEXT NOT NULL REFERENCES conversation(id),
      outgoing       INTEGER NOT NULL,
      sender_key     TEXT,
      sender_name    TEXT,
      text           TEXT NOT NULL,
      radio_ts       INTEGER NOT NULL,
      display_ms     INTEGER NOT NULL,
      seq            INTEGER NOT NULL,
      state          INTEGER NOT NULL,
      attempt        INTEGER NOT NULL DEFAULT 0,
      ack_codes      TEXT NOT NULL DEFAULT '',
      last_flood     INTEGER NOT NULL DEFAULT 0,
      due_ms         INTEGER,
      rtt_ms         INTEGER,
      snr            REAL,
      path_len       INTEGER,
      dedup_key      TEXT UNIQUE
    );
    CREATE INDEX message_conv ON message(conversation_id, display_ms, seq);
    CREATE INDEX message_pending ON message(state) WHERE outgoing = 1;
    """

    /// meta keys.
    public enum MetaKey {
        public static let migratedFrom = "migrated_from"
        public static let lastSelfAdvertMs = "last_self_advert_ms"
        /// The last “Announce to nearby devices” (manual, flood): at most once per 5 min.
        public static let lastManualAdvertMs = "last_manual_advert_ms"
        /// JSON map roomID → own pubkey of the card sent there (§8).
        public static let cardsSent = "cards_sent"
        /// Comma-separated pubkeys / secrets to write onto the next board that is ready (added without a board, migrated).
        public static let pendingContacts = "pending_contacts"
        public static let pendingGroups = "pending_groups"
        /// Secrets of groups removed by the user whose slot is still to be emptied on the next ready board.
        public static let pendingGroupRemovals = "pending_group_removals"
        /// The last board that was ready (its slots are the groups shown without a connection).
        public static let lastBoardKey = "last_board_key"
    }

    let db: LoRaDatabase

    /// Application Support/gseccore/<first 16 bytes of SHA-256(userID), hex>.
    public static func accountDirectory(userID: String, base: URL? = nil) -> URL {
        let root = base ?? defaultRoot
        let hash = GSecCoreHex.encode(Data(SHA256.hash(data: Data(userID.utf8))).prefix(16))
        return root.appendingPathComponent(hash, isDirectory: true)
    }

    public static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("gseccore", isDirectory: true)
    }

    /// The database of an account directory (created with the schema when new).
    public static func open(directory: URL) throws -> LoRaStore {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                               ofItemAtPath: directory.path)
        #endif
        let url = directory.appendingPathComponent(fileName)
        let store = try LoRaStore(url: url)
        #if os(iOS)
        for suffix in ["", "-wal", "-shm"] where FileManager.default.fileExists(atPath: url.path + suffix) {
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                                   ofItemAtPath: url.path + suffix)
        }
        #endif
        return store
    }

    /// nil = in memory (tests).
    public init(url: URL?) throws {
        db = try LoRaDatabase(url: url)
        if url != nil { try db.exec("PRAGMA journal_mode=WAL") }
        if db.userVersion < Self.schemaVersion {
            try db.transaction {
                try db.exec(Self.schema)
                try db.exec("PRAGMA user_version = \(Self.schemaVersion)")
            }
        }
    }

    public func transaction<T>(_ body: () throws -> T) throws -> T { try db.transaction(body) }

    // MARK: - meta

    public func meta(_ key: String) -> String? {
        (try? db.query("SELECT value FROM meta WHERE key = ?", [.text(key)]).first?.text("value")) ?? nil
    }

    public func setMeta(_ key: String, _ value: String?) {
        if let value {
            try? db.run("INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                        [.text(key), .text(value)])
        } else {
            try? db.run("DELETE FROM meta WHERE key = ?", [.text(key)])
        }
    }

    public func metaInt(_ key: String) -> Int64? { meta(key).flatMap { Int64($0) } }

    public func metaList(_ key: String) -> [String] {
        (meta(key) ?? "").split(separator: ",").map(String.init)
    }

    public func setMetaList(_ key: String, _ values: [String]) {
        setMeta(key, values.isEmpty ? nil : values.joined(separator: ","))
    }

    // MARK: - board

    public func board(_ key: String) -> LoRaBoardRecord? {
        guard let row = try? db.query("SELECT * FROM board WHERE board_key = ?", [.text(key)]).first else { return nil }
        return LoRaBoardRecord(boardKey: row.text("board_key") ?? key, name: row.text("name") ?? "",
                               sinceLastmod: UInt32(clamping: row.int("since_lastmod") ?? 0),
                               maxContacts: Int(row.int("max_contacts") ?? 0), maxChannels: Int(row.int("max_channels") ?? 0),
                               lastSeenMs: row.int("last_seen_ms") ?? 0)
    }

    public func upsertBoard(_ board: LoRaBoardRecord) {
        try? db.run("""
        INSERT INTO board (board_key, name, since_lastmod, max_contacts, max_channels, last_seen_ms) VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(board_key) DO UPDATE SET name = excluded.name, since_lastmod = excluded.since_lastmod,
          max_contacts = excluded.max_contacts, max_channels = excluded.max_channels, last_seen_ms = excluded.last_seen_ms
        """, [.text(board.boardKey), .text(board.name), .int(Int64(board.sinceLastmod)), .int(Int64(board.maxContacts)),
              .int(Int64(board.maxChannels)), .int(board.lastSeenMs)])
    }

    // MARK: - board_contact

    private func boardContact(from row: LoRaRow) -> LoRaBoardContact {
        LoRaBoardContact(boardKey: row.text("board_key") ?? "", publicKey: row.text("public_key") ?? "",
                         lastmod: UInt32(clamping: row.int("lastmod") ?? 0), lastAdvert: UInt32(clamping: row.int("last_advert") ?? 0),
                         flags: UInt8(clamping: row.int("flags") ?? 0))
    }

    public func boardContacts(boardKey: String) -> [LoRaBoardContact] {
        ((try? db.query("SELECT * FROM board_contact WHERE board_key = ?", [.text(boardKey)])) ?? []).map(boardContact(from:))
    }

    public func boardContact(boardKey: String, publicKey: String) -> LoRaBoardContact? {
        (try? db.query("SELECT * FROM board_contact WHERE board_key = ? AND public_key = ?", [.text(boardKey), .text(publicKey)]))?
            .first.map(boardContact(from:))
    }

    public func boardContactsAnyBoard(publicKey: String) -> [LoRaBoardContact] {
        ((try? db.query("SELECT * FROM board_contact WHERE public_key = ?", [.text(publicKey)])) ?? []).map(boardContact(from:))
    }

    public func countBoardContacts(boardKey: String) -> Int {
        Int((try? db.query("SELECT COUNT(*) AS n FROM board_contact WHERE board_key = ?", [.text(boardKey)]).first?.int("n")) ?? 0)
    }

    public func upsertBoardContact(_ row: LoRaBoardContact) {
        try? db.run("""
        INSERT INTO board_contact (board_key, public_key, lastmod, last_advert, flags) VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(board_key, public_key) DO UPDATE SET lastmod = excluded.lastmod, last_advert = excluded.last_advert,
          flags = excluded.flags
        """, [.text(row.boardKey), .text(row.publicKey), .int(Int64(row.lastmod)), .int(Int64(row.lastAdvert)), .int(Int64(row.flags))])
    }

    public func deleteBoardContact(boardKey: String, publicKey: String) {
        try? db.run("DELETE FROM board_contact WHERE board_key = ? AND public_key = ?", [.text(boardKey), .text(publicKey)])
    }

    // MARK: - contact

    private func contact(from row: LoRaRow) -> LoRaContactRecord {
        LoRaContactRecord(publicKey: row.text("public_key") ?? "", type: Int(row.int("type") ?? 1), name: row.text("name") ?? "",
                          alias: row.text("alias"), isSaved: row.int("is_saved") == 1, heardAtMs: row.int("heard_at_ms"),
                          outPathLength: Int(row.int("out_path_len") ?? 255), outPath: row.blob("out_path"),
                          advertHops: row.int("advert_hops").map(Int.init), advertSNR: row.real("advert_snr"),
                          lastMessageSNR: row.real("last_msg_snr"), gsecUserID: row.text("gsec_user_id"),
                          gsecRoomID: row.text("gsec_room_id"), gsecCardTimestamp: row.int("gsec_card_ts"),
                          createdMs: row.int("created_ms") ?? 0)
    }

    public func contact(_ publicKey: String) -> LoRaContactRecord? {
        (try? db.query("SELECT * FROM contact WHERE public_key = ?", [.text(publicKey)]))?.first.map(contact(from:))
    }

    public func allContacts() -> [LoRaContactRecord] {
        ((try? db.query("SELECT * FROM contact")) ?? []).map(contact(from:))
    }

    public func contacts(gsecUserID: String) -> [LoRaContactRecord] {
        ((try? db.query("SELECT * FROM contact WHERE gsec_user_id = ?", [.text(gsecUserID)])) ?? []).map(contact(from:))
    }

    /// §2.2: a 6-byte prefix → the contact; those on `boardKey` first.
    public func contact(prefix12: String, boardKey: String?) -> LoRaContactRecord? {
        let prefix = prefix12.lowercased()
        let candidates = ((try? db.query("SELECT * FROM contact WHERE substr(public_key, 1, 12) = ?", [.text(prefix)])) ?? [])
            .map(contact(from:))
        guard candidates.count > 1, let boardKey else { return candidates.first }
        let onBoard = Set(boardContacts(boardKey: boardKey).map(\.publicKey))
        return candidates.first { onBoard.contains($0.publicKey) } ?? candidates.first
    }

    public func upsertContact(_ record: LoRaContactRecord) {
        try? db.run("""
        INSERT INTO contact (public_key, type, name, alias, is_saved, heard_at_ms, out_path_len, out_path, advert_hops, advert_snr,
          last_msg_snr, gsec_user_id, gsec_room_id, gsec_card_ts, created_ms) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(public_key) DO UPDATE SET type = excluded.type, name = excluded.name, alias = excluded.alias,
          is_saved = excluded.is_saved, heard_at_ms = excluded.heard_at_ms, out_path_len = excluded.out_path_len,
          out_path = excluded.out_path, advert_hops = excluded.advert_hops, advert_snr = excluded.advert_snr,
          last_msg_snr = excluded.last_msg_snr, gsec_user_id = excluded.gsec_user_id, gsec_room_id = excluded.gsec_room_id,
          gsec_card_ts = excluded.gsec_card_ts
        """, [.text(record.publicKey), .int(Int64(record.type)), .text(record.name), .optional(record.alias), .bool(record.isSaved),
              .optional(record.heardAtMs), .int(Int64(record.outPathLength)), .optional(record.outPath), .optional(record.advertHops),
              .optional(record.advertSNR), .optional(record.lastMessageSNR), .optional(record.gsecUserID), .optional(record.gsecRoomID),
              .optional(record.gsecCardTimestamp), .int(record.createdMs)])
    }

    // MARK: - grp, board_slot

    private func group(from row: LoRaRow) -> LoRaGroupRecord {
        LoRaGroupRecord(secretHex: row.text("secret_hex") ?? "", name: row.text("name") ?? "",
                        kind: LoRaGroupKind(rawValue: Int(row.int("kind") ?? 0)) ?? .private, publicAck: row.int("public_ack") == 1,
                        createdMs: row.int("created_ms") ?? 0)
    }

    public func group(_ secretHex: String) -> LoRaGroupRecord? {
        (try? db.query("SELECT * FROM grp WHERE secret_hex = ?", [.text(secretHex)]))?.first.map(group(from:))
    }

    public func allGroups() -> [LoRaGroupRecord] {
        ((try? db.query("SELECT * FROM grp ORDER BY created_ms")) ?? []).map(group(from:))
    }

    public func upsertGroup(_ record: LoRaGroupRecord) {
        try? db.run("""
        INSERT INTO grp (secret_hex, name, kind, public_ack, created_ms) VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(secret_hex) DO UPDATE SET name = excluded.name, kind = excluded.kind, public_ack = excluded.public_ack
        """, [.text(record.secretHex), .text(record.name), .int(Int64(record.kind.rawValue)), .bool(record.publicAck), .int(record.createdMs)])
    }

    /// slot → secret of one board.
    public func boardSlots(boardKey: String) -> [Int: String] {
        var slots: [Int: String] = [:]
        for row in (try? db.query("SELECT slot, secret_hex FROM board_slot WHERE board_key = ?", [.text(boardKey)])) ?? [] {
            if let slot = row.int("slot"), let secret = row.text("secret_hex") { slots[Int(slot)] = secret }
        }
        return slots
    }

    public func replaceBoardSlots(boardKey: String, _ slots: [Int: String]) {
        try? db.run("DELETE FROM board_slot WHERE board_key = ?", [.text(boardKey)])
        for (slot, secret) in slots { setBoardSlot(boardKey: boardKey, slot: slot, secretHex: secret) }
    }

    public func setBoardSlot(boardKey: String, slot: Int, secretHex: String) {
        try? db.run("INSERT OR REPLACE INTO board_slot (board_key, slot, secret_hex) VALUES (?, ?, ?)",
                    [.text(boardKey), .int(Int64(slot)), .text(secretHex)])
    }

    public func deleteBoardSlots(secretHex: String) {
        try? db.run("DELETE FROM board_slot WHERE secret_hex = ?", [.text(secretHex)])
    }

    public func hasAnyBoardSlot(secretHex: String) -> Bool {
        ((try? db.query("SELECT 1 FROM board_slot WHERE secret_hex = ? LIMIT 1", [.text(secretHex)]))?.isEmpty == false)
    }

    // MARK: - conversation

    private func conversation(from row: LoRaRow) -> LoRaConversationRecord {
        LoRaConversationRecord(id: row.text("id") ?? "", lastMessageMs: row.int("last_message_ms") ?? 0,
                               lastReadMs: row.int("last_read_ms") ?? 0, unread: Int(row.int("unread") ?? 0))
    }

    public func conversation(_ id: String) -> LoRaConversationRecord? {
        (try? db.query("SELECT * FROM conversation WHERE id = ?", [.text(id)]))?.first.map(conversation(from:))
    }

    public func allConversations() -> [LoRaConversationRecord] {
        ((try? db.query("SELECT * FROM conversation ORDER BY last_message_ms DESC")) ?? []).map(conversation(from:))
    }

    public func ensureConversation(_ id: String) {
        try? db.run("INSERT OR IGNORE INTO conversation (id) VALUES (?)", [.text(id)])
    }

    public func touchConversation(_ id: String, lastMessageMs: Int64, unreadIncrement: Int) {
        ensureConversation(id)
        try? db.run("UPDATE conversation SET last_message_ms = MAX(last_message_ms, ?), unread = unread + ? WHERE id = ?",
                    [.int(lastMessageMs), .int(Int64(unreadIncrement)), .text(id)])
    }

    public func markRead(_ id: String, atMs: Int64) {
        try? db.run("UPDATE conversation SET unread = 0, last_read_ms = MAX(last_read_ms, ?) WHERE id = ?", [.int(atMs), .text(id)])
    }

    /// An unresolved conversation found its contact (`p:<prefix>` → `c:<pubkey>`), or a slot its group.
    public func moveConversation(from oldID: String, to newID: String) {
        guard oldID != newID, let old = conversation(oldID) else { return }
        ensureConversation(newID)
        try? db.run("UPDATE message SET conversation_id = ? WHERE conversation_id = ?", [.text(newID), .text(oldID)])
        try? db.run("UPDATE conversation SET last_message_ms = MAX(last_message_ms, ?), unread = unread + ? WHERE id = ?",
                    [.int(old.lastMessageMs), .int(Int64(old.unread)), .text(newID)])
        try? db.run("DELETE FROM conversation WHERE id = ?", [.text(oldID)])
    }

    // MARK: - message

    private func message(from row: LoRaRow) -> LoRaMessageRecord {
        LoRaMessageRecord(id: row.text("id") ?? "", conversationID: row.text("conversation_id") ?? "",
                          isOutgoing: row.int("outgoing") == 1, senderKey: row.text("sender_key"), senderName: row.text("sender_name"),
                          text: row.text("text") ?? "", radioTimestamp: UInt32(clamping: row.int("radio_ts") ?? 0),
                          displayMs: row.int("display_ms") ?? 0, seq: row.int("seq") ?? 0,
                          state: LoRaMessageState(rawValue: Int(row.int("state") ?? 0)) ?? .queued,
                          attempt: Int(row.int("attempt") ?? 0),
                          ackCodes: LoRaMessageRecord.parseAckCodes(row.text("ack_codes") ?? ""),
                          lastFlood: row.int("last_flood") == 1, dueMs: row.int("due_ms"), rttMs: row.int("rtt_ms").map(Int.init),
                          snr: row.real("snr"), pathLength: row.int("path_len").map(Int.init), dedupKey: row.text("dedup_key"))
    }

    public var nextSeq: Int64 {
        ((try? db.query("SELECT COALESCE(MAX(seq), 0) + 1 AS n FROM message").first?.int("n")) ?? nil) ?? 1
    }

    /// Inserts a message (seq is assigned when 0). false when `dedup_key` already exists (§3.4) or on an error.
    @discardableResult
    public func insertMessage(_ message: LoRaMessageRecord) -> Bool {
        var message = message
        if message.seq == 0 { message.seq = nextSeq }
        ensureConversation(message.conversationID)
        let changed = (try? db.run("""
        INSERT OR IGNORE INTO message (id, conversation_id, outgoing, sender_key, sender_name, text, radio_ts, display_ms, seq, state,
          attempt, ack_codes, last_flood, due_ms, rtt_ms, snr, path_len, dedup_key) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """, values(message))) ?? 0
        return changed == 1
    }

    public func updateMessage(_ message: LoRaMessageRecord) {
        try? db.run("""
        UPDATE message SET conversation_id = ?, state = ?, attempt = ?, ack_codes = ?, last_flood = ?, due_ms = ?, rtt_ms = ?,
          radio_ts = ?, text = ? WHERE id = ?
        """, [.text(message.conversationID), .int(Int64(message.state.rawValue)), .int(Int64(message.attempt)), .text(message.ackCodesText),
              .bool(message.lastFlood), .optional(message.dueMs), .optional(message.rttMs), .int(Int64(message.radioTimestamp)),
              .text(message.text), .text(message.id)])
    }

    public func deleteMessage(id: String) {
        try? db.run("DELETE FROM message WHERE id = ?", [.text(id)])
    }

    public func message(id: String) -> LoRaMessageRecord? {
        (try? db.query("SELECT * FROM message WHERE id = ?", [.text(id)]))?.first.map(message(from:))
    }

    /// Ordered by display time, then seq (§3.5).
    public func messages(conversationID: String) -> [LoRaMessageRecord] {
        ((try? db.query("SELECT * FROM message WHERE conversation_id = ? ORDER BY display_ms, seq", [.text(conversationID)])) ?? [])
            .map(message(from:))
    }

    public func lastMessage(conversationID: String) -> LoRaMessageRecord? {
        (try? db.query("SELECT * FROM message WHERE conversation_id = ? ORDER BY display_ms DESC, seq DESC LIMIT 1",
                       [.text(conversationID)]))?.first.map(message(from:))
    }

    /// Outgoing messages in the given states, by seq.
    public func outgoing(states: [LoRaMessageState]) -> [LoRaMessageRecord] {
        let list = states.map { String($0.rawValue) }.joined(separator: ",")
        return ((try? db.query("SELECT * FROM message WHERE outgoing = 1 AND state IN (\(list)) ORDER BY seq")) ?? []).map(message(from:))
    }

    /// The outgoing message whose acks include `ack`, in any state but delivered (§3.2 step 6).
    public func message(ack: UInt32) -> LoRaMessageRecord? {
        let code = String(format: "%08x", ack)
        return (try? db.query("""
        SELECT * FROM message WHERE outgoing = 1 AND state != 3 AND (',' || ack_codes || ',') LIKE ? ORDER BY seq DESC LIMIT 1
        """, [.text("%," + code + ",%")]))?.first.map(message(from:))
    }

    /// The last radio_ts of a conversation (§3.2 step 1).
    public func lastRadioTimestamp(conversationID: String) -> UInt32 {
        UInt32(clamping: ((try? db.query("SELECT COALESCE(MAX(radio_ts), 0) AS n FROM message WHERE conversation_id = ? AND outgoing = 1",
                                         [.text(conversationID)]).first?.int("n")) ?? nil) ?? 0)
    }

    public func hasMessages(conversationID: String) -> Bool {
        ((try? db.query("SELECT 1 FROM message WHERE conversation_id = ? LIMIT 1", [.text(conversationID)]))?.isEmpty == false)
    }

    private func values(_ message: LoRaMessageRecord) -> [LoRaSQLValue] {
        [.text(message.id), .text(message.conversationID), .bool(message.isOutgoing), .optional(message.senderKey),
         .optional(message.senderName), .text(message.text), .int(Int64(message.radioTimestamp)), .int(message.displayMs),
         .int(message.seq), .int(Int64(message.state.rawValue)), .int(Int64(message.attempt)), .text(message.ackCodesText),
         .bool(message.lastFlood), .optional(message.dueMs), .optional(message.rttMs), .optional(message.snr),
         .optional(message.pathLength), .optional(message.dedupKey)]
    }
}
