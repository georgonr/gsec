// GSEC (LORA-UI, LORA-PHASE2): renders every LoRa screen of phase 2 (mockups 01–09, spec §12) in light and dark, English,
// with realistic data, to PNG files for review — no reference comparison. Run on the iOS simulator (ios-unit /
// ios-verify); writes to $GSEC_SNAPSHOT_DIR (TEST_RUNNER_GSEC_SNAPSHOT_DIR from xcodebuild), otherwise
// NSTemporaryDirectory()/lora-ui. Files: lora-<nn>-<name>-light.png / -dark.png.
#if os(iOS)
import GSecCoreKit
import GSecCoreUI
import SnapshotTesting
import SwiftUI
import UIKit
import XCTest

@MainActor
final class LoRaScreenSnapshotTests: XCTestCase {
    nonisolated override class func setUp() {
        super.setUp()
        // English screens (gSec is English only).
        UserDefaults.standard.set(["en"], forKey: "AppleLanguages")
    }

    // MARK: Data (as in the mockups)

    static let device = "Geo Blue"
    static var chip: LoRaChipState { LoRaChipState(deviceName: device, phase: .connected) }
    static let janaKey = String(repeating: "a1", count: 32)

    static var conversations: [LoRaConversationRowState] {
        [
            LoRaConversationRowState(id: "c:1", title: "Jana", preview: "At the cabin, no signal here", time: "14:32", unread: 2),
            LoRaConversationRowState(id: "c:2", title: "Peter Cook", preview: GSecCoreL10n.tr("you_prefix", "Be there in 20 minutes"), status: .delivered,
                                     time: "12:05"),
            LoRaConversationRowState(id: "c:3", title: "Mom", preview: GSecCoreL10n.tr("you_prefix", "Text me when you arrive"), status: .unconfirmed,
                                     time: GSecCoreL10n.tr("yesterday")),
            LoRaConversationRowState(id: "c:4", title: "Mountain Rescue", preview: "Weather turns bad after 4 pm", time: "Dec 8")
        ]
    }

    static var contacts: [LoRaContactRowState] {
        [
            LoRaContactRowState(id: "k1", title: "Jana", heard: GSecCoreL10n.tr("heard_min", 3), route: GSecCoreL10n.tr("route_direct"), isDirect: true),
            LoRaContactRowState(id: "k2", title: "Peter Cook", heard: GSecCoreL10n.tr("heard_min", 18), route: GSecCoreL10n.plural("route_hops", 2)),
            LoRaContactRowState(id: "k3", title: "Susie", heard: GSecCoreL10n.tr("heard_hours", 5), route: GSecCoreL10n.plural("route_hops", 1)),
            LoRaContactRowState(id: "k4", title: "Mark", heard: GSecCoreL10n.tr("heard_hours", 9), route: GSecCoreL10n.tr("route_unknown"))
        ]
    }

    static var outOfRange: [LoRaContactRowState] {
        [
            LoRaContactRowState(id: "o1", title: "Mom", heard: GSecCoreL10n.plural("heard_days", 2, "Dec 8"),
                                route: GSecCoreL10n.plural("route_hops", 3)),
            LoRaContactRowState(id: "o2", title: "Ivan from Base Camp", heard: GSecCoreL10n.tr("heard_date", "Nov 28"), route: GSecCoreL10n.tr("route_unknown")),
            LoRaContactRowState(id: "o3", title: "Lucia", heard: GSecCoreL10n.tr("heard_date", "Oct 2"), route: GSecCoreL10n.tr("route_direct"), isDirect: true)
        ]
    }

    static var groups: (private: [LoRaConversationRowState], public: [LoRaConversationRowState]) {
        ([
            LoRaConversationRowState(id: "g:1", title: "Family", avatar: .privateGroup, preview: "Mom: Dinner at seven", time: "15:10",
                                     unread: 3),
            LoRaConversationRowState(id: "g:2", title: "Ski Cabin", avatar: .privateGroup, preview: GSecCoreL10n.tr("you_prefix", "Key is under the mat"),
                                     time: GSecCoreL10n.tr("yesterday"))
        ], [
            LoRaConversationRowState(id: "g:3", title: "Public", avatar: .publicGroup, preview: "John: Test from Bratislava", time: "13:47",
                                     caption: GSecCoreL10n.tr("groups_public_caption")),
            LoRaConversationRowState(id: "g:4", title: "#hiking", avatar: .publicGroup, preview: "Ivan: Windy up on the ridge", time: "Dec 10",
                                     unread: 5, caption: GSecCoreL10n.tr("groups_hashtag_caption"))
        ])
    }

    static var network: (hour: [LoRaNetworkRowState], day: [LoRaNetworkRowState]) {
        ([
            LoRaNetworkRowState(id: "n1", title: "Hilltop RPT", avatar: .repeater,
                                detail: GSecCoreL10n.tr("type_repeater") + " · " + GSecCoreL10n.tr("signal_strong") + " · " + GSecCoreL10n.tr("in_direct_range"), bars: 3,
                                time: GSecCoreL10n.tr("heard_min", 4)),
            LoRaNetworkRowState(id: "n2", title: "Bratislava Room", avatar: .roomServer,
                                detail: GSecCoreL10n.tr("type_room") + " · " + GSecCoreL10n.plural("route_hops", 2), time: GSecCoreL10n.tr("heard_min", 12)),
            LoRaNetworkRowState(id: "n3", title: "Weather Station", avatar: .sensor,
                                detail: GSecCoreL10n.tr("type_sensor") + " · " + GSecCoreL10n.tr("signal_weak") + " · " + GSecCoreL10n.tr("in_direct_range"), bars: 1,
                                time: GSecCoreL10n.tr("heard_min", 40))
        ], [
            LoRaNetworkRowState(id: "n4", title: "Castle RPT", avatar: .repeater,
                                detail: GSecCoreL10n.tr("type_repeater") + " · " + GSecCoreL10n.plural("route_hops", 1), time: GSecCoreL10n.tr("time_at", "10:14"))
        ])
    }

    static var home: LoRaHomeState {
        LoRaHomeState(chip: chip, conversations: conversations, contactsInRange: contacts, outOfRangeCount: 3,
                      privateGroups: groups.private, publicGroups: groups.public, networkLastHour: network.hour,
                      networkLastDay: network.day, networkOlderCount: 7)
    }

    // MARK: Screens

    func test01Conversations() throws {
        try render("lora-01-conversations") { Home(state: Self.home, segment: .conversations) }
    }

    func test02Contacts() throws {
        try render("lora-02-contacts") { Home(state: Self.home, segment: .contacts) }
    }

    func test02bOutOfRange() throws {
        let state = LoRaOutOfRangeState(rows: Self.outOfRange, cleanupKeys: ["o2", "o3"])
        try render("lora-02b-out-of-range") { Pushed(title: GSecCoreL10n.tr("out_of_range_title"), inline: false) { LoRaOutOfRangeContent(state: state) } }
    }

    func test03Network() throws {
        try render("lora-03-network") { Home(state: Self.home, segment: .network) }
    }

    func test04Conversation() throws {
        let bubbles = [
            LoRaBubbleState(id: "1", text: "Hi, are you at the cabin yet?", isOutgoing: false, time: "14:05", dayHeader: GSecCoreL10n.tr("today")),
            LoRaBubbleState(id: "2", text: "Yes, we just arrived. No signal here, writing over LoRa.", isOutgoing: true, time: "14:12",
                            status: GSecCoreL10n.tr("state_delivered_in", 4)),
            LoRaBubbleState(id: "3", text: "Great! We head up the mountain tomorrow morning, want to join?", isOutgoing: false, time: "14:20"),
            LoRaBubbleState(id: "4", text: "Sure, at eight by the cable car.", isOutgoing: true, time: "14:28", status: GSecCoreL10n.tr("state_delivered")),
            LoRaBubbleState(id: "5", text: "At the cabin, no signal here", isOutgoing: false, time: "14:32"),
            LoRaBubbleState(id: "6", text: "Bring a headlamp 🔦", isOutgoing: true, time: "14:33", status: GSecCoreL10n.tr("state_awaiting", 2))
        ]
        let state = LoRaConversationScreenState(id: "c:" + Self.janaKey, title: "Jana", avatar: .person,
                                                subtitle: GSecCoreL10n.tr("conv_subtitle", GSecCoreL10n.tr("heard_min", 3) + " · " + GSecCoreL10n.tr("route_direct")),
                                                bubbles: bubbles, limit: 160, contactKey: Self.janaKey)
        try render("lora-04-conversation") {
            Pushed(title: "Jana") { LoRaConversationContent(state: state, text: .constant("")) }
        }
    }

    func test05Profile() throws {
        let state = LoRaProfileState(publicKey: Self.janaKey, title: "Jana", subtitle: GSecCoreL10n.tr("profile_subtitle", GSecCoreL10n.tr("heard_min", 3)),
                                     lastHeard: GSecCoreL10n.tr("today_at", "14:29"), route: GSecCoreL10n.tr("route_direct"),
                                     routeExplanation: GSecCoreL10n.tr("profile_route_direct_expl"),
                                     signal: (GSecCoreL10n.tr("profile_signal_value", "6.5"), GSecCoreL10n.tr("snr_strong"), 3), gsecUser: "@jana")
        try render("lora-05-profile") { Pushed(title: "") { LoRaProfileContent(state: state) } }
    }

    func test06Empty() throws {
        try render("lora-06-no-device") { Home(state: LoRaHomeState(chip: nil, isEmpty: true), segment: .conversations) }
    }

    func test07Device() throws {
        let state = LoRaDeviceState(name: Self.device, phase: .connected, battery: "82%", reception: (GSecCoreL10n.tr("reception_good"), 3),
                                    myName: "John", radio: "869.618 MHz · BW 62.5 kHz · SF 7 · CR 5", firmware: "v1.19.0-gseccore.1 (10 Dec 2026)",
                                    voltage: "4.04 V", contactsCapacity: GSecCoreL10n.tr("device_contacts_capacity", 23, 350),
                                    groupsCapacity: GSecCoreL10n.tr("device_groups_capacity", 3, 8))
        try render("lora-07-device") { Pushed(title: GSecCoreL10n.tr("device_title")) { LoRaDeviceContent(state: state) } }
    }

    func test07bDeviceDetails() throws {
        let state = LoRaDeviceState(name: Self.device, phase: .connected, battery: "82%", myName: "John",
                                    radio: "869.618 MHz · BW 62.5 kHz · SF 7 · CR 5", firmware: "v1.19.0-gseccore.1 (10 Dec 2026)",
                                    voltage: "4.04 V", contactsCapacity: GSecCoreL10n.tr("device_contacts_capacity", 23, 350),
                                    groupsCapacity: GSecCoreL10n.tr("device_groups_capacity", 3, 8))
        try render("lora-07b-device-details") { Pushed(title: GSecCoreL10n.tr("device_details")) { LoRaDeviceDetailsContent(state: state) } }
    }

    func test08Groups() throws {
        try render("lora-08-groups") { Home(state: Self.home, segment: .groups) }
    }

    func test09Add() throws {
        let heard = [
            LoRaContactRowState(id: "h1", title: "Thomas", heard: GSecCoreL10n.tr("heard_min", 2), route: GSecCoreL10n.tr("route_direct"), isDirect: true),
            LoRaContactRowState(id: "h2", title: "Hiker 42", heard: GSecCoreL10n.tr("heard_min", 25), route: GSecCoreL10n.plural("route_hops", 2))
        ]
        let state = LoRaAddState(heardNearby: heard, ownContactLink: LoRaQR.contactLink(name: "John", publicKeyHex: Self.janaKey),
                                 isReady: true)
        try render("lora-09-add-contact") { Pushed(title: GSecCoreL10n.tr("add_title")) { LoRaAddContent(state: state) } }
    }

    func test09bQR() throws {
        try render("lora-09b-my-qr") {
            Pushed(title: GSecCoreL10n.tr("add_my_contact")) {
                LoRaQRContent(title: "John", link: LoRaQR.contactLink(name: "John", publicKeyHex: Self.janaKey))
            }
        }
    }

    // MARK: Rendering

    private func render<Content: View>(_ name: String, @ViewBuilder _ content: () -> Content) throws {
        let directory = Self.outputDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (style, suffix) in [(UIUserInterfaceStyle.light, "light"), (.dark, "dark")] {
            let controller = UIHostingController(rootView: content()
                .tint(LoRaTheme.accent)
                .environment(\.locale, Locale(identifier: "en_US")))
            let config = ViewImageConfig(safeArea: UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0),
                                         size: CGSize(width: 393, height: 852),
                                         traits: UITraitCollection(displayScale: 3))
            let strategy = Snapshotting<UIViewController, UIImage>.image(on: config,
                                                                          traits: UITraitCollection(userInterfaceStyle: style))
            let image = try snapshot(controller, with: strategy)
            let data = try XCTUnwrap(image.pngData(), "\(name)-\(suffix): no PNG")
            XCTAssertGreaterThan(image.size.width, 0, "\(name)-\(suffix): empty image")
            XCTAssertGreaterThan(data.count, 1000, "\(name)-\(suffix): empty image")
            try data.write(to: directory.appendingPathComponent("\(name)-\(suffix).png"))
        }
    }

    private func snapshot(_ controller: UIViewController, with strategy: Snapshotting<UIViewController, UIImage>) throws -> UIImage {
        let done = expectation(description: "snapshot")
        var result: UIImage?
        strategy.snapshot(controller).run { image in
            result = image
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return try XCTUnwrap(result, "rendering failed")
    }

    static var outputDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["GSEC_SNAPSHOT_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lora-ui", isDirectory: true)
    }
}

/// The LoRa tab as GSecCoreTabView shows it (title, “+”), with injected state, inside a tab bar like the app's.
private struct Home: View {
    let state: LoRaHomeState
    @State var segment: LoRaSegment

    var body: some View {
        TabView {
            NavigationStack {
                LoRaHomeContent(state: state, segment: $segment)
                    .navigationTitle(GSecCoreL10n.tr("title"))
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            Button {} label: { Image(systemName: "plus") }
                        }
                    }
            }
            .tabItem { Label("LoRa", systemImage: "antenna.radiowaves.left.and.right") }
        }
    }
}

/// A screen pushed on the LoRa stack (back button + title).
private struct Pushed<Content: View>: View {
    let title: String
    var inline = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack(path: Binding.constant(["screen"] as [String])) {
            Color.clear
                .navigationTitle(GSecCoreL10n.tr("title"))
                .navigationDestination(for: String.self) { _ in
                    content()
                        .navigationTitle(title)
                        .navigationBarTitleDisplayMode(inline ? .inline : .large)
                }
        }
    }
}
#endif
