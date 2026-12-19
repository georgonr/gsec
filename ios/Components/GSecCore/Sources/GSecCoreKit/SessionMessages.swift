// GSEC (LORA-PHASE2): messages — the send state machine (spec §3.2, §3.3), receiving with dedup (§3.4) and display
// time (§3.5), unread counts and notifications. Every state is in the database; timers run by the wall clock (`due_ms`).
import Foundation

public enum GSecCoreSendError: Error, Equatable, Sendable {
    case empty
    case tooLong
    case notWritable
    case noAccount
}

@MainActor
extension GSecCoreSession {
    // MARK: - Writing

    /// Queues a text (also without a board): §3.2 step 1 / §3.3. The queue sends it when the board is ready.
    @discardableResult
    public func send(text: String, conversationID: LoRaConversationID) -> Result<LoRaMessageRecord, GSecCoreSendError> {
        guard let store else { return .failure(.noAccount) }
        guard conversationID.isWritable else { return .failure(.notWritable) }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure(.empty) }
        guard !LoRaRules.counter(text: text, limit: textLimit(for: conversationID)).isOver else { return .failure(.tooLong) }
        let nowMs = nowMs
        let id = conversationID.rawValue
        let message = LoRaMessageRecord(conversationID: id, isOutgoing: true, text: text,
                                        radioTimestamp: LoRaRules.radioTimestamp(nowMs: nowMs,
                                                                                 lastRadioTimestamp: store.lastRadioTimestamp(conversationID: id)),
                                        displayMs: nowMs, state: .queued)
        store.insertMessage(message)
        store.touchConversation(id, lastMessageMs: nowMs, unreadIncrement: 0)
        store.markRead(id, atMs: nowMs)
        if case .contact(let publicKey) = conversationID { makeFavourite(publicKey: publicKey) }
        changed()
        pumpQueue()
        return .success(store.message(id: message.id) ?? message)
    }

    /// §3.6: 160 B for a person, 160 − name − 2 for a group.
    public func textLimit(for conversationID: LoRaConversationID) -> Int {
        LoRaRules.textLimit(isGroup: conversationID.isGroup, ownNodeName: ownNodeName)
    }

    /// “Retry” (§3.2 step 7): the same radio_ts and acks, attempt 0, queued.
    public func retry(messageID: String) {
        guard let store, var message = store.message(id: messageID), message.isOutgoing,
              message.state == .unconfirmed || message.state == .failed else { return }
        message.state = .queued
        message.attempt = 0
        message.dueMs = nil
        store.updateMessage(message)
        changed()
        pumpQueue()
    }

    /// “Delete”: only on this phone.
    public func deleteMessage(id: String) {
        guard let store else { return }
        if activeDirectID == id { activeDirectID = nil }
        store.deleteMessage(id: id)
        changed()
        pumpQueue()
    }

    public func markRead(_ conversationID: String) {
        store?.markRead(conversationID, atMs: nowMs)
        changed()
    }

    // MARK: - Start (§3.2 step 9)

    /// After a start: `sending` → `queued`; an expired `awaitingAck` goes on as after a timeout. Never `failed`.
    func recoverAfterStart() {
        guard let store else { return }
        for var message in store.outgoing(states: [.sending]) {
            message.state = .queued
            store.updateMessage(message)
        }
        checkDueMessages()
    }

    /// The link is down: what was on its way to the board waits in the queue (attempt unchanged).
    func linkLost() {
        guard let store else { return }
        for var message in store.outgoing(states: [.sending]) {
            message.state = .queued
            store.updateMessage(message)
        }
        activeDirectID = nil
        groupInFlight = []
        for (_, discovery) in pathDiscoveries { discovery.timer.cancel(); discovery.done(nil) }
        pathDiscoveries = [:]
        changed()
    }

    // MARK: - Queue

    /// One 1:1 message at a time (F6), by seq; group messages go along (they wait for no ack).
    func pumpQueue() {
        guard client.state == .ready, let store else { return }
        let queued = store.outgoing(states: [.queued])
        for message in queued where LoRaConversationID(rawValue: message.conversationID)?.isGroup == true
            && !groupInFlight.contains(message.id) {
            sendGroup(message)
        }
        if let activeDirectID, let active = store.message(id: activeDirectID),
           active.state == .sending || active.state == .awaitingAck {
            return
        }
        activeDirectID = nil
        // The message that was in progress first (its timer ran out while the board was away), then by seq.
        let direct = queued.filter { if case .contact = LoRaConversationID(rawValue: $0.conversationID) { true } else { false } }
        guard let next = direct.first(where: { $0.attempt > 0 }) ?? direct.first,
              case .contact(let publicKey) = LoRaConversationID(rawValue: next.conversationID) else { return }
        activeDirectID = next.id
        ensureOnBoard(publicKey: publicKey) { [weak self] result in
            guard let self, activeDirectID == next.id, var message = self.store?.message(id: next.id), message.state == .queued else { return }
            switch result {
            case .ok:
                attempt(message, publicKey: publicKey, addedAgain: false, busyRetries: 0)
            case .full:
                message.state = .failed
                self.store?.updateMessage(message)
                activeDirectID = nil
                changed()
                pumpQueue()
            case .noLink:
                activeDirectID = nil
            }
        }
    }

    /// §3.2 step 4 (step 5 before: RESET_PATH before attempt 2 when it went direct so far).
    private func attempt(_ message: LoRaMessageRecord, publicKey: String, addedAgain: Bool, busyRetries: Int) {
        guard let store, let key = GSecCoreHex.decode(publicKey) else { return }
        var message = message
        if message.attempt == 2, !message.lastFlood, busyRetries == 0, !addedAgain {
            client.resetPath(publicKey: key)
        }
        message.state = .sending
        store.updateMessage(message)
        changed()
        let messageID = message.id
        client.sendText(message.text, to: key, timestamp: message.radioTimestamp, attempt: UInt8(message.attempt)) { [weak self] result in
            guard let self, let store = self.store, var message = store.message(id: messageID), message.state == .sending else { return }
            switch result {
            case .success(let info):
                if !message.ackCodes.contains(info.expectedAck) { message.ackCodes.append(info.expectedAck) }
                message.lastFlood = info.isFlood
                message.dueMs = LoRaRules.ackDueMs(nowMs: nowMs, timeoutMs: info.suggestedTimeoutMs)
                message.state = .awaitingAck
                store.updateMessage(message)
                scheduleDueTimer()
                changed()
            case .failure(.radio(code: GSecCoreErrorCode.notFound.rawValue)) where !addedAgain:
                // ERR 2: the contact is not on the board — write it and try the same attempt once more.
                if let boardKey = client.boardKey { store.deleteBoardContact(boardKey: boardKey, publicKey: publicKey) }
                ensureOnBoard(publicKey: publicKey) { [weak self] result in
                    guard let self, var message = self.store?.message(id: messageID), message.state == .sending else { return }
                    if result == .ok {
                        attempt(message, publicKey: publicKey, addedAgain: true, busyRetries: busyRetries)
                    } else {
                        message.state = result == .full ? .failed : .queued
                        self.store?.updateMessage(message)
                        activeDirectID = nil
                        changed()
                        pumpQueue()
                    }
                }
            case .failure(.radio(code: GSecCoreErrorCode.tableFull.rawValue)) where busyRetries < LoRaRules.busyRetries:
                // ERR 3: the board is busy — the same attempt again in 2 s, at most 3×.
                _ = scheduler.after(LoRaRules.busyRetryDelay) { [weak self] in
                    guard let self, let message = self.store?.message(id: messageID), message.state == .sending else { return }
                    attempt(message, publicKey: publicKey, addedAgain: addedAgain, busyRetries: busyRetries + 1)
                }
            case .failure(.timeout), .failure(.disconnected):
                message.state = .queued
                store.updateMessage(message)
                activeDirectID = nil
                changed()
            case .failure:
                attemptExpired(message)
            }
        }
    }

    /// §3.2 step 5: no confirmation in time.
    private func attemptExpired(_ message: LoRaMessageRecord) {
        guard let store else { return }
        var message = message
        message.dueMs = nil
        if message.attempt >= LoRaRules.maxAttempt {
            message.state = .unconfirmed
        } else {
            message.attempt += 1
            message.state = .queued
        }
        store.updateMessage(message)
        if message.state == .unconfirmed, activeDirectID == message.id { activeDirectID = nil }
        changed()
        if message.state == .queued, client.state == .ready, activeDirectID == message.id,
           case .contact(let publicKey) = LoRaConversationID(rawValue: message.conversationID) {
            attempt(message, publicKey: publicKey, addedAgain: false, busyRetries: 0)
        } else {
            pumpQueue()
        }
    }

    /// All `awaitingAck` whose `due_ms` has passed (§3.2 step 8), then the next timer.
    func checkDueMessages() {
        guard let store else { return }
        let nowMs = nowMs
        for message in store.outgoing(states: [.awaitingAck]) where (message.dueMs ?? 0) <= nowMs {
            if activeDirectID == nil { activeDirectID = message.id }
            attemptExpired(message)
        }
        scheduleDueTimer()
    }

    func scheduleDueTimer() {
        dueTimer?.cancel()
        guard let store, let next = store.outgoing(states: [.awaitingAck]).compactMap(\.dueMs).min() else { return }
        let seconds = max(0, Double(next - nowMs) / 1000)
        dueTimer = scheduler.after(seconds) { [weak self] in self?.checkDueMessages() }
    }

    /// §3.2 step 6: PUSH 0x82 — in any state but delivered, also after a restart.
    func confirmed(ack: UInt32, roundTripMs: UInt32) {
        guard let store, var message = store.message(ack: ack) else { return }
        message.state = .delivered
        message.rttMs = Int(roundTripMs)
        message.dueMs = nil
        store.updateMessage(message)
        if activeDirectID == message.id { activeDirectID = nil }
        scheduleDueTimer()
        changed()
        pumpQueue()
    }

    // MARK: - Groups (§3.3)

    private func sendGroup(_ message: LoRaMessageRecord) {
        guard case .group(let secretHex) = LoRaConversationID(rawValue: message.conversationID) else { return }
        groupInFlight.insert(message.id)
        var message = message
        message.state = .sending
        store?.updateMessage(message)
        changed()
        sendGroup(message, secretHex: secretHex, slotWritten: false)
    }

    private func sendGroup(_ message: LoRaMessageRecord, secretHex: String, slotWritten: Bool) {
        let messageID = message.id
        let finish: (LoRaMessageState) -> Void = { [weak self] state in
            guard let self, var message = self.store?.message(id: messageID) else { return }
            groupInFlight.remove(messageID)
            message.state = state
            self.store?.updateMessage(message)
            changed()
        }
        guard let slot = client.channels.first(where: { !$0.isEmpty && $0.secretHex == secretHex }) else {
            guard !slotWritten else { finish(.failed); return }
            writeGroupSlot(secretHex: secretHex) { [weak self] ok in
                guard let self, let message = self.store?.message(id: messageID) else { return }
                if ok { sendGroup(message, secretHex: secretHex, slotWritten: true) } else { finish(.failed) }
            }
            return
        }
        client.sendChannelText(message.text, channelIndex: slot.index, timestamp: message.radioTimestamp) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                finish(.sentGroup)
            case .failure(.radio(code: GSecCoreErrorCode.notFound.rawValue)) where !slotWritten:
                writeGroupSlot(secretHex: secretHex) { [weak self] ok in
                    guard let self, let message = self.store?.message(id: messageID) else { return }
                    if ok { sendGroup(message, secretHex: secretHex, slotWritten: true) } else { finish(.failed) }
                }
            case .failure(.timeout), .failure(.disconnected):
                finish(.queued)
            case .failure:
                finish(.failed)
            }
        }
    }

    // MARK: - Receiving

    func received(_ message: GSecCoreContactMessage) {
        guard message.textType == 0 || message.textType == 2, let store else { return } // plain / signed; not CLI data
        let prefix = GSecCoreHex.encode(message.senderPrefix.prefix(GSecCoreLimits.pubKeyPrefixBytes))
        let contact = store.contact(prefix12: prefix, boardKey: client.boardKey)
        let conversation: LoRaConversationID = contact.map { .contact($0.publicKey) } ?? .pending(prefix)
        let nowMs = nowMs
        let record = LoRaMessageRecord(conversationID: conversation.rawValue, isOutgoing: false, senderKey: contact?.publicKey ?? prefix,
                                       text: message.text, radioTimestamp: message.senderTimestamp,
                                       displayMs: LoRaRules.displayMs(senderTimestamp: message.senderTimestamp, nowMs: nowMs),
                                       state: .received, snr: message.snr ?? client.lastSNR, pathLength: Int(message.pathLength),
                                       dedupKey: LoRaRules.dedupKeyDirect(prefix12: prefix, senderTimestamp: message.senderTimestamp,
                                                                          text: message.text))
        if var contact {
            contact.heardAtMs = nowMs
            if let snr = message.snr { contact.lastMessageSNR = snr }
            store.upsertContact(contact)
        }
        guard store.insertMessage(record) else { return } // a copy (§3.4)
        store.touchConversation(conversation.rawValue, lastMessageMs: record.displayMs, unreadIncrement: 1)
        if let contact { makeFavourite(publicKey: contact.publicKey) }
        changed()
        let title = GSecCoreL10n.tr("notification_title", contact?.displayName ?? prefix)
        onIncomingMessage?(GSecCoreIncoming(conversationID: conversation.rawValue, title: title, body: message.text, messageID: record.id))
    }

    func received(_ message: GSecCoreChannelMessage) {
        guard message.textType == 0, let store,
              let slot = client.channels.first(where: { $0.index == Int(message.channelIndex) && !$0.isEmpty }) else { return }
        let secretHex = slot.secretHex
        if store.group(secretHex) == nil {
            store.upsertGroup(LoRaGroupRecord(secretHex: secretHex, name: slot.name,
                                              kind: LoRaGroupKind(GSecCoreChannels.kind(name: slot.name, secret: slot.secret)),
                                              createdMs: nowMs))
        }
        let split = LoRaRules.splitGroupText(message.text)
        let nowMs = nowMs
        let conversation = LoRaConversationID.group(secretHex).rawValue
        let record = LoRaMessageRecord(conversationID: conversation, isOutgoing: false, senderName: split.sender, text: split.text,
                                       radioTimestamp: message.senderTimestamp,
                                       displayMs: LoRaRules.displayMs(senderTimestamp: message.senderTimestamp, nowMs: nowMs),
                                       state: .received, snr: message.snr ?? client.lastSNR, pathLength: Int(message.pathLength),
                                       dedupKey: LoRaRules.dedupKeyGroup(secretHex: secretHex, senderTimestamp: message.senderTimestamp,
                                                                         fullText: message.text))
        guard store.insertMessage(record) else { return }
        store.touchConversation(conversation, lastMessageMs: record.displayMs, unreadIncrement: 1)
        changed()
        let groupName = store.group(secretHex)?.name ?? slot.name
        let title = GSecCoreL10n.tr("notification_group_title", groupName, split.sender ?? "?")
        onIncomingMessage?(GSecCoreIncoming(conversationID: conversation, title: title, body: split.text, messageID: record.id))
    }
}
