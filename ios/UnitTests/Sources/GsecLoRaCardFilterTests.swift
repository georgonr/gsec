//
// GSEC (LORA-PHASE2): the hidden LoRa card is never a room-list preview, an unread dot or a notification.
//

@testable import ElementX
import Foundation
import MatrixRustSDK
import Testing

struct GsecLoRaCardFilterTests {
    @Test
    func recognisesTheCardNotice() {
        #expect(GsecLoRaCardFilter.isCard(.notice(content: NoticeMessageContent(body: "📡 gsec LoRa (gSecCore)", formatted: nil))))
        #expect(!GsecLoRaCardFilter.isCard(.notice(content: NoticeMessageContent(body: "Hello", formatted: nil))))
        #expect(!GsecLoRaCardFilter.isCard(.text(content: TextMessageContent(body: "📡 gsec LoRa (gSecCore)", formatted: nil))))
    }

    @Test
    func keepsTheLastVisiblePreview() {
        let roomID = "!lora-\(UUID().uuidString):geopot.eu"
        #expect(GsecLoRaCardFilter.lastVisiblePreview(roomID: roomID) == nil)
        GsecLoRaCardFilter.remember(.init(message: AttributedString("Hi"), date: Date(timeIntervalSince1970: 10)), roomID: roomID)
        #expect(GsecLoRaCardFilter.lastVisiblePreview(roomID: roomID)?.message == AttributedString("Hi"))
        #expect(GsecLoRaCardFilter.lastVisiblePreview(roomID: roomID)?.date == Date(timeIntervalSince1970: 10))
    }

    @Test
    func anIncomingCardDoesNotCountAsUnread() {
        #expect(GsecLoRaCardFilter.unreadMessagesCount(1, latestIsIncomingCard: true) == 0)
        #expect(GsecLoRaCardFilter.unreadMessagesCount(3, latestIsIncomingCard: true) == 2)
        #expect(GsecLoRaCardFilter.unreadMessagesCount(0, latestIsIncomingCard: true) == 0)
        #expect(GsecLoRaCardFilter.unreadMessagesCount(2, latestIsIncomingCard: false) == 2)
    }
}
