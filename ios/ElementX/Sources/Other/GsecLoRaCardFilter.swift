//
// GSEC (LORA-PHASE2): the hidden LoRa key-exchange card (`eu.geopot.gsec.meshcore_card`, an m.notice whose body starts
// with „📡 gsec LoRa“, spec §8) never shows up outside the timeline either: not as the room-list preview, not as an
// unread dot and never as a notification. The room list and the NSE only see the msgtype and the body, so the check
// is the same one `GSecCoreHiddenEvent.mayBeGSecCore(body:)` makes first (a person can't send an m.notice from gsec).
// Android: the same rule (lora-faza2-spec, “Shared additions”).
//

import Foundation
import MatrixRustSDK
import Synchronization

nonisolated enum GsecLoRaCardFilter {
    /// Kept equal to `GSecCoreHiddenEvent.mayBeGSecCore` (the NSE does not link GSecCoreKit).
    static let bodyPrefix = "📡 gsec LoRa"

    static func isCard(noticeBody body: String) -> Bool {
        body.hasPrefix(bodyPrefix)
    }

    static func isCard(_ messageType: MessageType) -> Bool {
        if case .notice(let content) = messageType { return isCard(noticeBody: content.body) }
        return false
    }

    static func isCard(_ content: TimelineItemContent) -> Bool {
        guard case .msgLike(let messageLike) = content, case .message(let message) = messageLike.kind else { return false }
        return isCard(message.msgType)
    }

    // MARK: Room-list preview

    /// The last preview of each room that was not a card, so a card that became the latest event leaves the previous
    /// message in the list (only what this process saw; otherwise the preview stays empty).
    struct Preview: Sendable {
        var message: AttributedString?
        var date: Date?
    }

    private static let previews = Mutex<[String: Preview]>([:])

    static func remember(_ preview: Preview, roomID: String) {
        previews.withLock { $0[roomID] = preview }
    }

    static func lastVisiblePreview(roomID: String) -> Preview? {
        previews.withLock { $0[roomID] }
    }

    /// A card counted as an unread message must not light the unread dot: one card is taken off the count.
    static func unreadMessagesCount(_ count: UInt, latestIsIncomingCard: Bool) -> UInt {
        latestIsIncomingCard && count > 0 ? count - 1 : count
    }
}
