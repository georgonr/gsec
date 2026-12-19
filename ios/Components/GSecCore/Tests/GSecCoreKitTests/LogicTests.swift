// GSEC (LORA-CORE, LORA-PHASE2): preset, battery, groups (channels), the card and hidden events, the rules of phase 2,
// texts, QR links, the database and the migration of the phase-1 JSON.
import Foundation
@testable import GSecCoreKit
import Testing

@Suite struct PresetAndBatteryTests {
    func info(freq: UInt32 = 869_618, bw: UInt32 = 62500, sf: UInt8 = 7, cr: UInt8 = 5) -> GSecCoreSelfInfo {
        GSecCoreSelfInfo(advertType: 1, txPowerDbm: 22, maxTxPowerDbm: 22, publicKey: RadioFrames.key(1), latitude: 0, longitude: 0,
                         frequencyKHz: freq, bandwidthHz: bw, spreadingFactor: sf, codingRate: cr, name: "x")
    }

    @Test func presetMatchesWithFloatTolerance() {
        #expect(GSecCorePreset.matches(info()))
        #expect(GSecCorePreset.matches(info(freq: 869_617)))
        #expect(GSecCorePreset.matches(info(freq: 869_619, bw: 62499)))
        #expect(!GSecCorePreset.matches(info(freq: 869_525)))
        #expect(!GSecCorePreset.matches(info(bw: 250_000)))
        #expect(!GSecCorePreset.matches(info(sf: 8)))
        #expect(!GSecCorePreset.matches(info(cr: 8)))
    }

    @Test func presetDescription() {
        #expect(GSecCorePreset.describe(frequencyKHz: 869_618, bandwidthHz: 62500, spreadingFactor: 7, codingRate: 5)
            == "869.618 MHz · BW 62.5 kHz · SF 7 · CR 5")
        #expect(GSecCorePreset.describe(frequencyKHz: 869_525, bandwidthHz: 250_000, spreadingFactor: 11, codingRate: 5, decimalSeparator: ",")
            == "869,525 MHz · BW 250 kHz · SF 11 · CR 5")
    }

    @Test func batteryIsLinearBetween3_3And4_2Volts() {
        #expect(GSecCoreBattery.percent(millivolts: 3300) == 0)
        #expect(GSecCoreBattery.percent(millivolts: 4200) == 100)
        #expect(GSecCoreBattery.percent(millivolts: 3750) == 50)
        #expect(GSecCoreBattery.percent(millivolts: 3000) == 0)
        #expect(GSecCoreBattery.percent(millivolts: 4400) == 100)
        #expect(GSecCoreBattery.percent(millivolts: 0) == nil)
        #expect(GSecCoreDisplay.battery(millivolts: 4011) == "79 % · 4011 mV")
    }
}

@Suite struct ChannelTests {
    @Test func hashtagKeyIsTheFirst16BytesOfSHA256() {
        #expect(GSecCoreHex.encode(GSecCoreChannels.hashtagSecret("#test")) == "9cd8fcf22a47333b591d96a2b848b73f")
    }

    @Test func hashtagNameIsLowercaseWithHash() {
        #expect(GSecCoreChannels.hashtagName("Test") == "#test")
        #expect(GSecCoreChannels.hashtagName("  #Bratislava ") == "#bratislava")
        #expect(GSecCoreChannels.hashtagName("#") == nil)
        #expect(GSecCoreChannels.hashtagName("two words") == nil)
    }

    @Test func publicKey() {
        #expect(GSecCoreChannels.publicSecretHex == "8b3387e9c5cdea6ac9e5edbaa115cd72")
        #expect(GSecCoreChannels.publicSecret.count == 16)
    }

    @Test func kinds() {
        #expect(GSecCoreChannels.kind(name: "Public", secret: GSecCoreChannels.publicSecret) == .public)
        #expect(GSecCoreChannels.kind(name: "#test", secret: GSecCoreChannels.hashtagSecret("#test")) == .hashtag)
        #expect(GSecCoreChannels.kind(name: "#test", secret: Data(repeating: 7, count: 16)) == .private)
        #expect(GSecCoreChannels.kind(name: "Family", secret: Data(repeating: 7, count: 16)) == .private)
    }

    @Test func slotChoiceReusesTheSecretElseTakesTheFirstFreeSlot() {
        let secret = Data(repeating: 9, count: 16)
        let slots = [
            GSecCoreChannelSlot(index: 0, name: "Public", secret: GSecCoreChannels.publicSecret),
            GSecCoreChannelSlot(index: 1, name: "", secret: Data(count: 16)),
            GSecCoreChannelSlot(index: 2, name: "Family", secret: secret),
            GSecCoreChannelSlot(index: 3, name: "", secret: Data(count: 16))
        ]
        #expect(GSecCoreChannels.slot(for: secret, in: slots)! == (2, true))
        #expect(GSecCoreChannels.slot(for: Data(repeating: 1, count: 16), in: slots)! == (1, false))
        let full = slots.map { GSecCoreChannelSlot(index: $0.index, name: "x\($0.index)", secret: Data(repeating: UInt8($0.index + 20), count: 16)) }
        #expect(GSecCoreChannels.slot(for: Data(repeating: 1, count: 16), in: full) == nil)
        // A slot with a name but a zero secret is not free.
        #expect(GSecCoreChannels.slot(for: secret, in: [GSecCoreChannelSlot(index: 0, name: "x", secret: Data(count: 16))]) == nil)
    }

    @Test func randomSecretAndPrivateName() throws {
        let one = try #require(GSecCoreChannels.randomSecret())
        let two = try #require(GSecCoreChannels.randomSecret())
        #expect(one.count == 16)
        #expect(one != two)
        #expect(GSecCoreChannels.privateName(roomName: "Hiking club Zürich Oberland 2026") == "Hiking club Zürich Oberland 20") // spec: plain truncation to 31 bytes
        #expect(GSecCoreChannels.privateName(roomName: "Ski hut at Mürren 2026 – snöö") == "Ski hut at Mürren 2026 – sn")
        #expect(GSecCoreChannels.privateName(roomName: "Hiking club Zürich Oberland 2026").utf8.count <= 31)
    }
}

@Suite struct MatrixEventTests {
    let key = String(repeating: "ab", count: 32)
    let me = "@me:geopot.eu"
    let jana = "@jana:geopot.eu"

    func context(sender: String, encrypted: Bool = true, direct: Bool = true, ts: UInt64 = 1000) -> GSecCoreEventContext {
        GSecCoreEventContext(roomID: "!dm:geopot.eu", isRoomEncrypted: encrypted, isDirectRoom: direct, senderID: sender, ownUserID: me,
                             timestamp: ts)
    }

    @Test func cardContentIsTheSpecFormat() throws {
        let card = GSecCoreCard(publicKeyHex: key, name: "Jana T-LoRa", userID: jana)
        let json = GSecCoreJSON.string(card.content)
        #expect(json == #"{"body":"📡 gsec LoRa (gSecCore)","eu.geopot.gsec.meshcore_card":{"name":"Jana T-LoRa","pubkey":"\#(key)","user_id":"@jana:geopot.eu","v":1},"msgtype":"m.notice"}"#)
        #expect(GSecCoreCard.parse(content: try #require(GSecCoreJSON.object(json))) == card)
    }

    @Test func malformedCardsAreRejected() {
        func content(_ card: [String: Any]) -> [String: Any] { ["msgtype": "m.notice", "body": "x", GSecCoreCard.key: card] }
        #expect(GSecCoreCard.parse(content: content(["v": 1, "pubkey": String(key.prefix(62)), "name": "x", "user_id": jana])) == nil)
        #expect(GSecCoreCard.parse(content: content(["v": 1, "pubkey": key.uppercased(), "name": "x", "user_id": jana])) == nil)
        #expect(GSecCoreCard.parse(content: content(["v": 1, "pubkey": String(repeating: "zz", count: 32), "user_id": jana])) == nil)
        #expect(GSecCoreCard.parse(content: content(["v": 1, "pubkey": key, "name": "x"])) == nil)
    }

    @Test func cardsAndChannelSharesAreHiddenAlsoOldOnes() throws {
        let card = GSecCoreCard(publicKeyHex: key, name: "J", userID: jana)
        #expect(GSecCoreHiddenEvent.isHidden(msgtype: "m.notice", body: GSecCoreCard.body, content: card.content))
        let share: [String: Any] = ["msgtype": "m.notice", "body": "📡 gsec LoRa channel: Family",
                                    GSecCoreChannelShare.key: ["v": 1, "name": "Family", "secret": String(repeating: "0", count: 32)]]
        #expect(GSecCoreHiddenEvent.isHidden(msgtype: "m.notice", body: "📡 gsec LoRa channel: Family", content: share))
        // A normal message that only looks like one stays visible.
        #expect(!GSecCoreHiddenEvent.isHidden(msgtype: "m.text", body: GSecCoreCard.body, content: card.content))
        #expect(!GSecCoreHiddenEvent.isHidden(msgtype: "m.notice", body: GSecCoreCard.body, content: ["body": GSecCoreCard.body]))
        #expect(!GSecCoreHiddenEvent.mayBeGSecCore(body: "Hi"))
        let event = GSecCoreJSON.string(["type": "m.room.message", "sender": jana, "origin_server_ts": 5, "content": card.content])
        #expect(GSecCoreHiddenEvent.isHidden(eventJSON: event))
        #expect(GSecCoreHiddenEvent.card(eventJSON: event) == card)
        #expect(!GSecCoreHiddenEvent.isHidden(eventJSON: nil))
    }

    @Test func cardAcceptanceRules() {
        let card = GSecCoreCard(publicKeyHex: key, name: "J", userID: jana)
        #expect(GSecCoreAcceptance.acceptsCard(card, context: context(sender: jana), storedCardTimestamp: nil))
        #expect(!GSecCoreAcceptance.acceptsCard(card, context: context(sender: jana, encrypted: false), storedCardTimestamp: nil))
        #expect(!GSecCoreAcceptance.acceptsCard(card, context: context(sender: jana, direct: false), storedCardTimestamp: nil))
        #expect(!GSecCoreAcceptance.acceptsCard(card, context: context(sender: "@eve:geopot.eu"), storedCardTimestamp: nil))
        let mine = GSecCoreCard(publicKeyHex: key, name: "J", userID: me)
        #expect(!GSecCoreAcceptance.acceptsCard(mine, context: context(sender: me), storedCardTimestamp: nil))
        #expect(!GSecCoreAcceptance.acceptsCard(card, context: context(sender: jana, ts: 1500), storedCardTimestamp: 2000))
        #expect(!GSecCoreAcceptance.acceptsCard(card, context: context(sender: jana, ts: 2000), storedCardTimestamp: 2000))
        #expect(GSecCoreAcceptance.acceptsCard(card, context: context(sender: jana, ts: 2500), storedCardTimestamp: 2000))
    }
}

@Suite struct LoRaRulesTests {
    let now: Int64 = 1_765_400_100_000

    @Test func radioTimestampGrowsPerConversation() {
        #expect(LoRaRules.radioTimestamp(nowMs: now, lastRadioTimestamp: 0) == 1_765_400_100)
        #expect(LoRaRules.radioTimestamp(nowMs: now, lastRadioTimestamp: 1_765_400_100) == 1_765_400_101)
        #expect(LoRaRules.radioTimestamp(nowMs: now, lastRadioTimestamp: 1_765_400_000) == 1_765_400_100)
    }

    @Test func ackDueIsTheSuggestedTimeoutTimes1_2Clamped() {
        #expect(LoRaRules.ackDueMs(nowMs: 0, timeoutMs: 10_000) == 12_000)
        #expect(LoRaRules.ackDueMs(nowMs: 0, timeoutMs: 1_000) == 5_000)
        #expect(LoRaRules.ackDueMs(nowMs: 0, timeoutMs: 100_000) == 60_000)
        #expect(LoRaRules.maxAttempt == 3)
    }

    @Test func dedupKeys() {
        let a = LoRaRules.dedupKeyDirect(prefix12: "AABBCCDDEEFF", senderTimestamp: 7, text: "hi")
        #expect(a == LoRaRules.dedupKeyDirect(prefix12: "aabbccddeeff", senderTimestamp: 7, text: "hi"))
        #expect(a != LoRaRules.dedupKeyDirect(prefix12: "aabbccddeeff", senderTimestamp: 8, text: "hi"))
        #expect(a != LoRaRules.dedupKeyDirect(prefix12: "aabbccddeeff", senderTimestamp: 7, text: "hi!"))
        #expect(a.hasPrefix("c|aabbccddeeff|7|"))
        #expect(LoRaRules.dedupKeyGroup(secretHex: "AB", senderTimestamp: 7, fullText: "John: x").hasPrefix("g|ab|7|"))
    }

    @Test func displayTimeUsesTheSenderClockOnlyWhenPlausible() {
        let sender = UInt32(now / 1000) - 600
        #expect(LoRaRules.displayMs(senderTimestamp: sender, nowMs: now) == Int64(sender) * 1000)
        // Up to 5 min ahead: shown as now (never after now).
        #expect(LoRaRules.displayMs(senderTimestamp: UInt32(now / 1000) + 200, nowMs: now) == now)
        // More than 5 min ahead or older than 7 days: now.
        #expect(LoRaRules.displayMs(senderTimestamp: UInt32(now / 1000) + 400, nowMs: now) == now)
        #expect(LoRaRules.displayMs(senderTimestamp: UInt32(now / 1000) - 8 * 86_400, nowMs: now) == now)
        #expect(LoRaRules.displayMs(senderTimestamp: 5, nowMs: now) == now)
    }

    @Test func lengthLimitAndCounter() {
        #expect(LoRaRules.textLimit(isGroup: false, ownNodeName: "John") == 160)
        #expect(LoRaRules.textLimit(isGroup: true, ownNodeName: "John") == 154)
        let counter = LoRaRules.counter(text: String(repeating: "ü", count: 81), limit: 160)
        #expect(counter.remaining == -2)
        #expect(counter.isOver)
        #expect(counter.text == GSecCoreL10n.plural("shorten_by", 2))
        #expect(!LoRaRules.counter(text: "hi", limit: 160).isVisible)
        #expect(LoRaRules.counter(text: String(repeating: "a", count: 120), limit: 160).isVisible)
    }

    @Test func groupTextSplit() {
        #expect(LoRaRules.splitGroupText("John: hi: how?") == ("John", "hi: how?"))
        #expect(LoRaRules.splitGroupText("bez mena") == (nil, "bez mena"))
        #expect(LoRaRules.splitGroupText(": x") == (nil, ": x"))
        #expect(LoRaRules.splitGroupText(String(repeating: "n", count: 40) + ": x").sender == nil)
    }

    @Test func heardAfterSync() {
        let lastmod: UInt32 = 1_765_400_000
        // lastmod grew: board time + skew, at most now.
        #expect(LoRaRules.heardAfterSync(current: nil, storedLastmod: lastmod - 10, newLastmod: lastmod, skewSeconds: 30, nowMs: now)
            == (Int64(lastmod) + 30) * 1000)
        #expect(LoRaRules.heardAfterSync(current: nil, storedLastmod: nil, newLastmod: lastmod, skewSeconds: 3600, nowMs: now) == now)
        // Unchanged lastmod: unchanged.
        #expect(LoRaRules.heardAfterSync(current: 5, storedLastmod: lastmod, newLastmod: lastmod, skewSeconds: 0, nowMs: now) == 5)
        // The app's own write (lastmod 1) or a board without a clock is never „heard“.
        #expect(LoRaRules.heardAfterSync(current: nil, storedLastmod: nil, newLastmod: 1, skewSeconds: 0, nowMs: now) == nil)
        // Never earlier than already known.
        #expect(LoRaRules.heardAfterSync(current: now, storedLastmod: lastmod - 10, newLastmod: lastmod, skewSeconds: 0, nowMs: now) == now)
    }

    @Test func outOfRangeCleanupAndAdverts() {
        #expect(LoRaRules.isOutOfRange(heardAtMs: nil, nowMs: now))
        #expect(!LoRaRules.isOutOfRange(heardAtMs: now - LoRaRules.dayMs, nowMs: now))
        #expect(LoRaRules.isOutOfRange(heardAtMs: now - LoRaRules.dayMs - 1, nowMs: now))
        #expect(LoRaRules.isCleanupCandidate(type: 1, heardAtMs: now - 31 * LoRaRules.dayMs, hasConversation: false, isOnBoard: true, nowMs: now))
        #expect(!LoRaRules.isCleanupCandidate(type: 1, heardAtMs: now - 31 * LoRaRules.dayMs, hasConversation: true, isOnBoard: true, nowMs: now))
        #expect(!LoRaRules.isCleanupCandidate(type: 2, heardAtMs: nil, hasConversation: false, isOnBoard: true, nowMs: now))
        #expect(!LoRaRules.isCleanupCandidate(type: 1, heardAtMs: now - 29 * LoRaRules.dayMs, hasConversation: false, isOnBoard: true, nowMs: now))
        #expect(LoRaRules.needsAutoAdvert(lastAdvertMs: nil, nowMs: now))
        #expect(!LoRaRules.needsAutoAdvert(lastAdvertMs: now - 59 * LoRaRules.minuteMs, nowMs: now))
        #expect(LoRaRules.needsAutoAdvert(lastAdvertMs: now - 60 * LoRaRules.minuteMs, nowMs: now))
        #expect(!LoRaRules.allowsManualAdvert(lastManualMs: now - 4 * LoRaRules.minuteMs, nowMs: now))
        #expect(LoRaRules.allowsManualAdvert(lastManualMs: now - 5 * LoRaRules.minuteMs, nowMs: now))
    }

    @Test func advertInARawPacket() {
        let key = RadioFrames.key(0x30)
        // Flood route (1), payload ADVERT (4): header 0b0001_0001, path of 2 one-byte hops.
        let flood = Data([0x11, 0x02, 0xAA, 0xBB]) + key + Data(repeating: 0, count: 70)
        #expect(LoRaRules.advert(fromRawPacket: flood) == LoRaRules.HeardAdvert(publicKeyHex: GSecCoreHex.encode(key), hops: 2))
        // Transport flood (0) has 4 bytes of transport codes; two-byte hashes (bits 6…7 = 1).
        let transport = Data([0x10, 1, 2, 3, 4, 0x41, 0xAA, 0xBB]) + key
        #expect(LoRaRules.advert(fromRawPacket: transport)?.hops == 1)
        // A text message (payload 2) is not an advert; a cut packet neither.
        #expect(LoRaRules.advert(fromRawPacket: Data([0x09, 0x00]) + key) == nil)
        #expect(LoRaRules.advert(fromRawPacket: Data([0x11, 0x00]) + key.prefix(10)) == nil)
        #expect(LoRaRules.pathDiscoveryWait(timeoutMs: 4000) == 10)
        #expect(LoRaRules.pathDiscoveryWait(timeoutMs: 16_000) == 20)
        #expect(LoRaRules.pathBytes(0x42) == 4)
        #expect(LoRaRoute(outPathLength: 0xFF) == .unknown)
        #expect(LoRaRoute(outPathLength: 0) == .direct)
        #expect(LoRaRoute(outPathLength: 0x42) == .hops(2))
    }
}

@Suite struct LoRaTextTests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Bratislava")!
        return calendar
    }

    /// 2025-12-10 21:55:00 in Bratislava.
    let now: Int64 = 1_765_400_100_000

    @Test func heard() {
        #expect(LoRaText.heard(nil, nowMs: now) == GSecCoreL10n.tr("heard_never"))
        #expect(LoRaText.heard(now - 30_000, nowMs: now) == GSecCoreL10n.tr("heard_now"))
        #expect(LoRaText.heard(now - 3 * LoRaRules.minuteMs, nowMs: now) == GSecCoreL10n.tr("heard_min", 3))
        #expect(LoRaText.heard(now - 5 * LoRaRules.hourMs, nowMs: now) == GSecCoreL10n.tr("heard_hours", 5))
        #expect(LoRaText.heard(now - 2 * LoRaRules.dayMs, nowMs: now, calendar: calendar) == GSecCoreL10n.plural("heard_days", 2, "8. 12."))
        #expect(LoRaText.heard(now - 9 * LoRaRules.dayMs, nowMs: now, calendar: calendar) == GSecCoreL10n.tr("heard_date", "1. 12."))
        #expect(LoRaText.shortDate(now - 400 * LoRaRules.dayMs, nowMs: now, calendar: calendar) == "5. 11. 2024")
    }

    @Test func times() {
        #expect(LoRaText.clock(now, calendar: calendar) == "21:55")
        #expect(LoRaText.conversationTime(now - LoRaRules.hourMs, nowMs: now, calendar: calendar) == "20:55")
        #expect(LoRaText.conversationTime(now - LoRaRules.dayMs, nowMs: now, calendar: calendar) == GSecCoreL10n.tr("yesterday"))
        #expect(LoRaText.conversationTime(now - 3 * LoRaRules.dayMs, nowMs: now, calendar: calendar) == "7. 12.")
        #expect(LoRaText.lastHeard(now - LoRaRules.hourMs, nowMs: now, calendar: calendar) == GSecCoreL10n.tr("today_at", "20:55"))
        #expect(LoRaText.networkTime(now - 12 * LoRaRules.minuteMs, nowMs: now, calendar: calendar) == GSecCoreL10n.tr("heard_min", 12))
        #expect(LoRaText.networkTime(now - 2 * LoRaRules.hourMs, nowMs: now, calendar: calendar) == GSecCoreL10n.tr("time_at", "19:55"))
    }

    @Test func routesSignalsAndStates() {
        #expect(LoRaText.route(.direct) == GSecCoreL10n.tr("route_direct"))
        #expect(LoRaText.route(.hops(2)) == GSecCoreL10n.plural("route_hops", 2))
        #expect(LoRaText.route(.unknown) == GSecCoreL10n.tr("route_unknown"))
        #expect(LoRaText.SignalLevel(snr: 6.5) == .strong)
        #expect(LoRaText.SignalLevel(snr: 0) == .good)
        #expect(LoRaText.SignalLevel(snr: -0.5) == .weak)
        #expect(LoRaText.Reception(snr: nil) == .none)
        #expect(LoRaText.decimal(6.5, separator: ",") == "6,5")
        var message = LoRaMessageRecord(conversationID: "c:x", isOutgoing: true, text: "x", radioTimestamp: 1, displayMs: 1, state: .awaitingAck,
                                        attempt: 1)
        #expect(LoRaText.state(message, isReady: true) == GSecCoreL10n.tr("state_awaiting", 2))
        message.state = .queued
        #expect(LoRaText.state(message, isReady: false) == GSecCoreL10n.tr("state_queued"))
        message.state = .delivered
        message.rttMs = 4400
        #expect(LoRaText.state(message, isReady: true) == GSecCoreL10n.tr("state_delivered_in", 4))
        message.rttMs = 1200
        #expect(LoRaText.state(message, isReady: true) == GSecCoreL10n.tr("state_delivered"))
    }

    @Test func englishPluralForms() {
        // The categories pick the English forms (one = 1, other).
        #expect(GSecCoreL10n.pluralCategory(1) == "one")
        #expect(GSecCoreL10n.pluralCategory(3) == "other")
        #expect(GSecCoreL10n.pluralCategory(11) == "other")
    }
}

@Suite struct LoRaQRTests {
    let key = String(repeating: "0a", count: 32)

    @Test func contactLinkRoundTripWithSpacesAndDiacritics() {
        let link = LoRaQR.contactLink(name: "Zoë Müller", publicKeyHex: key)
        #expect(link == "meshcore://contact/add?name=Zo%C3%AB+M%C3%BCller&public_key=\(key)&type=1")
        #expect(LoRaQR.parse(link) == .contact(name: "Zoë Müller", publicKeyHex: key, type: 1))
        // The official app's %20 and an uppercase key.
        #expect(LoRaQR.parse("meshcore://contact/add?name=Zo%C3%AB%20M%C3%BCller&public_key=\(key.uppercased())&type=2")
            == .contact(name: "Zoë Müller", publicKeyHex: key, type: 2))
    }

    @Test func channelLinkAndSignedAdvert() {
        let secret = String(repeating: "1f", count: 16)
        #expect(LoRaQR.parse(LoRaQR.channelLink(name: "Cabin", secretHex: secret)) == .channel(name: "Cabin", secretHex: secret))
        let packet = Data((0..<120).map { UInt8($0) })
        #expect(LoRaQR.parse("meshcore://" + GSecCoreHex.encode(packet)) == .signedAdvert(packet))
        #expect(LoRaQR.signedAdvert(packet).link == "meshcore://" + GSecCoreHex.encode(packet))
    }

    @Test func invalidCodes() {
        #expect(LoRaQR.parse("https://geopot.eu") == nil)
        #expect(LoRaQR.parse("meshcore://contact/add?name=x&public_key=abc") == nil)
        #expect(LoRaQR.parse("meshcore://channel/add?name=x&secret=00") == nil)
        #expect(LoRaQR.parse("meshcore://channel/add?secret=" + String(repeating: "1f", count: 16)) == nil)
        #expect(LoRaQR.parse("meshcore://abcd") == nil)
    }
}

@Suite struct LoRaStoreTests {
    let keyA = String(repeating: "a1", count: 32)
    let keyB = String(repeating: "a1", count: 6) + String(repeating: "b2", count: 26)

    @Test func schemaVersionAndMeta() throws {
        let store = try LoRaStore(url: nil)
        #expect(LoRaStore.schemaVersion == 1)
        store.setMeta("x", "1")
        #expect(store.meta("x") == "1")
        #expect(store.metaInt("x") == 1)
        store.setMetaList(LoRaStore.MetaKey.pendingContacts, [keyA, keyB])
        #expect(store.metaList(LoRaStore.MetaKey.pendingContacts) == [keyA, keyB])
        store.setMeta("x", nil)
        #expect(store.meta("x") == nil)
    }

    @Test func contactsByPrefixPreferTheBoard() throws {
        let store = try LoRaStore(url: nil)
        store.upsertContact(LoRaContactRecord(publicKey: keyA, type: 1, name: "A", createdMs: 1))
        store.upsertContact(LoRaContactRecord(publicKey: keyB, type: 1, name: "B", createdMs: 2))
        store.upsertBoardContact(LoRaBoardContact(boardKey: "board", publicKey: keyB, lastmod: 5, lastAdvert: 5, flags: 1))
        #expect(store.contact(prefix12: String(keyA.prefix(12)), boardKey: "board")?.publicKey == keyB)
        #expect(store.boardContact(boardKey: "board", publicKey: keyB)?.isFavourite == true)
        #expect(store.countBoardContacts(boardKey: "board") == 1)
        store.deleteBoardContact(boardKey: "board", publicKey: keyB)
        #expect(store.countBoardContacts(boardKey: "board") == 0)
        var record = try #require(store.contact(keyA))
        record.alias = "Mom"
        store.upsertContact(record)
        #expect(store.contact(keyA)?.displayName == "Mom")
    }

    @Test func messagesDedupOrderAndAcks() throws {
        let store = try LoRaStore(url: nil)
        let conversation = "c:" + keyA
        let first = LoRaMessageRecord(conversationID: conversation, isOutgoing: false, text: "a", radioTimestamp: 1, displayMs: 2_000,
                                      state: .received, dedupKey: "k1")
        #expect(store.insertMessage(first))
        #expect(!store.insertMessage(LoRaMessageRecord(conversationID: conversation, isOutgoing: false, text: "a", radioTimestamp: 1,
                                                       displayMs: 2_000, state: .received, dedupKey: "k1")))
        let own = LoRaMessageRecord(conversationID: conversation, isOutgoing: true, text: "b", radioTimestamp: 9, displayMs: 1_000,
                                    state: .awaitingAck, ackCodes: [0xDEADBEEF, 7])
        #expect(store.insertMessage(own))
        #expect(store.messages(conversationID: conversation).map(\.text) == ["b", "a"]) // display time
        #expect(store.message(ack: 7)?.id == own.id)
        #expect(store.lastRadioTimestamp(conversationID: conversation) == 9)
        var delivered = try #require(store.message(id: own.id))
        delivered.state = .delivered
        store.updateMessage(delivered)
        #expect(store.message(ack: 7) == nil) // never twice
        #expect(store.outgoing(states: [.awaitingAck]).isEmpty)
        #expect(LoRaMessageRecord.parseAckCodes(own.ackCodesText) == [0xDEADBEEF, 7])
    }

    @Test func conversationsUnreadAndMove() throws {
        let store = try LoRaStore(url: nil)
        let pending = "p:" + String(keyA.prefix(12))
        store.insertMessage(LoRaMessageRecord(conversationID: pending, isOutgoing: false, text: "x", radioTimestamp: 1, displayMs: 10,
                                              state: .received))
        store.touchConversation(pending, lastMessageMs: 10, unreadIncrement: 1)
        store.touchConversation(pending, lastMessageMs: 20, unreadIncrement: 1)
        #expect(store.conversation(pending)?.unread == 2)
        store.moveConversation(from: pending, to: "c:" + keyA)
        #expect(store.conversation(pending) == nil)
        #expect(store.conversation("c:" + keyA)?.unread == 2)
        #expect(store.messages(conversationID: "c:" + keyA).count == 1)
        store.markRead("c:" + keyA, atMs: 30)
        #expect(store.conversation("c:" + keyA)?.unread == 0)
    }

    @Test func persistsInAFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lora-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            let store = try LoRaStore.open(directory: directory)
            store.upsertGroup(LoRaGroupRecord(secretHex: String(repeating: "1f", count: 16), name: "Cabin", kind: .private, createdMs: 1))
        }
        let again = try LoRaStore.open(directory: directory)
        #expect(again.allGroups().map(\.name) == ["Cabin"])
        #expect(LoRaStore.accountDirectory(userID: "@a:b", base: directory) != LoRaStore.accountDirectory(userID: "@c:b", base: directory))
    }
}

@Suite struct LoRaLegacyMigrationTests {
    let jana = String(repeating: "1a", count: 32)
    let secret = String(repeating: "2b", count: 16)

    /// The phase-1 state.json exactly as `JSONEncoder()` wrote it (dates: seconds since 2001).
    var legacyJSON: String {
        """
        {"contacts":{"@jana:geopot.eu":{"userID":"@jana:geopot.eu","publicKeyHex":"\(jana)","name":"Jana","roomID":"!dm","cardTimestamp":5}},
         "cardsSent":{"!dm":"\(String(repeating: "ff", count: 32))"},
         "channelLinks":{"!family":{"roomID":"!family","name":"Family","secretHex":"\(secret)","timestamp":7,"isCreatedByMe":true}},
         "loraOnlyRooms":["!dm"],
         "messages":[
          {"id":"m1","conversation":{"room":{"_0":"!dm"}},"isOutgoing":false,"senderName":"Jana","text":"hello","date":786000000,"status":"received"},
          {"id":"m2","conversation":{"room":{"_0":"!dm"}},"isOutgoing":true,"senderName":"Me","text":"hey","date":786000060,"status":"sending",
           "route":{"direct":{"publicKeyHex":"\(jana)"}},"expectedAck":42,"radioTimestamp":1764307260,"attempt":2},
          {"id":"m3","conversation":{"room":{"_0":"!family"}},"isOutgoing":false,"senderName":"Frank","text":"dinner","date":786000120,"status":"received"},
          {"id":"m4","conversation":{"contact":{"prefixHex":"cafebabe0102"}},"isOutgoing":false,"senderName":"Hiker","text":"hi","date":786000180,"status":"received"},
          {"id":"m5","conversation":{"channel":{"secretHex":"slot-3"}},"isOutgoing":false,"senderName":"X","text":"y","date":786000240,"status":"received"},
          {"id":"m6","conversation":{"room":{"_0":"!other"}},"isOutgoing":true,"senderName":"Me","text":"z","date":786000300,"status":"delivered"}
         ]}
        """
    }

    @Test func migratesOnceAndKeepsTheOldFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lora-migration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(legacyJSON.utf8).write(to: directory.appendingPathComponent("state.json"))
        let store = try LoRaStore.open(directory: directory)
        #expect(LoRaLegacyMigration.run(directory: directory, store: store, nowMs: 1_765_400_100_000))
        #expect(store.meta(LoRaStore.MetaKey.migratedFrom) == "ios-json-v0")
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("state.json.migrated-v1").path))
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("state.json").path))

        let contact = try #require(store.contact(jana))
        #expect(contact.isSaved)
        #expect(contact.gsecUserID == "@jana:geopot.eu")
        #expect(contact.gsecCardTimestamp == 5)
        #expect(store.metaList(LoRaStore.MetaKey.pendingContacts) == [jana])
        #expect(store.metaList(LoRaStore.MetaKey.pendingGroups) == [secret])
        #expect(store.group(secret)?.name == "Family")
        #expect(store.meta(LoRaStore.MetaKey.cardsSent)?.contains("!dm") == true)

        let direct = store.messages(conversationID: "c:" + jana)
        #expect(direct.map(\.text) == ["hello", "hey"])
        #expect(direct[1].state == .unconfirmed) // never sent again by itself
        #expect(direct[1].ackCodes == [42])
        #expect(direct[1].radioTimestamp == 1_764_307_260)
        #expect(direct[1].attempt == 2)
        #expect(direct[0].displayMs == Int64((Date(timeIntervalSinceReferenceDate: 786_000_000).timeIntervalSince1970 * 1000).rounded()))
        #expect(store.messages(conversationID: "g:" + secret).map(\.text) == ["dinner"])
        #expect(store.messages(conversationID: "p:cafebabe0102").map(\.text) == ["hi"])
        #expect(store.messages(conversationID: "p:slot3").map(\.text) == ["y"])
        #expect(store.messages(conversationID: "p:room:!other").map(\.state) == [.delivered])
        #expect(LoRaConversationID(rawValue: "p:slot3")?.isHidden == true)
        #expect(LoRaConversationID(rawValue: "p:room:!other")?.isWritable == false)

        // Once only.
        #expect(!LoRaLegacyMigration.run(directory: directory, store: store, nowMs: 1))
    }

    @Test func unreadableJSONStaysForTheNextStart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lora-migration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{broken".utf8).write(to: directory.appendingPathComponent("state.json"))
        let store = try LoRaStore.open(directory: directory)
        #expect(!LoRaLegacyMigration.run(directory: directory, store: store, nowMs: 1))
        #expect(store.meta(LoRaStore.MetaKey.migratedFrom) == nil)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("state.json").path))
    }
}

@Suite struct ScanListTests {
    @Test func scanListShowsOnlyGSecCoreWithoutPrefix() {
        let devices = [GSecCoreDiscoveredDevice(id: UUID(), advertisedName: "MeshCore-Frank", rssi: -50),
                       GSecCoreDiscoveredDevice(id: UUID(), advertisedName: "Fitbit", rssi: -40),
                       GSecCoreDiscoveredDevice(id: UUID(), advertisedName: "gSecCore-SK Geo Blue", rssi: -70),
                       GSecCoreDiscoveredDevice(id: UUID(), advertisedName: "gSecCore-Frank", rssi: -60)]
        let visible = GSecCoreScanList.visible(devices)
        #expect(visible.map(\.displayName) == ["SK Geo Blue", "Frank"])
    }
}
