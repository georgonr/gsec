// GSEC (LORA-CORE, LORA-PHASE2): texts — exactly the spec's English texts (lora-faza2-spec §12), English plurals, and no
// Meshtastic left (except the one-time migration notice). gSec is English only.
import Foundation
@testable import GSecCoreKit
import Testing

@Suite struct L10nTests {
    static let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let repo = package.deletingLastPathComponent().deletingLastPathComponent()

    func strings(_ language: String) throws -> [String: String] {
        let url = Self.package.appendingPathComponent("Sources/GSecCoreKit/Resources/\(language).lproj/Localizable.strings")
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    /// Spec §12, generated from its tables (placeholders `%@` / `%d` are `%1$@`, `%2$@` here; plurals are
    /// `<key>_one/_other`). Deviations (iOS): heard_date without the note column; profile_route_hops_expl_one
    /// "passes" (grammar).
    static let spec: [String: String] = [
        "title": "LoRa",
        "seg_conversations": "Conversations",
        "seg_contacts": "Contacts",
        "seg_groups": "Groups",
        "seg_network": "Network",
        "chip_connected": "%1$@ · connected",
        "chip_connecting": "%1$@ · connecting…",
        "chip_disconnected": "%1$@ · disconnected",
        "chip_bt_off": "Bluetooth is off",
        "chip_pairing_failed": "Pairing failed",
        "board_full_banner": "The device is full – remove old contacts",
        "board_full_action": "Show old contacts",
        "empty_title": "Messages without the internet",
        "empty_body": "With a LoRa device you can message people nearby even where there is no signal or Wi-Fi. LoRa has its own contacts and conversations, separate from Chats.",
        "empty_connect": "Connect a LoRa device",
        "empty_hint": "Boards with MeshCore firmware are supported (e.g. Heltec, LilyGO).",
        "conversations_empty": "No conversations yet. Message someone from Contacts or tap +.",
        "you_prefix": "You: %1$@",
        "last_unconfirmed": "unconfirmed",
        "last_waiting": "waiting for the device",
        "new_conversation": "New conversation",
        "contacts_search": "Search LoRa contacts",
        "contacts_in_range": "In range",
        "contacts_out_of_range_row": "Out of range (not heard for more than 24 h) · %1$@",
        "contacts_empty": "People with a LoRa device appear here when your device hears them. You can also add them with +.",
        "out_of_range_title": "Out of range",
        "cleanup_hint": "Contacts not heard for more than 30 days and without a conversation can be removed from the device (it has limited memory).",
        "cleanup_action": "Remove from the device (%1$@)",
        "heard_now": "just now",
        "heard_min": "%1$@ min ago",
        "heard_hours": "%1$@ h ago",
        "heard_days_one": "%1$@ day ago (%2$@)",
        "heard_days_other": "%1$@ days ago (%2$@)",
        "heard_date": "%1$@",
        "heard_never": "not heard yet",
        "route_direct": "direct",
        "route_hops_one": "via %1$@ repeater",
        "route_hops_other": "via %1$@ repeaters",
        "route_unknown": "route is found with the first message",
        "network_intro": "Repeaters, room servers and sensors your device has heard. They aren't people – they serve the network and pass messages on.",
        "network_last_hour": "Heard in the last hour · %1$@",
        "network_last_day": "In the last 24 h · %1$@",
        "network_older": "Older (more than 24 h) · %1$@",
        "network_empty": "None yet. They appear when your device hears a repeater or another node.",
        "type_repeater": "Repeater",
        "type_room": "Room server",
        "type_sensor": "Sensor",
        "in_direct_range": "directly in range",
        "time_at": "at %1$@",
        "conv_subtitle": "📡 LoRa · %1$@",
        "conv_banner": "📡 LoRa only – no internet",
        "state_queued": "Waiting for the LoRa device",
        "state_sending": "Sending…",
        "state_awaiting": "Sent, waiting for confirmation (attempt %1$@)…",
        "state_delivered": "Delivered ✓✓",
        "state_delivered_in": "Delivered in %1$@ s ✓✓",
        "state_unconfirmed": "Unconfirmed – probably out of range",
        "state_failed_full": "Not sent – the device is full",
        "state_group_sent": "Sent",
        "retry": "Retry",
        "composer_placeholder": "LoRa message",
        "chars_left_one": "%1$@ character left",
        "chars_left_other": "%1$@ characters left",
        "shorten_by_one": "Shorten the message by %1$@ character",
        "shorten_by_other": "Shorten the message by %1$@ characters",
        "send": "Send",
        "profile_subtitle": "📡 LoRa contact · %1$@",
        "profile_write_lora": "Message via LoRa",
        "profile_write_internet": "Message via the internet",
        "profile_share_qr": "Share (QR)",
        "profile_rename": "Rename",
        "profile_section_range": "Range",
        "profile_last_heard": "Last heard",
        "profile_route": "Route",
        "profile_route_direct_expl": "Messages go directly, without repeaters.",
        "profile_route_hops_expl_one": "%1$@ repeater passes the message on.",
        "profile_route_hops_expl_other": "%1$@ repeaters pass the message on.",
        "profile_route_unknown_expl": "The first message is sent across the whole network; the reply brings back the route.",
        "profile_signal": "Signal of the last message",
        "profile_signal_value": "SNR %1$@ dB",
        "profile_find_route": "Find the route again",
        "profile_route_found": "Route found: %1$@",
        "profile_route_not_found": "Couldn't find the route. It will be found with the next message.",
        "profile_gsec_account": "gSec account",
        "profile_keys_exchanged": "LoRa keys were exchanged via gSec automatically.",
        "profile_separate_footer": "LoRa and internet conversations are separate.",
        "profile_remove": "Remove LoRa contact",
        "profile_remove_confirm": "Remove %1$@ from LoRa contacts? The conversation stays.",
        "remove": "Remove",
        "cancel": "Cancel",
        "groups_private": "Private",
        "groups_public": "Public",
        "groups_public_caption": "Anyone in range can read",
        "groups_hashtag_caption": "Anyone who knows the name can read",
        "groups_empty": "You're not in any group yet. Add one with +.",
        "group_create_private": "Create a private group",
        "group_add_qr": "Add a group from a QR code",
        "group_join_public": "Join the Public group",
        "group_join_hashtag": "Join a #group…",
        "group_name": "Group name",
        "group_hashtag_placeholder": "#name",
        "group_share": "Share group (QR)",
        "group_copy_link": "Copy link",
        "group_remove": "Remove group",
        "group_remove_confirm": "Remove the group %1$@ from the device? Messages stay in gSec.",
        "group_no_slot": "The device has no free slot for another group (at most %1$@).",
        "group_public_warning_title": "Public group",
        "group_public_warning_body": "Anyone can read the messages in this group. Don't send anything private here.",
        "got_it": "Got it",
        "group_subtitle_private": "🔒 Private group",
        "group_subtitle_public": "# Public – anyone in range can read",
        "group_subtitle_hashtag": "# Public – anyone who knows the name can read",
        "add_title": "Add a LoRa contact",
        "add_scan_qr": "Scan a QR code",
        "add_from_gsec": "Choose from gSec contacts",
        "add_manual": "Enter manually (public key)",
        "add_gsec_footer": "Contact from gSec: keys are exchanged over the internet, then you can message over LoRa even without it.",
        "add_gsec_pending": "Keys are exchanged once %1$@ has a LoRa device connected and opens gSec.",
        "add_heard_nearby": "Heard nearby · not in your contacts",
        "add": "Add",
        "add_my_contact": "My contact",
        "add_share_mine": "Share my LoRa contact (QR)",
        "add_announce": "Announce myself to nearby devices",
        "add_announce_footer": "The announcement sends your name and key so others can add you.",
        "add_announce_done": "Announcement sent",
        "add_announce_too_soon": "An announcement was sent a moment ago.",
        "public_key": "Public key",
        "public_key_placeholder": "64 hexadecimal characters",
        "contact_name_optional": "Name (optional)",
        "invalid_public_key": "The public key must be 64 hexadecimal characters.",
        "contact_failed": "The contact could not be added.",
        "qr_invalid": "This QR code is not a LoRa contact or group.",
        "qr_infrastructure": "This is a repeater, room server or sensor – you'll find it under Network.",
        "copy": "Copy",
        "device_title": "LoRa device",
        "device_connected_bt": "Connected via Bluetooth",
        "device_connecting": "Connecting…",
        "device_disconnected": "Disconnected",
        "device_section_status": "Status",
        "device_battery": "Battery",
        "device_radio_reception": "Radio reception",
        "device_background": "In the background",
        "device_background_value": "yes",
        "device_background_sub": "Messages arrive even when the phone is locked.",
        "device_background_footer_ios": "If you close gSec by swiping it up in the app switcher, messages are downloaded only when you open it again – the device keeps them.",
        "device_background_footer_android": "gSec keeps the connection to the LoRa device in the background. You can see it in the ongoing notification.",
        "device_details": "Details",
        "device_radio": "Radio",
        "device_firmware": "Firmware",
        "device_voltage": "Voltage",
        "device_contacts_capacity": "Contacts on the device: %1$@ of %2$@",
        "device_groups_capacity": "Groups on the device: %1$@ of %2$@",
        "device_my_name": "My name in the LoRa network",
        "device_choose_other": "Choose another device",
        "device_disconnect": "Disconnect",
        "device_forget": "Forget device",
        "device_pairing_failed": "Pairing failed – search for the device and enter the PIN again.",
        "service_channel": "LoRa connection",
        "service_connected": "📡 LoRa · %1$@ connected",
        "service_connecting": "📡 LoRa · %1$@ connecting…",
        "messages_channel": "LoRa messages",
        "notification_title": "📡 LoRa: %1$@",
        "notification_group_title": "📡 %1$@: %2$@",
    ]

    @Test func specTextsAreExact() throws {
        let en = try strings("en")
        #expect(Self.spec.count > 150)
        for (key, value) in Self.spec {
            #expect(en[key] == value, "en \(key)")
        }
    }

    @Test func onlyEnglishIsShipped() {
        let resources = Self.package.appendingPathComponent("Sources/GSecCoreKit/Resources")
        let languages = (try? FileManager.default.contentsOfDirectory(atPath: resources.path)) ?? []
        #expect(languages.filter { $0.hasSuffix(".lproj") } == ["en.lproj"])
    }

    @Test func englishPlurals() {
        #expect(GSecCoreL10n.pluralCategory(1) == "one")
        #expect(GSecCoreL10n.pluralCategory(0) == "other")
        #expect(GSecCoreL10n.pluralCategory(3) == "other")
    }

    @Test func meshtasticOnlyInTheMigrationNotice() throws {
        for (key, value) in try strings("en") where key != "migration_body" {
            #expect(!value.localizedCaseInsensitiveContains("meshtastic"), "en \(key)")
        }
        let infoPlists = ["en", "en-US"].map { Self.repo.appendingPathComponent("ElementX/Resources/Localizations/\($0).lproj/InfoPlist.strings") }
        for url in infoPlists {
            let text = try String(contentsOf: url, encoding: .utf8)
            #expect(!text.localizedCaseInsensitiveContains("meshtastic"), "\(url.lastPathComponent)")
        }
    }

    @Test func bluetoothUsageTextIsTheSpecText() throws {
        let en = try String(contentsOf: Self.repo.appendingPathComponent("ElementX/Resources/Localizations/en.lproj/InfoPlist.strings"), encoding: .utf8)
        let enUS = try String(contentsOf: Self.repo.appendingPathComponent("ElementX/Resources/Localizations/en-US.lproj/InfoPlist.strings"), encoding: .utf8)
        let enText = #""NSBluetoothAlwaysUsageDescription" = "gSec connects to your LoRa device over Bluetooth so LoRa messages arrive without the internet, even when gSec is in the background.";"#
        #expect(en.contains(enText))
        #expect(enUS.contains(enText))
        let plist = try String(contentsOf: Self.repo.appendingPathComponent("ElementX/SupportingFiles/Info.plist"), encoding: .utf8)
        #expect(plist.contains("<string>bluetooth-central</string>"))
    }

    @Test func formattedTexts() {
        #expect(GSecCoreL10n.tr("notification_title", "Jana") == GSecCoreL10n.tr("notification_title", "Jana"))
        #expect(GSecCoreL10n.tr("notification_title", "Jana").hasSuffix(": Jana"))
        #expect(GSecCoreL10n.tr("notification_group_title", "Family", "Jana").contains("Family"))
        #expect(GSecCoreDisplay.signal(rssi: -87, snr: 6.5) == "-87 dBm / 6.5 dB")
    }
}
