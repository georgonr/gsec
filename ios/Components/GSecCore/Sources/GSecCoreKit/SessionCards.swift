// GSEC (LORA-PHASE2): the hidden key exchange through gsec (spec §8). The card (format v1, unchanged) goes into ≤ 30
// recent encrypted DMs and into a DM when it is opened; a received card makes a saved LoRa contact (a favourite on the
// board) linked to the gsec account — the only link between LoRa and gsec (profile: “gSec account”).
import Foundation

@MainActor
extension GSecCoreSession {
    /// `cards_sent` in meta: room → the pubkey last sent there.
    var cardsSent: [String: String] {
        get {
            guard let json = store?.meta(LoRaStore.MetaKey.cardsSent), let data = json.data(using: .utf8),
                  let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
            return map
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            store?.setMeta(LoRaStore.MetaKey.cardsSent, String(decoding: data, as: UTF8.self))
        }
    }

    /// After `ready`: the card with the current key into DMs that don't have it yet (most recent first).
    public func sendCardsIfNeeded() async {
        guard !isSendingCards, client.state == .ready, let bridge else { return }
        isSendingCards = true
        defer { isSendingCards = false }
        let rooms = await bridge.cardRooms(limit: Self.maxCardRoomsPerRun)
        for room in rooms.prefix(Self.maxCardRoomsPerRun) {
            await sendCardIfNeeded(room)
        }
    }

    /// A room was opened: its card, if it is an encrypted DM without the current one.
    public func roomOpened(roomID: String) async {
        guard client.state == .ready, let bridge, let room = await bridge.roomInfo(roomID: roomID) else { return }
        await sendCardIfNeeded(room)
    }

    /// “Choose from gSec contacts”: the card goes into the DM (if not there yet); the contact appears when the other side's
    /// card arrives. Returns the text to show.
    public func requestKeyExchange(room: GSecCoreRoomInfo) async -> String {
        let name = room.otherUserID.flatMap { bridge?.displayName(userID: $0) } ?? room.name
        if client.state == .ready { await sendCardIfNeeded(room) }
        return GSecCoreL10n.tr("add_gsec_pending", name)
    }

    private func sendCardIfNeeded(_ room: GSecCoreRoomInfo) async {
        guard room.isEncrypted, room.isDirect, let bridge, let info = client.selfInfo,
              cardsSent[room.roomID] != info.publicKeyHex, !cardRoomsInProgress.contains(room.roomID) else { return }
        cardRoomsInProgress.insert(room.roomID)
        defer { cardRoomsInProgress.remove(room.roomID) }
        let card = GSecCoreCard(publicKeyHex: info.publicKeyHex, name: info.name, userID: bridge.userID)
        let userID = bridge.userID
        guard await bridge.sendMessage(contentJSON: GSecCoreJSON.string(card.content), roomID: room.roomID),
              self.userID == userID else { return }
        var sent = cardsSent
        sent[room.roomID] = info.publicKeyHex
        cardsSent = sent
    }

    /// A card seen in a timeline (§8 point 2); ignored unless it is for the configured account and acceptable.
    public func handle(card: GSecCoreCard, context: GSecCoreEventContext) {
        guard context.ownUserID == userID, let store else { return }
        let existing = store.contact(card.publicKeyHex)
        guard GSecCoreAcceptance.acceptsCard(card, context: context, storedCardTimestamp: existing?.gsecCardTimestamp) else { return }
        let name = GSecCoreText.truncateUTF8(card.name, maxBytes: GSecCoreLimits.maxNameBytes)
        var record = existing ?? LoRaContactRecord(publicKey: card.publicKeyHex, type: LoRaNodeType.chat.rawValue, name: name, createdMs: nowMs)
        if record.name.isEmpty { record.name = name }
        record.type = LoRaNodeType.chat.rawValue
        record.isSaved = true
        record.gsecUserID = card.userID
        record.gsecRoomID = context.roomID
        record.gsecCardTimestamp = Int64(clamping: context.timestamp)
        store.upsertContact(record)
        changed()
        if client.state == .ready {
            ensureOnBoard(publicKey: card.publicKeyHex) { [weak self] result in
                if result == .ok { self?.makeFavourite(publicKey: card.publicKeyHex) } else { self?.addPending(contact: card.publicKeyHex) }
            }
        } else {
            addPending(contact: card.publicKeyHex)
        }
    }

    public func displayName(userID: String) -> String? { bridge?.displayName(userID: userID) }

    public func roomName(roomID: String) -> String? { bridge?.roomName(roomID: roomID) }

    /// Encrypted one-to-one DMs for “Choose from gSec contacts”.
    public func gsecDirectRooms() async -> [GSecCoreRoomInfo] {
        guard let bridge else { return [] }
        return await bridge.cardRooms(limit: 200).filter { $0.isEncrypted && $0.isDirect }
    }
}
