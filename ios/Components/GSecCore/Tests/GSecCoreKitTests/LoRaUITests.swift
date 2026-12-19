// GSEC (LORA-PHASE2): the view state of the LoRa screens (spec §12) mapped from a live session against the fake board.
import Foundation
@testable import GSecCoreKit
@testable import GSecCoreUI
import Testing

@MainActor
@Suite struct LoRaUITests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Bratislava")!
        return calendar
    }

    let device = GSecCoreDiscoveredDevice(id: UUID(), advertisedName: "gSecCore-SK Geo Blue", rssi: -60)

    @Test func chipTexts() {
        #expect(LoRaChipState(deviceName: "SK Geo Blue", phase: .connected).text == GSecCoreL10n.tr("chip_connected", "SK Geo Blue"))
        #expect(LoRaChipState(deviceName: "SK Geo Blue", phase: .connecting).text == GSecCoreL10n.tr("chip_connecting", "SK Geo Blue"))
        #expect(LoRaChipState(deviceName: "SK Geo Blue", phase: .pairingFailed).text == GSecCoreL10n.tr("chip_pairing_failed"))
        #expect(LoRaSegment.allCases.map(\.title) == ["seg_conversations", "seg_contacts", "seg_groups", "seg_network"].map { GSecCoreL10n.tr($0) })
    }

    @Test func noDeviceIsTheEmptyState() {
        let h = RadioHarness()
        let state = h.session.homeState(nowMs: h.clock.ms, calendar: calendar)
        #expect(state.chip == nil)
        #expect(state.isEmpty)
        #expect(h.session.devicePhase == .noDevice)
    }

    @Test func homeLists() {
        let h = RadioHarness()
        h.session.connect(device)
        h.radio.addContact(janaKey, name: "Jana", flags: 1, pathLength: 0, lastmod: 1_765_400_000)
        h.radio.addContact(feroKey, name: "Frank", lastmod: 1_765_000_000)                   // 4 days ago: out of range
        h.radio.addContact(RadioFrames.key(0x20), name: "Hilltop", type: 2, lastmod: 1_765_399_000) // a repeater, 18 min ago
        h.connect()
        h.receive([RadioFrames.contactMessageV3(prefix: janaKey, text: "Hi", timestamp: 1_765_400_000)])
        let state = h.session.homeState(nowMs: h.clock.ms, calendar: calendar)
        #expect(state.chip == LoRaChipState(deviceName: "SK Geo Blue", phase: .connected))
        #expect(!state.isEmpty)
        #expect(state.conversations.map(\.title) == ["Jana"])
        #expect(state.conversations.first?.preview == "Hi")
        #expect(state.conversations.first?.unread == 1)
        #expect(state.conversations.first?.time == "21:53")
        #expect(state.contactsInRange.map(\.title) == ["Jana"])
        #expect(state.contactsInRange.first?.isDirect == true)
        #expect(state.contactsInRange.first?.route == GSecCoreL10n.tr("route_direct"))
        #expect(state.outOfRangeCount == 1)
        #expect(state.networkLastHour.map(\.title) == ["Hilltop"])
        #expect(state.publicGroups.map(\.title) == ["Public"])
        #expect(state.publicGroups.first?.caption == GSecCoreL10n.tr("groups_public_caption"))
        let outOfRange = h.session.outOfRangeState(nowMs: h.clock.ms, calendar: calendar)
        #expect(outOfRange.rows.map(\.title) == ["Frank"])
    }

    @Test func conversationBubblesAndOwnPrefix() throws {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana", flags: 1)
        h.connect()
        h.receive([RadioFrames.contactMessageV3(prefix: janaKey, text: "Hi", timestamp: 1_765_400_000)])
        _ = h.session.send(text: "Hey", conversationID: .contact(janaHex))
        h.run()
        let state = try #require(h.session.conversationState("c:" + janaHex, nowMs: h.clock.ms, calendar: calendar))
        #expect(state.title == "Jana")
        #expect(state.bubbles.map(\.text) == ["Hi", "Hey"])
        #expect(state.bubbles.first?.dayHeader == GSecCoreL10n.tr("today"))
        #expect(state.bubbles.last?.dayHeader == nil)
        #expect(state.bubbles.last?.status == GSecCoreL10n.tr("state_awaiting", 1))
        #expect(state.limit == 160)
        #expect(state.isWritable)
        let home = h.session.homeState(nowMs: h.clock.ms, calendar: calendar)
        #expect(home.conversations.first?.preview == GSecCoreL10n.tr("you_prefix", "Hey"))
    }

    @Test func publicGroupsNeedTheWarningOnce() throws {
        let h = RadioHarness()
        h.connect()
        let state = try #require(h.session.conversationState("g:" + GSecCoreChannels.publicSecretHex, nowMs: h.clock.ms))
        #expect(state.needsPublicWarning)
        #expect(state.limit == 154)
        h.session.acknowledgePublicWarning(secretHex: GSecCoreChannels.publicSecretHex)
        #expect(h.session.conversationState("g:" + GSecCoreChannels.publicSecretHex, nowMs: h.clock.ms)?.needsPublicWarning == false)
    }

    @Test func profileAndLinks() throws {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana", flags: 1, pathLength: 2)
        h.connect()
        h.receive([RadioFrames.contactMessageV3(prefix: janaKey, text: "x", snrQuarter: 26)])
        let profile = try #require(h.session.profileState(janaHex, nowMs: h.clock.ms, calendar: calendar))
        #expect(profile.route == GSecCoreL10n.plural("route_hops", 2))
        #expect(profile.signal?.word == GSecCoreL10n.tr("snr_strong"))
        #expect(profile.lastHeard == GSecCoreL10n.tr("today_at", "21:55"))
        #expect(h.session.contactLink(publicKey: janaHex) == LoRaQR.contactLink(name: "Jana", publicKeyHex: janaHex))
        #expect(h.session.ownContactLink == LoRaQR.contactLink(name: "John", publicKeyHex: GSecCoreHex.encode(h.radio.key)))
        #expect(h.session.groupLink(secretHex: GSecCoreChannels.publicSecretHex) == nil) // Public is shared by name
    }

    @Test func deviceScreen() {
        let h = RadioHarness()
        h.session.connect(device)
        h.connect()
        let state = h.session.deviceState()
        #expect(state.name == "SK Geo Blue")
        #expect(state.phase == .connected)
        #expect(state.battery == "67 %")
        #expect(state.myName == "John")
        #expect(state.contactsCapacity == GSecCoreL10n.tr("device_contacts_capacity", 0, 100))
        #expect(state.groupsCapacity == GSecCoreL10n.tr("device_groups_capacity", 1, 4))
    }

    @Test func heardNearbyAreUnsavedPeople() {
        let h = RadioHarness()
        h.connect()
        h.push(Data([0x8A]) + RadioFrames.contact(code: 3, key: feroKey, name: "Frank").dropFirst())
        let add = h.session.addState(nowMs: h.clock.ms, calendar: calendar)
        #expect(add.heardNearby.map(\.title) == ["Frank"])
        #expect(add.isReady)
    }
}
