// GSEC (LORA-CORE, LORA-PHASE2): the app's one LoRa session (one board for the phone) and the local notification of a
// received LoRa message (spec §11): title “📡 LoRa: <name>” (group “📡 <group>: <name>”), userInfo
// `lora_conversation` = the conversation id; a tap opens the LoRa tab and that conversation (the app routes it).
import Foundation
import GSecCoreKit
#if canImport(UIKit)
import UIKit
import UserNotifications
#endif

@MainActor
public enum GSecCore {
    /// userInfo key of a LoRa notification.
    public static let conversationUserInfoKey = "lora_conversation"

    public static let session: GSecCoreSession = {
        let session = GSecCoreSession(transport: GSecCoreBLETransport.shared)
        session.onIncomingMessage = { GSecCore.notify($0) }
        GSecCoreBLETransport.shared.onWake = { [weak session] in session?.wake() }
        return session
    }()

    /// Opens a conversation in the LoRa tab (the app selects the tab first).
    public static func openConversation(_ id: String) {
        LoRaNavigator.shared.open(conversationID: id)
    }

    private static func notify(_ incoming: GSecCoreIncoming) {
        #if canImport(UIKit)
        // In the foreground the conversation list shows it (no banner over the open app).
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = incoming.title
        content.body = incoming.body
        content.sound = .default
        content.threadIdentifier = "gsec-lora-" + incoming.conversationID
        content.userInfo = [conversationUserInfoKey: incoming.conversationID]
        let request = UNNotificationRequest(identifier: "gsec-lora-" + incoming.messageID, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
        #endif
    }
}
