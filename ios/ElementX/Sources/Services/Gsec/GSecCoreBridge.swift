//
// Copyright 2026 gsec
//
// SPDX-License-Identifier: AGPL-3.0-only
//

// GSEC (LORA-CORE, LORA-PHASE2): LoRa over gSecCore (MeshCore companion protocol over Bluetooth LE). All logic,
// storage and screens live in Components/GSecCore (GSecCoreKit + GSecCoreUI, tested with `swift test`); this file only
// connects the session to the Matrix account: encrypted DMs for the hidden LoRa cards (spec §8), sending a card,
// names. LoRa has its own contacts and conversations; nothing of it is shown in the chats (§10).
//
// Storage: per account in Application Support/gseccore/<hash of the user ID>/lora.sqlite (schema v1, file protection
// "complete until first unlock"), including the secrets of private groups; deleted on logout. The phase-1
// state.json is migrated once (renamed to state.json.migrated-v1).
// `bluetooth-central` background mode + state restoration (GSecCoreBLETransport, §11.1).
//

import Foundation
import GsecContacts
import GSecCoreKit
import GSecCoreUI

@MainActor
final class GSecCoreBridge: GSecCoreMatrixBridge {
    static var current: GSecCoreBridge?
    private static var started = false

    let userID: String
    private let clientProxy: ClientProxyProtocol

    private init(clientProxy: ClientProxyProtocol) {
        self.clientProxy = clientProxy
        userID = clientProxy.userID
    }

    /// Called by ChatsTabFlowCoordinator when an account's session UI is built; cheap when unchanged. Starts the LoRa
    /// session once (migration, network monitor, reconnect to the remembered radio).
    static func configure(clientProxy: ClientProxyProtocol) {
        if !started {
            started = true
            GSecCore.session.start()
        }
        if let current, current.clientProxy === clientProxy { return }
        let bridge = GSecCoreBridge(clientProxy: clientProxy)
        current = bridge // the session holds the bridge weakly
        GSecCore.session.configure(bridge: bridge)
    }

    /// Logout: the LoRa state of the account is deleted.
    static func accountRemoved(userID: String) {
        if current?.userID == userID { current = nil }
        GSecCore.session.accountRemoved(userID: userID)
    }

    // MARK: - GSecCoreMatrixBridge

    func cardRooms(limit: Int) async -> [GSecCoreRoomInfo] {
        let candidates = clientProxy.staticRoomSummaryProvider.roomListPublisher.value
            .filter { $0.isJoined && $0.isDirect && !$0.isSpace && $0.activeMembersCount <= 2 }
            .sorted { ($0.lastMessageDate ?? .distantPast) > ($1.lastMessageDate ?? .distantPast) }
            .prefix(limit)
        var rooms: [GSecCoreRoomInfo] = []
        for summary in candidates {
            if let info = await roomInfo(roomID: summary.id) { rooms.append(info) }
        }
        return rooms
    }

    func roomInfo(roomID: String) async -> GSecCoreRoomInfo? {
        guard case .joined(let room) = await clientProxy.roomForIdentifier(roomID) else { return nil }
        let info = room.infoPublisher.value
        let isDirect = info.isDirect && !info.isSpace && info.activeMembersCount <= 2
        let other = info.heroes.map(\.userId).first { $0 != userID }
        return GSecCoreRoomInfo(roomID: roomID, name: info.displayName ?? roomID, isEncrypted: info.isEncrypted,
                                isDirect: isDirect, otherUserID: isDirect ? other : nil)
    }

    func sendMessage(contentJSON: String, roomID: String) async -> Bool {
        guard case .joined(let room) = await clientProxy.roomForIdentifier(roomID),
              let raw = room as? GsecRoomStateAccess else { return false }
        switch await raw.gsecSendMessageEvent(eventType: "m.room.message", contentJSON: contentJSON) {
        case .success: return true
        case .failure: return false
        }
    }

    /// My custom name of the person (GsecContacts), else their name as a DM hero.
    func displayName(userID: String) -> String? {
        if let nickname = GsecNicknameStore.shared.nickname(for: userID), !nickname.isEmpty { return nickname }
        for summary in clientProxy.staticRoomSummaryProvider.roomListPublisher.value where summary.isDirect {
            if let hero = summary.heroes.first(where: { $0.id == userID }), let name = hero.displayName, !name.isEmpty {
                return name
            }
        }
        return nil
    }

    func roomName(roomID: String) -> String? {
        clientProxy.staticRoomSummaryProvider.roomListPublisher.value.first { $0.id == roomID }?.name
    }

    // MARK: - Cards in the timeline (§8)

    /// Cards seen in the live timeline of a room go to the LoRa session, which applies the acceptance rules (encrypted
    /// DM, sender, newest wins). RoomTimelineItemFactory never shows them (nor old channel shares).
    static func observeCards(_ itemProxies: [TimelineItemProxy], roomID: String, ownUserID: String, isEncrypted: Bool, isDirect: Bool) {
        guard isEncrypted, isDirect else { return }
        for itemProxy in itemProxies {
            guard case .event(let eventProxy) = itemProxy,
                  case .msgLike(let messageLikeContent) = eventProxy.content,
                  case .message(let messageContent) = messageLikeContent.kind,
                  case .notice = messageContent.msgType,
                  GSecCoreHiddenEvent.mayBeGSecCore(body: messageContent.body),
                  let card = GSecCoreHiddenEvent.card(eventJSON: eventProxy.debugInfo.originalJSON) else {
                continue
            }
            let milliseconds = max(0, eventProxy.timestamp.timeIntervalSince1970 * 1000)
            let context = GSecCoreEventContext(roomID: roomID, isRoomEncrypted: isEncrypted, isDirectRoom: isDirect,
                                               senderID: eventProxy.sender.id, ownUserID: ownUserID, timestamp: UInt64(milliseconds))
            GSecCore.session.handle(card: card, context: context)
        }
    }
}
