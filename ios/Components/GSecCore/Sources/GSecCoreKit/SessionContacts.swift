// GSEC (LORA-PHASE2): contacts — the board mirror (spec §1.4, §2), “heard” (§4.2), favourites and the full board
// (§4.3), the route (§4.4), the network and “Heard nearby” from 0x88 / 0x8A (§4.5), adding (§5) and the own advert (§7).
import Foundation

public enum GSecCoreBoardWrite: Equatable, Sendable {
    case ok
    /// The contact table is full (ERR 3): “The device is full”.
    case full
    /// No board or no answer: later.
    case noLink
}

public enum GSecCoreAddContactResult: Equatable, Sendable {
    case added
    /// A repeater, room server or sensor: saved in Network (§5).
    case infrastructure
    case invalid
}

public enum GSecCoreAnnounceResult: Equatable, Sendable {
    case sent
    case tooSoon
    case notReady
}

@MainActor
extension GSecCoreSession {
    // MARK: - Sync (§1.4 step 7, §4.2 point 2)

    func contactSyncPlan(boardKey: String) -> GSecCoreContactSyncPlan {
        guard let store, let board = store.board(boardKey) else { return GSecCoreContactSyncPlan(since: 0, knownCount: 0) }
        return GSecCoreContactSyncPlan(since: board.sinceLastmod, knownCount: store.countBoardContacts(boardKey: board.boardKey))
    }

    func contactsSynced(_ sync: GSecCoreContactSync) {
        guard let store else { return }
        let nowMs = nowMs
        try? store.transaction {
            for contact in sync.contacts {
                mirror(contact, boardKey: sync.boardKey, skewSeconds: sync.skewSeconds, nowMs: nowMs, heardNow: false)
            }
            if sync.isFull {
                let present = Set(sync.contacts.map(\.publicKeyHex))
                for row in store.boardContacts(boardKey: sync.boardKey) where !present.contains(row.publicKey) {
                    store.deleteBoardContact(boardKey: sync.boardKey, publicKey: row.publicKey)
                }
            }
            var board = store.board(sync.boardKey) ?? LoRaBoardRecord(boardKey: sync.boardKey, name: client.selfInfo?.name ?? "")
            board.sinceLastmod = max(board.sinceLastmod, sync.mostRecentLastmod)
            store.upsertBoard(board)
        }
        resolvePendingConversations()
        changed()
    }

    /// A board record into `contact` and `board_contact`. Type 1 is a saved person; 2–4 are the network.
    @discardableResult
    func mirror(_ contact: GSecCoreContact, boardKey: String, skewSeconds: Int64, nowMs: Int64, heardNow: Bool) -> LoRaContactRecord? {
        guard let store else { return nil }
        let publicKey = contact.publicKeyHex
        let stored = store.boardContact(boardKey: boardKey, publicKey: publicKey)
        var record = store.contact(publicKey)
            ?? LoRaContactRecord(publicKey: publicKey, type: Int(contact.type), name: contact.name, createdMs: nowMs)
        record.type = Int(contact.type)
        if !contact.name.isEmpty { record.name = contact.name }
        if contact.type == GSecCoreLimits.contactTypeChat { record.isSaved = true }
        record.outPathLength = Int(contact.outPathLength)
        record.outPath = contact.outPath.isEmpty ? nil : contact.outPath
        if heardNow {
            record.heardAtMs = nowMs
        } else {
            record.heardAtMs = LoRaRules.heardAfterSync(current: record.heardAtMs, storedLastmod: stored?.lastmod,
                                                        newLastmod: contact.lastModified, skewSeconds: skewSeconds, nowMs: nowMs)
        }
        store.upsertContact(record)
        store.upsertBoardContact(LoRaBoardContact(boardKey: boardKey, publicKey: publicKey, lastmod: contact.lastModified,
                                                  lastAdvert: contact.lastAdvert, flags: contact.flags))
        return record
    }

    /// `p:<prefix12>` conversations whose sender is now known move to `c:<pubkey>`.
    func resolvePendingConversations() {
        guard let store else { return }
        for conversation in store.allConversations() {
            guard case .pending(let rest) = conversation.conversationID, rest.count == 12,
                  let contact = store.contact(prefix12: rest, boardKey: client.boardKey) else { continue }
            store.moveConversation(from: conversation.id, to: LoRaConversationID.contact(contact.publicKey).rawValue)
        }
    }

    // MARK: - Pushes

    /// 0x80 / 0x81: heard now; the board's record (path, lastmod) is read at once.
    func heardContact(publicKey: Data, refresh: Bool) {
        guard let store else { return }
        let hex = GSecCoreHex.encode(publicKey)
        if var record = store.contact(hex) {
            record.heardAtMs = nowMs
            store.upsertContact(record)
            changed()
        }
        guard refresh, let boardKey = client.boardKey else { return }
        client.contact(publicKey: publicKey) { [weak self] contact in
            guard let self, let contact else { return }
            mirror(contact, boardKey: boardKey, skewSeconds: client.skewSeconds, nowMs: nowMs, heardNow: true)
            resolvePendingConversations()
            changed()
        }
    }

    /// 0x8A: a node the board did not add (types 2–4; a person when the board's table is full): heard now.
    func newAdvert(_ contact: GSecCoreContact) {
        guard let store else { return }
        let hex = contact.publicKeyHex
        var record = store.contact(hex) ?? LoRaContactRecord(publicKey: hex, type: Int(contact.type), name: contact.name, createdMs: nowMs)
        record.type = Int(contact.type)
        if !contact.name.isEmpty { record.name = contact.name }
        record.heardAtMs = nowMs
        if contact.outPathLength != GSecCoreLimits.outPathUnknown { record.advertHops = Int(contact.outPathLength & 63) }
        store.upsertContact(record)
        changed()
    }

    /// 0x8F: the board overwrote a contact — the contact and its conversation stay (§4.3).
    func boardDeletedContact(_ publicKey: Data) {
        guard let store, let boardKey = client.boardKey else { return }
        store.deleteBoardContact(boardKey: boardKey, publicKey: GSecCoreHex.encode(publicKey))
        changed()
    }

    /// 0x88 with an advert (§4.5): the smallest hop count within 30 s; heard now.
    func heardAdvert(_ advert: LoRaRules.HeardAdvert, snr: Double) {
        guard let store, var record = store.contact(advert.publicKeyHex) else { return }
        let nowMs = nowMs
        var hops = advert.hops
        var takeSNR = true
        if let window = advertWindows[advert.publicKeyHex], nowMs - window.startMs < LoRaRules.advertWindowMs {
            takeSNR = advert.hops < window.hops
            hops = min(window.hops, advert.hops)
            advertWindows[advert.publicKeyHex] = (window.startMs, hops)
        } else {
            advertWindows[advert.publicKeyHex] = (nowMs, hops)
        }
        advertWindows = advertWindows.filter { nowMs - $0.value.startMs < LoRaRules.advertWindowMs }
        record.heardAtMs = nowMs
        record.advertHops = hops
        if takeSNR { record.advertSNR = snr }
        store.upsertContact(record)
        changed()
    }

    // MARK: - Writing to the board (§4.3)

    /// Makes sure the contact is on the board: the board's own record when it has one, else a new one (flags 1,
    /// unknown path, last_advert 0, lastmod 1).
    func ensureOnBoard(publicKey: String, completion: @escaping (GSecCoreBoardWrite) -> Void) {
        guard client.state == .ready, let store, let boardKey = client.boardKey, let key = GSecCoreHex.decode(publicKey) else {
            completion(.noLink)
            return
        }
        if store.boardContact(boardKey: boardKey, publicKey: publicKey) != nil { completion(.ok); return }
        client.contact(publicKey: key) { [weak self] existing in
            guard let self else { return }
            if let existing {
                mirror(existing, boardKey: boardKey, skewSeconds: client.skewSeconds, nowMs: nowMs, heardNow: false)
                completion(.ok)
                return
            }
            let record = self.store?.contact(publicKey)
            let name = record?.name.isEmpty == false ? record!.name : String(publicKey.prefix(12))
            let type = UInt8(clamping: record?.type ?? Int(GSecCoreLimits.contactTypeChat))
            let contact = GSecCoreCommands.newContact(publicKey: key, name: name, type: type)
            client.writeContact(contact) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success:
                    self.store?.upsertBoardContact(LoRaBoardContact(boardKey: boardKey, publicKey: publicKey, lastmod: contact.lastModified,
                                                                    lastAdvert: 0, flags: contact.flags))
                    setBoardFull(false)
                    changed()
                    completion(.ok)
                case .failure(.radio(code: GSecCoreErrorCode.tableFull.rawValue)):
                    setBoardFull(true)
                    completion(.full)
                case .failure:
                    completion(.noLink)
                }
            }
        }
    }

    /// §4.3: favourite (flags bit 0) so the board never overwrites it — an echo of the board's record with `flags |= 1`.
    func makeFavourite(publicKey: String) {
        guard client.state == .ready, let store, let boardKey = client.boardKey, let key = GSecCoreHex.decode(publicKey) else {
            addPending(contact: publicKey)
            return
        }
        if store.boardContact(boardKey: boardKey, publicKey: publicKey)?.isFavourite == true { return }
        client.contact(publicKey: key) { [weak self] existing in
            guard let self else { return }
            guard var existing else {
                ensureOnBoard(publicKey: publicKey) { _ in } // a new record is a favourite already
                return
            }
            guard existing.flags & 1 == 0 else {
                mirror(existing, boardKey: boardKey, skewSeconds: client.skewSeconds, nowMs: nowMs, heardNow: false)
                return
            }
            existing.flags |= 1
            client.writeContact(existing) { [weak self] result in
                guard let self, case .success = result else { return }
                mirror(existing, boardKey: boardKey, skewSeconds: client.skewSeconds, nowMs: nowMs, heardNow: false)
                changed()
            }
        }
    }

    func addPending(contact publicKey: String) {
        guard let store else { return }
        var pending = store.metaList(LoRaStore.MetaKey.pendingContacts)
        guard !pending.contains(publicKey) else { return }
        pending.append(publicKey)
        store.setMetaList(LoRaStore.MetaKey.pendingContacts, pending)
    }

    /// Contacts added while no board was connected (manual, QR, gsec cards, migration).
    func writePendingContacts() {
        guard let store else { return }
        for publicKey in store.metaList(LoRaStore.MetaKey.pendingContacts) {
            ensureOnBoard(publicKey: publicKey) { [weak self] result in
                guard let self, result == .ok, let store = self.store else { return }
                makeFavourite(publicKey: publicKey)
                store.setMetaList(LoRaStore.MetaKey.pendingContacts,
                                  store.metaList(LoRaStore.MetaKey.pendingContacts).filter { $0 != publicKey })
            }
        }
    }

    /// Contacts with a conversation or from gsec are favourites on the current board.
    func favouriteConversationContacts() {
        guard let store, let boardKey = client.boardKey else { return }
        var keys = Set<String>()
        for conversation in store.allConversations() {
            if case .contact(let key) = conversation.conversationID { keys.insert(key) }
        }
        for contact in store.allContacts() where contact.gsecUserID != nil && contact.isSaved { keys.insert(contact.publicKey) }
        for key in keys.sorted() where store.boardContact(boardKey: boardKey, publicKey: key)?.isFavourite != true {
            makeFavourite(publicKey: key)
        }
    }

    // MARK: - Adding (§5, §12.9)

    /// Manual entry, a QR code or “Add” in “Heard nearby”: a saved person, a favourite on the board.
    @discardableResult
    public func addContact(publicKeyHex: String, name: String, type: Int = LoRaNodeType.chat.rawValue) -> GSecCoreAddContactResult {
        let hex = publicKeyHex.filter { !$0.isWhitespace }.lowercased()
        guard let store, hex.count == 64, GSecCoreHex.decode(hex) != nil else { return .invalid }
        let trimmed = GSecCoreText.truncateUTF8(name.trimmingCharacters(in: .whitespacesAndNewlines), maxBytes: GSecCoreLimits.maxNameBytes)
        var record = store.contact(hex) ?? LoRaContactRecord(publicKey: hex, type: type, name: trimmed, createdMs: nowMs)
        if record.name.isEmpty { record.name = trimmed }
        guard type == LoRaNodeType.chat.rawValue else {
            record.type = type
            store.upsertContact(record)
            changed()
            return .infrastructure
        }
        record.type = type
        record.isSaved = true
        store.upsertContact(record)
        changed()
        if client.state == .ready {
            ensureOnBoard(publicKey: hex) { [weak self] result in
                if result == .ok { self?.makeFavourite(publicKey: hex) } else { self?.addPending(contact: hex) }
                if result == .full { self?.notice = GSecCoreL10n.tr("contact_failed") }
            }
        } else {
            addPending(contact: hex)
        }
        return .added
    }

    /// `meshcore://<hex>` (a signed advert): IMPORT_CONTACT; the board adds a person by itself (0x80), else 0x8A.
    public func importSignedAdvert(_ packet: Data, completion: @escaping (Bool) -> Void) {
        guard client.state == .ready else { completion(false); return }
        client.importContact(packet: packet) { [weak self] ok in
            if ok { self?.client.syncContacts() }
            completion(ok)
        }
    }

    /// “Remove LoRa contact” / cleanup: REMOVE_CONTACT, `is_saved = 0`; the record and the conversation stay.
    public func removeContact(publicKey: String) {
        guard let store, var record = store.contact(publicKey) else { return }
        record.isSaved = false
        store.upsertContact(record)
        store.setMetaList(LoRaStore.MetaKey.pendingContacts,
                          store.metaList(LoRaStore.MetaKey.pendingContacts).filter { $0 != publicKey })
        if let boardKey = client.boardKey, let key = GSecCoreHex.decode(publicKey), client.state == .ready {
            client.removeContact(publicKey: key) { [weak self] ok in
                guard let self, ok else { return }
                self.store?.deleteBoardContact(boardKey: boardKey, publicKey: publicKey)
                setBoardFull(false)
                changed()
            }
        }
        changed()
    }

    /// §4.3 “Remove from device (N)”.
    public func removeFromBoard(publicKeys: [String]) {
        for key in publicKeys { removeContact(publicKey: key) }
    }

    /// “Rename”: a local alias (empty = the name from the advert).
    public func rename(publicKey: String, alias: String) {
        guard let store, var record = store.contact(publicKey) else { return }
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        record.alias = trimmed.isEmpty ? nil : trimmed
        store.upsertContact(record)
        changed()
    }

    // MARK: - Route (§4.4)

    /// “Find route again”: RESET_PATH, SEND_PATH_DISCOVERY_REQ, wait for 0x8D. The text to show.
    public func findRoute(publicKey: String, completion: @escaping (String) -> Void) {
        let notFound = GSecCoreL10n.tr("profile_route_not_found")
        guard client.state == .ready, let key = GSecCoreHex.decode(publicKey) else { completion(notFound); return }
        let prefix = String(publicKey.prefix(12))
        client.resetPath(publicKey: key)
        if var record = store?.contact(publicKey) {
            record.outPathLength = Int(GSecCoreLimits.outPathUnknown)
            record.outPath = nil
            store?.upsertContact(record)
            changed()
        }
        client.sendPathDiscovery(publicKey: key) { [weak self] result in
            guard let self else { return }
            guard case .success(let info) = result else { completion(notFound); return }
            let timer = scheduler.after(LoRaRules.pathDiscoveryWait(timeoutMs: info.suggestedTimeoutMs)) { [weak self] in
                guard let self, let discovery = pathDiscoveries.removeValue(forKey: prefix) else { return }
                discovery.done(nil)
            }
            pathDiscoveries[prefix]?.timer.cancel()
            pathDiscoveries[prefix] = (publicKey, timer, { route in completion(route.map { GSecCoreL10n.tr("profile_route_found", $0) } ?? notFound) })
        }
    }

    /// 0x8D: the board does not keep the found path (F9) — written by an echo of its record.
    func pathDiscovered(prefix: Data, outPathLength: UInt8, outPath: Data) {
        let prefix12 = GSecCoreHex.encode(prefix.prefix(GSecCoreLimits.pubKeyPrefixBytes))
        guard let discovery = pathDiscoveries.removeValue(forKey: prefix12), let key = GSecCoreHex.decode(discovery.publicKey),
              let boardKey = client.boardKey else { return }
        discovery.timer.cancel()
        let route = LoRaText.route(LoRaRoute(outPathLength: Int(outPathLength)))
        client.contact(publicKey: key) { [weak self] existing in
            guard let self else { return }
            guard var existing else { discovery.done(route); return }
            existing.outPathLength = outPathLength
            existing.outPath = outPath
            client.writeContact(existing) { [weak self] result in
                guard let self else { return }
                if case .success = result {
                    mirror(existing, boardKey: boardKey, skewSeconds: client.skewSeconds, nowMs: nowMs, heardNow: false)
                    changed()
                }
                discovery.done(route)
            }
        }
    }

    // MARK: - Own advert (§7)

    /// At `ready`: zero hop, when the last advert (any board) is at least 60 min old.
    func autoAdvertIfNeeded() {
        guard let store, client.state == .ready,
              LoRaRules.needsAutoAdvert(lastAdvertMs: store.metaInt(LoRaStore.MetaKey.lastSelfAdvertMs), nowMs: nowMs) else { return }
        client.sendSelfAdvert(flood: false) { [weak self] ok in
            guard let self, ok else { return }
            self.store?.setMeta(LoRaStore.MetaKey.lastSelfAdvertMs, String(nowMs))
        }
    }

    /// “Announce to nearby devices”: flood, at most once per 5 min.
    public func announce(completion: @escaping (GSecCoreAnnounceResult) -> Void) {
        guard let store, client.state == .ready else { completion(.notReady); return }
        guard LoRaRules.allowsManualAdvert(lastManualMs: store.metaInt(LoRaStore.MetaKey.lastManualAdvertMs), nowMs: nowMs) else {
            completion(.tooSoon)
            return
        }
        client.sendSelfAdvert(flood: true) { [weak self] ok in
            guard let self else { return }
            if ok {
                self.store?.setMeta(LoRaStore.MetaKey.lastManualAdvertMs, String(nowMs))
                self.store?.setMeta(LoRaStore.MetaKey.lastSelfAdvertMs, String(nowMs))
            }
            completion(ok ? .sent : .notReady)
        }
    }

    /// “My name in the LoRa network”: SET_ADVERT_NAME (≤ 31 B), then a zero-hop advert.
    public func setNodeName(_ name: String, completion: @escaping (Bool) -> Void) {
        let trimmed = GSecCoreText.truncateUTF8(name.trimmingCharacters(in: .whitespacesAndNewlines), maxBytes: GSecCoreLimits.maxNameBytes)
        guard client.state == .ready, !trimmed.isEmpty else { completion(false); return }
        client.setAdvertName(trimmed) { [weak self] ok in
            guard let self else { return }
            if ok {
                client.sendSelfAdvert(flood: false) { [weak self] sent in
                    guard let self, sent else { return }
                    self.store?.setMeta(LoRaStore.MetaKey.lastSelfAdvertMs, String(nowMs))
                }
                if let boardKey = client.boardKey, var board = store?.board(boardKey) {
                    board.name = trimmed
                    store?.upsertBoard(board)
                }
                changed()
            }
            completion(ok)
        }
    }
}
