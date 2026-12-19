// GSEC (LORA-PHASE2): “Groups” (MeshCore channels, spec §6) — private (random key), Public and #hashtag; the board's
// slots are mirrored in `board_slot`. Sharing is only by QR / `meshcore://channel/add` (no Matrix event any more).
import Foundation

public enum GSecCoreGroupResult: Equatable, Sendable {
    case added(secretHex: String)
    case invalidName
    /// The board has no free slot (at most N).
    case noSlot(max: Int)
}

@MainActor
extension GSecCoreSession {
    /// GET_CHANNEL of all slots (§1.4 step 9): the mirror, a `grp` row for each group on the board, old slot
    /// conversations of the migration move to their group.
    func channelsLoaded(_ slots: [GSecCoreChannelSlot]) {
        guard let store, let boardKey = client.boardKey else { return }
        let nowMs = nowMs
        let removals = Set(store.metaList(LoRaStore.MetaKey.pendingGroupRemovals))
        var mirror: [Int: String] = [:]
        // A group removed while disconnected is not mirrored again; `applyPendingGroupRemovals` empties its slot.
        for slot in slots where !slot.isEmpty && !removals.contains(slot.secretHex) {
            mirror[slot.index] = slot.secretHex
            if store.group(slot.secretHex) == nil {
                store.upsertGroup(LoRaGroupRecord(secretHex: slot.secretHex, name: slot.name,
                                                  kind: LoRaGroupKind(GSecCoreChannels.kind(name: slot.name, secret: slot.secret)),
                                                  createdMs: nowMs))
            }
        }
        store.replaceBoardSlots(boardKey: boardKey, mirror)
        for conversation in store.allConversations() {
            guard case .pending(let rest) = conversation.conversationID, rest.hasPrefix("slot"),
                  let index = Int(rest.dropFirst(4)), let secret = mirror[index] else { continue }
            store.moveConversation(from: conversation.id, to: LoRaConversationID.group(secret).rawValue)
        }
        changed()
    }

    /// Writes a group into its slot on the board: the slot with the same key, else the first empty one.
    func writeGroupSlot(secretHex: String, completion: @escaping (Bool) -> Void) {
        guard client.state == .ready, let store, let boardKey = client.boardKey, let secret = GSecCoreHex.decode(secretHex),
              let group = store.group(secretHex) else { completion(false); return }
        switch GSecCoreChannels.slot(for: secret, in: client.channels) {
        case .some((let index, true)):
            store.setBoardSlot(boardKey: boardKey, slot: index, secretHex: secretHex)
            completion(true)
        case .some((let index, false)):
            client.setChannel(index: index, name: group.name, secret: secret) { [weak self] ok in
                guard let self else { return }
                if ok {
                    self.store?.setBoardSlot(boardKey: boardKey, slot: index, secretHex: secretHex)
                    changed()
                }
                completion(ok)
            }
        case .none:
            completion(false)
        }
    }

    func writePendingGroups() {
        guard let store else { return }
        for secretHex in store.metaList(LoRaStore.MetaKey.pendingGroups) {
            writeGroupSlot(secretHex: secretHex) { [weak self] ok in
                guard let self, ok, let store = self.store else { return }
                store.setMetaList(LoRaStore.MetaKey.pendingGroups,
                                  store.metaList(LoRaStore.MetaKey.pendingGroups).filter { $0 != secretHex })
            }
        }
    }

    /// Groups removed without a board (or whose SET_CHANNEL failed): their slot is emptied on the next ready board,
    /// so the group does not come back. A removal is done once no slot of the board holds that key.
    func applyPendingGroupRemovals() {
        guard let store, client.state == .ready else { return }
        for secretHex in store.metaList(LoRaStore.MetaKey.pendingGroupRemovals) {
            guard let slot = client.channels.first(where: { !$0.isEmpty && $0.secretHex == secretHex }) else {
                dropPendingRemoval(secretHex)
                continue
            }
            client.setChannel(index: slot.index, name: "", secret: Data(count: GSecCoreLimits.channelSecretBytes)) { [weak self] ok in
                guard let self, ok else { return }
                self.dropPendingRemoval(secretHex)
                self.changed()
            }
        }
    }

    private func dropPendingRemoval(_ secretHex: String) {
        guard let store else { return }
        store.setMetaList(LoRaStore.MetaKey.pendingGroupRemovals,
                          store.metaList(LoRaStore.MetaKey.pendingGroupRemovals).filter { $0 != secretHex })
    }

    /// “Create private group”: 16 random bytes.
    public func createPrivateGroup(name: String) -> GSecCoreGroupResult {
        let trimmed = GSecCoreText.truncateUTF8(name.trimmingCharacters(in: .whitespacesAndNewlines), maxBytes: GSecCoreLimits.maxNameBytes)
        guard !trimmed.isEmpty, let secret = GSecCoreChannels.randomSecret() else { return .invalidName }
        return addGroup(name: trimmed, secretHex: GSecCoreHex.encode(secret), kind: .private)
    }

    /// “Join the public group Public”.
    public func joinPublicGroup() -> GSecCoreGroupResult {
        addGroup(name: GSecCoreChannels.publicName, secretHex: GSecCoreChannels.publicSecretHex, kind: .public)
    }

    /// “Join #group…” (the name in lowercase with the '#').
    public func joinHashtagGroup(_ input: String) -> GSecCoreGroupResult {
        guard let name = GSecCoreChannels.hashtagName(input) else { return .invalidName }
        return addGroup(name: name, secretHex: GSecCoreHex.encode(GSecCoreChannels.hashtagSecret(name)), kind: .hashtag)
    }

    /// A group from a QR code / `meshcore://channel/add` link.
    public func addGroup(name: String, secretHex: String) -> GSecCoreGroupResult {
        let hex = secretHex.lowercased()
        guard let secret = GSecCoreHex.decode(hex), secret.count == GSecCoreLimits.channelSecretBytes else { return .invalidName }
        let trimmed = GSecCoreText.truncateUTF8(name.trimmingCharacters(in: .whitespacesAndNewlines), maxBytes: GSecCoreLimits.maxNameBytes)
        return addGroup(name: trimmed.isEmpty ? "?" : trimmed, secretHex: hex,
                        kind: LoRaGroupKind(GSecCoreChannels.kind(name: trimmed, secret: secret)))
    }

    private func addGroup(name: String, secretHex: String, kind: LoRaGroupKind) -> GSecCoreGroupResult {
        guard let store else { return .invalidName }
        if client.state == .ready, let secret = GSecCoreHex.decode(secretHex),
           GSecCoreChannels.slot(for: secret, in: client.channels) == nil {
            return .noSlot(max: client.maxChannels)
        }
        var group = store.group(secretHex) ?? LoRaGroupRecord(secretHex: secretHex, name: name, kind: kind, createdMs: nowMs)
        group.name = name
        store.upsertGroup(group)
        dropPendingRemoval(secretHex)
        var pending = store.metaList(LoRaStore.MetaKey.pendingGroups)
        if !pending.contains(secretHex) { pending.append(secretHex) }
        store.setMetaList(LoRaStore.MetaKey.pendingGroups, pending)
        store.ensureConversation(LoRaConversationID.group(secretHex).rawValue)
        changed()
        if client.state == .ready { writePendingGroups() }
        return .added(secretHex: secretHex)
    }

    /// “Remove group”: the slot is emptied now or, without a board, on the next connection (pending removal); the group and its messages stay in the database (not listed).
    public func removeGroup(secretHex: String) {
        guard let store else { return }
        store.setMetaList(LoRaStore.MetaKey.pendingGroups, store.metaList(LoRaStore.MetaKey.pendingGroups).filter { $0 != secretHex })
        store.deleteBoardSlots(secretHex: secretHex)
        var removals = store.metaList(LoRaStore.MetaKey.pendingGroupRemovals)
        if !removals.contains(secretHex) { removals.append(secretHex) }
        store.setMetaList(LoRaStore.MetaKey.pendingGroupRemovals, removals)
        applyPendingGroupRemovals()
        changed()
    }

    /// “Got it” in the public group warning.
    public func acknowledgePublicWarning(secretHex: String) {
        guard let store, var group = store.group(secretHex) else { return }
        group.publicAck = true
        store.upsertGroup(group)
        changed()
    }

    /// Groups listed in “Groups”: on a board (mirror) or waiting to be written.
    public func activeGroups() -> [LoRaGroupRecord] {
        guard let store else { return [] }
        let pending = Set(store.metaList(LoRaStore.MetaKey.pendingGroups))
        return store.allGroups().filter { pending.contains($0.secretHex) || store.hasAnyBoardSlot(secretHex: $0.secretHex) }
    }
}
