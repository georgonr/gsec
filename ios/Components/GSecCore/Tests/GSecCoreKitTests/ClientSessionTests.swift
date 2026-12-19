// GSEC (LORA-CORE, LORA-PHASE2): the client (request queue, handshake §1.4) and the session against a fake board —
// the send state machine (§3.2, §3.3), receiving (§3.4, §3.5), contacts and „heard“ (§4), groups (§6), the own advert
// (§7), cards (§8), reconnection and pairing (§11), logout and the Meshtastic migration notice.
import Foundation
@testable import GSecCoreKit
import Testing

@MainActor
final class RadioHarness {
    let transport = FakeTransport()
    let radio = FakeRadio()
    let clock = TestClock()
    let scheduler: ManualScheduler
    let defaults: UserDefaults
    let root: URL
    var session: GSecCoreSession
    var incoming: [GSecCoreIncoming] = []
    static let me = "@me:geopot.eu"

    init(open: Bool = true) {
        scheduler = ManualScheduler(clock: clock)
        let name = "gseccore.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        root = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        session = Self.makeSession(transport: transport, scheduler: scheduler, defaults: defaults, root: root, clock: clock)
        scheduler.onFired = { [weak self] in self?.run() }
        session.onIncomingMessage = { [weak self] in self?.incoming.append($0) }
        if open { session.open(userID: Self.me) }
    }

    static func makeSession(transport: FakeTransport, scheduler: ManualScheduler, defaults: UserDefaults, root: URL,
                            clock: TestClock) -> GSecCoreSession {
        GSecCoreSession(transport: transport, scheduler: scheduler, defaults: defaults, storeRoot: root, now: { clock.date })
    }

    /// The app starts again (same database, same defaults).
    func restart() {
        transport.onLinkState?(.disconnected)
        session = Self.makeSession(transport: transport, scheduler: scheduler, defaults: defaults, root: root, clock: clock)
        session.onIncomingMessage = { [weak self] in self?.incoming.append($0) }
        session.open(userID: Self.me)
    }

    var client: GSecCoreClient { session.client }
    var store: LoRaStore { session.store! }

    /// The fake board answers everything sent so far (and what the answers trigger).
    func run() {
        while !transport.unanswered.isEmpty {
            let frame = transport.unanswered.removeFirst()
            for answer in radio.answer(frame) { transport.reply(answer) }
        }
    }

    func connect() {
        transport.onLinkState?(.connected)
        run()
    }

    func disconnect() { transport.onLinkState?(.disconnected) }

    func push(_ frame: Data) {
        transport.reply(frame)
        run()
    }

    func advance(_ seconds: TimeInterval) {
        scheduler.advance(by: seconds)
        run()
    }

    func receive(_ frames: [Data]) {
        radio.inbox += frames
        push(RadioFrames.messageWaiting)
    }

    func frames(_ code: UInt8) -> [Data] { transport.sent.filter { $0.first == code } }

    /// Codes sent since `mark`.
    func codes(since mark: Int) -> [UInt8] { Array(transport.codes.dropFirst(mark)) }
}

let janaKey = RadioFrames.key(0x10)
let janaHex = GSecCoreHex.encode(janaKey)
let feroKey = RadioFrames.key(0x80)
let feroHex = GSecCoreHex.encode(feroKey)

// MARK: - Client

@MainActor
@Suite struct ClientTests {
    @Test func handshakeOrderOnAFreshBoard() {
        let h = RadioHarness()
        h.radio.manualAdd = 0
        h.radio.autoadd = 0
        h.connect()
        // APP_START, DEVICE_QUERY, SET_OTHER_PARAMS 26 01, GET/SET_AUTOADD_CONFIG (3A 03), GET_DEVICE_TIME, GET_CONTACTS,
        // SET_DEVICE_TIME, GET_CHANNEL × 4, battery, SYNC_NEXT_MESSAGE, then the zero-hop advert.
        #expect(h.transport.codes == [1, 22, 38, 59, 58, 5, 4, 6, 31, 31, 31, 31, 20, 10, 7])
        #expect(h.frames(38).first.map([UInt8].init) == [38, 1])
        #expect(h.frames(58).first.map([UInt8].init) == [58, 3])
        #expect(h.frames(7).first.map([UInt8].init) == [7]) // zero hop
        #expect(h.client.state == .ready)
        #expect(h.client.selfInfo?.name == "John")
        #expect(h.client.deviceInfo?.firmwareVersion == "v1.19.0-gseccore.1")
        #expect(h.client.batteryMillivolts == 3900)
        #expect(h.client.channels.count == 4)
        #expect(h.store.board(GSecCoreHex.encode(h.radio.key)) != nil)
        #expect(h.store.meta(LoRaStore.MetaKey.lastBoardKey) == GSecCoreHex.encode(h.radio.key))
    }

    @Test func secondConnectionSkipsSettingsAndAsksOnlyForNewerContacts() {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana", lastmod: 1_765_399_000)
        h.connect()
        h.disconnect()
        let mark = h.transport.sent.count
        h.connect()
        #expect(h.codes(since: mark) == [1, 22, 59, 5, 4, 6, 31, 31, 31, 31, 20, 10]) // no advert within the hour
        let getContacts = [UInt8](h.frames(4).last!)
        #expect(getContacts == RadioFrames.cat([4], RadioFrames.le32(1_765_399_000)))
    }

    @Test func aChangedContactCountMeansAFullSync() {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana", lastmod: 1_765_399_000)
        h.connect()
        h.disconnect()
        h.radio.contacts = [:] // deleted in the official app
        h.connect()
        #expect(h.frames(4).count == 3) // since, then a full one
        #expect(h.store.boardContact(boardKey: GSecCoreHex.encode(h.radio.key), publicKey: janaHex) == nil)
        #expect(h.store.contact(janaHex) != nil) // the contact stays
    }

    @Test func presetIsSetOnceWhenTheRadioDiffers() {
        let h = RadioHarness()
        h.radio.frequency = 869_525
        h.connect()
        let expected: [UInt8] = RadioFrames.cat([11], RadioFrames.le32(869_618), RadioFrames.le32(62500), [7, 5])
        #expect(h.frames(11).map([UInt8].init) == [expected])
        #expect(h.session.notice == GSecCoreL10n.tr("preset_set"))
        h.disconnect()
        h.connect()
        #expect(h.frames(11).count == 1)
    }

    @Test func aMissingResponseTimesOutAfter5SecondsAndTheQueueGoesOn() {
        let h = RadioHarness()
        h.radio.scripted[1] = [[]]
        h.connect()
        #expect(h.transport.sent.count == 1)
        h.advance(4.9)
        #expect(h.transport.sent.count == 1)
        h.advance(0.2)
        #expect(h.transport.sent[1].first == 22) // APP_START timed out, DEVICE_QUERY is next
        #expect(h.client.selfInfo == nil)
    }

    @Test func oneRequestInFlightAndMessageWaitingDrains() {
        let h = RadioHarness()
        h.connect()
        let before = h.transport.sent.count
        h.client.refreshBattery()
        h.client.refreshBattery()
        #expect(h.transport.sent.count == before + 1)
        h.run()
        #expect(h.transport.sent.count == before + 2)
        h.push(RadioFrames.messageWaiting)
        #expect(h.transport.lastCommand == 10)
    }

    @Test func linkDownFailsPendingRequests() {
        let h = RadioHarness()
        h.connect()
        var result: Result<GSecCoreSentInfo, GSecCoreClientError>?
        h.client.sendText("x", to: RadioFrames.key(1), timestamp: 1) { result = $0 }
        h.disconnect()
        #expect(result == .failure(.disconnected))
        #expect(h.client.state == .disconnected)
    }
}

// MARK: - Sending (§3.2, §3.3)

@MainActor
@Suite struct SendTests {
    func ready(flood: Bool = true) -> RadioHarness {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana", flags: 1)
        h.radio.flood = flood
        h.connect()
        return h
    }

    func send(_ h: RadioHarness, _ text: String = "Hi", to key: String = janaHex) -> LoRaMessageRecord {
        guard case .success(let message) = h.session.send(text: text, conversationID: .contact(key)) else {
            Issue.record("send failed")
            return LoRaMessageRecord(conversationID: "", isOutgoing: true, text: "", radioTimestamp: 0, displayMs: 0, state: .failed)
        }
        h.run()
        return h.store.message(id: message.id)!
    }

    @Test func deliveredByTheAck() {
        let h = ready()
        let message = send(h)
        #expect(message.state == .awaitingAck)
        #expect(message.radioTimestamp == 1_765_400_100)
        #expect(message.ackCodes == [h.radio.nextAck])
        #expect(message.dueMs == h.clock.ms + 12_000)
        let frame = [UInt8](h.frames(2).last!)
        #expect(frame[2] == 0) // attempt 0
        #expect(Array(frame[7..<13]) == Array(janaKey.prefix(6)))
        h.push(RadioFrames.confirmed(ack: h.radio.nextAck))
        let delivered = h.store.message(id: message.id)!
        #expect(delivered.state == .delivered)
        #expect(delivered.rttMs == 1200)
        #expect(delivered.dueMs == nil)
        #expect(LoRaText.state(delivered, isReady: true) == GSecCoreL10n.tr("state_delivered"))
    }

    @Test func fourAttemptsWithResetPathBeforeTheThirdThenUnconfirmed() {
        let h = ready(flood: false)
        let message = send(h)
        let firstAck = h.radio.nextAck
        h.advance(12)
        #expect(h.frames(2).count == 2)
        #expect([UInt8](h.frames(2)[1])[2] == 1)
        #expect(Array(h.frames(2)[1][3..<7]) == Array(h.frames(2)[0][3..<7])) // the same radio timestamp
        #expect(h.frames(13).isEmpty)
        h.advance(12)
        // Attempt 2 after direct attempts: RESET_PATH first (flood).
        #expect(h.frames(13).count == 1)
        #expect(Array(h.transport.codes.suffix(2)) == [13, 2])
        #expect([UInt8](h.frames(2)[2])[2] == 2)
        h.advance(12)
        #expect([UInt8](h.frames(2)[3])[2] == 3)
        #expect(h.store.message(id: message.id)?.state == .awaitingAck)
        h.advance(12)
        let unconfirmed = h.store.message(id: message.id)!
        #expect(unconfirmed.state == .unconfirmed)
        #expect(unconfirmed.ackCodes.count == 4)
        #expect(h.frames(2).count == 4)
        // A late ack of the first attempt still counts.
        h.push(RadioFrames.confirmed(ack: firstAck))
        #expect(h.store.message(id: message.id)?.state == .delivered)
    }

    @Test func noResetPathWhenTheLastAttemptWentByFlood() {
        let h = ready(flood: true)
        _ = send(h)
        h.advance(12)
        h.advance(12)
        #expect(h.frames(13).isEmpty)
    }

    @Test func retryAfterUnconfirmedStartsAgainWithTheSameTimestamp() {
        let h = ready()
        let message = send(h)
        for _ in 0..<4 { h.advance(12) }
        #expect(h.store.message(id: message.id)?.state == .unconfirmed)
        h.session.retry(messageID: message.id)
        h.run()
        let again = h.store.message(id: message.id)!
        #expect(again.state == .awaitingAck)
        #expect(again.attempt == 0)
        #expect(again.radioTimestamp == message.radioTimestamp)
        #expect(again.ackCodes.count == 5)
    }

    @Test func err2WritesTheContactAndTriesOnceMore() {
        let h = ready()
        h.radio.contacts = [:] // the board lost it, the mirror did not notice
        let message = send(h)
        #expect(Array(h.transport.codes.suffix(4)) == [2, 30, 9, 2])
        #expect(message.state == .awaitingAck)
        let written = h.radio.contacts[janaHex]
        #expect(written?.flags == 1)
        #expect(written?.lastModified == 1) // never „heard“
        #expect(written?.lastAdvert == 0)
    }

    @Test func err3WaitsTwoSecondsAndRetries() {
        let h = ready()
        h.radio.scripted[2] = [[RadioFrames.err(3)], [RadioFrames.err(3)]]
        let message = send(h)
        #expect(message.state == .sending)
        #expect(h.frames(2).count == 1)
        h.advance(2)
        #expect(h.frames(2).count == 2)
        h.advance(2)
        #expect(h.frames(2).count == 3)
        #expect(h.store.message(id: message.id)?.state == .awaitingAck)
        #expect([UInt8](h.frames(2)[2])[2] == 0) // the same attempt
    }

    @Test func oneDirectMessageAtATime() {
        let h = ready()
        let first = send(h, "one")
        let second = send(h, "two")
        #expect(h.frames(2).count == 1)
        #expect(h.store.message(id: second.id)?.state == .queued)
        #expect(second.radioTimestamp == first.radioTimestamp + 1)
        h.push(RadioFrames.confirmed(ack: first.ackCodes[0]))
        #expect(h.frames(2).count == 2)
        #expect(h.store.message(id: second.id)?.state == .awaitingAck)
    }

    @Test func queuedWithoutABoardAndSentWhenReady() {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana", flags: 1)
        guard case .success(let message) = h.session.send(text: "Hi", conversationID: .contact(janaHex)) else {
            Issue.record("send failed"); return
        }
        #expect(message.state == .queued)
        #expect(LoRaText.state(message, isReady: false) == GSecCoreL10n.tr("state_queued"))
        #expect(h.transport.sent.isEmpty)
        h.connect()
        #expect(h.store.message(id: message.id)?.state == .awaitingAck)
    }

    @Test func aResponseTimeoutPutsTheMessageBackInTheQueue() {
        let h = ready()
        h.radio.scripted[2] = [[]]
        let message = send(h)
        #expect(message.state == .sending)
        h.advance(5)
        #expect(h.store.message(id: message.id)?.state == .queued)
        h.session.wake()
        h.run()
        #expect(h.store.message(id: message.id)?.state == .awaitingAck)
        #expect([UInt8](h.frames(2).last!)[2] == 0)
    }

    @Test func theTimerRunsByTheWallClockAcrossADisconnection() {
        let h = ready()
        let message = send(h)
        h.disconnect()
        #expect(h.store.message(id: message.id)?.state == .awaitingAck) // never failed by a lost link
        h.advance(12)
        let waiting = h.store.message(id: message.id)!
        #expect(waiting.state == .queued)
        #expect(waiting.attempt == 1)
        h.connect()
        #expect(h.store.message(id: message.id)?.state == .awaitingAck)
        #expect([UInt8](h.frames(2).last!)[2] == 1)
    }

    @Test func afterARestartSendingIsQueuedAndExpiredAcksGoOn() {
        let h = ready()
        let message = send(h)
        h.clock.date += 60
        h.restart()
        let after = h.store.message(id: message.id)!
        #expect(after.state == .queued)
        #expect(after.attempt == 1)
        // An ack after the restart is still accepted.
        h.push(RadioFrames.confirmed(ack: message.ackCodes[0]))
        #expect(h.store.message(id: message.id)?.state == .delivered)
    }

    @Test func limitsAndReadOnlyConversations() {
        let h = ready()
        #expect(h.session.send(text: String(repeating: "x", count: 161), conversationID: .contact(janaHex)) == .failure(.tooLong))
        #expect(h.session.send(text: "  ", conversationID: .contact(janaHex)) == .failure(.empty))
        #expect(h.session.send(text: "x", conversationID: .pending("room:!r")) == .failure(.notWritable))
        #expect(h.session.textLimit(for: .group(GSecCoreChannels.publicSecretHex)) == 154) // "John: "
    }

    @Test func sendingMakesTheContactAFavourite() {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana", flags: 0)
        h.connect()
        _ = send(h)
        #expect(h.radio.contacts[janaHex]?.flags == 1)
        #expect(h.radio.contacts[janaHex]?.lastModified == 1_765_390_000) // the board's own record, echoed
    }

    @Test func groupMessagesGoWithoutAckIntoTheirSlot() {
        let h = RadioHarness()
        h.connect()
        guard case .added(let secret) = h.session.createPrivateGroup(name: "Cabin") else { Issue.record("group"); return }
        h.run()
        #expect(h.radio.channels[1]?.name == "Cabin")
        guard case .success(let message) = h.session.send(text: "Hi", conversationID: .group(secret)) else { Issue.record("send"); return }
        h.run()
        let frame = [UInt8](h.frames(3).last!)
        #expect(frame[2] == 1)
        #expect(Array(frame[7...]) == Array("Hi".utf8))
        #expect(h.store.message(id: message.id)?.state == .sentGroup)
        #expect(h.session.activeGroups().map(\.name).contains("Cabin"))
    }

    @Test func aGroupMessageWritesAMissingSlotFirst() {
        let h = RadioHarness()
        guard case .added(let secret) = h.session.joinHashtagGroup("Bratislava") else { Issue.record("group"); return }
        _ = h.session.send(text: "Hi", conversationID: .group(secret))
        h.connect()
        #expect(h.radio.channels[1]?.name == "#bratislava")
        #expect(h.store.messages(conversationID: "g:" + secret).first?.state == .sentGroup)
        #expect(h.store.metaList(LoRaStore.MetaKey.pendingGroups).isEmpty)
    }

    @Test func noFreeSlot() {
        let h = RadioHarness()
        for index in 1..<4 { h.radio.channels[index] = ("G\(index)", Data(repeating: UInt8(index), count: 16)) }
        h.connect()
        #expect(h.session.createPrivateGroup(name: "Cabin") == .noSlot(max: 4))
        #expect(h.session.joinHashtagGroup("two words") == .invalidName)
    }

    @Test func removingAGroupEmptiesItsSlot() {
        let h = RadioHarness()
        let secret = Data(repeating: 7, count: 16)
        h.radio.channels[2] = ("Family", secret)
        h.connect()
        h.session.removeGroup(secretHex: GSecCoreHex.encode(secret))
        h.run()
        #expect(h.radio.channels[2] == nil)
        #expect(!h.session.activeGroups().contains { $0.name == "Family" })
        #expect(h.store.group(GSecCoreHex.encode(secret)) != nil) // its messages stay
        #expect(h.store.metaList(LoRaStore.MetaKey.pendingGroupRemovals).isEmpty)
    }

    @Test func aGroupRemovedWhileDisconnectedDoesNotComeBack() {
        let h = RadioHarness()
        let secret = Data(repeating: 7, count: 16)
        let hex = GSecCoreHex.encode(secret)
        h.radio.channels[2] = ("Family", secret)
        h.connect()
        #expect(h.session.activeGroups().contains { $0.name == "Family" })
        h.disconnect()
        h.session.removeGroup(secretHex: hex)
        #expect(!h.session.activeGroups().contains { $0.name == "Family" })
        #expect(h.store.metaList(LoRaStore.MetaKey.pendingGroupRemovals) == [hex])
        h.restart() // the pending removal survives the app restarting
        h.connect()
        #expect(h.radio.channels[2] == nil)
        #expect(!h.session.activeGroups().contains { $0.name == "Family" })
        #expect(h.store.metaList(LoRaStore.MetaKey.pendingGroupRemovals).isEmpty)
        h.disconnect()
        h.connect()
        #expect(!h.session.activeGroups().contains { $0.name == "Family" })
    }

    @Test func addingARemovedGroupAgainCancelsThePendingRemoval() {
        let h = RadioHarness()
        let secret = Data(repeating: 7, count: 16)
        let hex = GSecCoreHex.encode(secret)
        h.radio.channels[2] = ("Family", secret)
        h.connect()
        h.disconnect()
        h.session.removeGroup(secretHex: hex)
        #expect(h.session.addGroup(name: "Family", secretHex: hex) == .added(secretHex: hex))
        #expect(h.store.metaList(LoRaStore.MetaKey.pendingGroupRemovals).isEmpty)
        h.connect()
        #expect(h.radio.channels[2]?.name == "Family")
        #expect(h.session.activeGroups().contains { $0.name == "Family" })
    }
}

// MARK: - Receiving (§3.4, §3.5)

@MainActor
@Suite struct ReceiveTests {
    @Test func aKnownSenderGoesToItsConversationOnce() {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana", flags: 1)
        h.connect()
        let frame = RadioFrames.contactMessageV3(prefix: janaKey, text: "Hi", timestamp: 1_765_400_000)
        h.receive([frame])
        let messages = h.store.messages(conversationID: "c:" + janaHex)
        #expect(messages.map(\.text) == ["Hi"])
        #expect(messages[0].displayMs == 1_765_400_000_000)
        #expect(messages[0].snr == 6.5)
        #expect(h.store.conversation("c:" + janaHex)?.unread == 1)
        #expect(h.store.contact(janaHex)?.heardAtMs == h.clock.ms)
        #expect(h.incoming.map(\.title) == ["📡 LoRa: Jana"])
        #expect(h.incoming.first?.conversationID == "c:" + janaHex)
        // The same message again (another path): dropped.
        h.receive([frame])
        #expect(h.store.messages(conversationID: "c:" + janaHex).count == 1)
        #expect(h.store.conversation("c:" + janaHex)?.unread == 1)
        #expect(h.incoming.count == 1)
        h.session.markRead("c:" + janaHex)
        #expect(h.store.conversation("c:" + janaHex)?.unread == 0)
    }

    @Test func implausibleSenderTimeShowsNow() {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana", flags: 1)
        h.connect()
        h.receive([RadioFrames.contactMessageV3(prefix: janaKey, text: "x", timestamp: 1_000_000)])
        #expect(h.store.messages(conversationID: "c:" + janaHex).first?.displayMs == h.clock.ms)
    }

    @Test func anUnknownSenderWaitsUntilItsAdvert() {
        let h = RadioHarness()
        h.connect()
        h.receive([RadioFrames.contactMessageV3(prefix: feroKey, text: "Hi")])
        let pending = "p:" + String(feroHex.prefix(12))
        #expect(h.store.messages(conversationID: pending).count == 1)
        #expect(h.incoming.first?.title == "📡 LoRa: " + String(feroHex.prefix(12)))
        // The board hears his advert and adds him (people only).
        h.radio.addContact(feroKey, name: "Frank", lastmod: 1_765_400_090)
        h.push(RadioFrames.pushAdvert(feroKey))
        #expect(h.store.conversation(pending) == nil)
        #expect(h.store.messages(conversationID: "c:" + feroHex).count == 1)
        #expect(h.store.contact(feroHex)?.isSaved == true)
    }

    @Test func groupMessagesSplitTheSender() throws {
        let h = RadioHarness()
        let secret = Data(repeating: 0x2b, count: 16)
        h.radio.channels[1] = ("Cabin", secret)
        h.connect()
        h.receive([RadioFrames.channelMessageV3(index: 1, text: "Frank: dinner at 7")])
        let messages = h.store.messages(conversationID: "g:" + GSecCoreHex.encode(secret))
        #expect(messages.map(\.text) == ["dinner at 7"])
        #expect(messages.first?.senderName == "Frank")
        #expect(h.incoming.map(\.title) == ["📡 Cabin: Frank"])
        h.receive([RadioFrames.channelMessageV3(index: 1, text: "Frank: dinner at 7")])
        #expect(h.store.messages(conversationID: "g:" + GSecCoreHex.encode(secret)).count == 1)
    }
}

// MARK: - Contacts, heard, network (§4)

@MainActor
@Suite struct ContactTests {
    var boardKey: String { GSecCoreHex.encode(FakeRadio().key) }

    @Test func heardComesFromTheBoardClockPlusSkew() {
        let h = RadioHarness()
        h.radio.boardTime = 1_765_400_100 - 120 // the board is 2 min behind
        h.radio.addContact(janaKey, name: "Jana", lastmod: 1_765_399_000)
        h.radio.addContact(feroKey, name: "Frank", lastmod: 1) // written by the app: never heard
        h.connect()
        #expect(h.store.contact(janaHex)?.heardAtMs == Int64(1_765_399_120_000))
        #expect(h.store.contact(feroHex)?.heardAtMs == nil)
        #expect(h.store.contact(janaHex)?.isSaved == true)
        #expect(h.store.board(boardKey)?.sinceLastmod == 1_765_399_000)
    }

    @Test func repeatersAreTheNetworkNotContacts() {
        let h = RadioHarness()
        h.radio.addContact(feroKey, name: "Hilltop", type: 2, lastmod: 1_765_399_000)
        h.connect()
        let record = h.store.contact(feroHex)
        #expect(record?.type == 2)
        #expect(record?.isSaved == false)
    }

    @Test func theSmallestHopCountWithin30Seconds() {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana", flags: 1)
        h.connect()
        func heard(hops: UInt8, snrQuarter: Int8) -> Data {
            Data([0x88, UInt8(bitPattern: snrQuarter), UInt8(bitPattern: -90), 0x11, hops] + [UInt8](repeating: 0xAA, count: Int(hops)) + Array(janaKey))
        }
        h.push(heard(hops: 3, snrQuarter: 8))
        h.push(heard(hops: 1, snrQuarter: 20))
        h.push(heard(hops: 2, snrQuarter: -4))
        #expect(h.store.contact(janaHex)?.advertHops == 1)
        #expect(h.store.contact(janaHex)?.advertSNR == 5)
        h.advance(31)
        h.push(heard(hops: 4, snrQuarter: 4))
        #expect(h.store.contact(janaHex)?.advertHops == 4)
        #expect(h.client.lastSNR == 1)
    }

    @Test func addingWithoutABoardIsWrittenLater() {
        let h = RadioHarness()
        #expect(h.session.addContact(publicKeyHex: feroHex.uppercased(), name: "Frank") == .added)
        #expect(h.session.addContact(publicKeyHex: "abc", name: "x") == .invalid)
        #expect(h.session.addContact(publicKeyHex: janaHex, name: "Hilltop", type: 2) == .infrastructure)
        #expect(h.store.metaList(LoRaStore.MetaKey.pendingContacts) == [feroHex])
        h.connect()
        #expect(h.radio.contacts[feroHex]?.flags == 1)
        #expect(h.radio.contacts[feroHex]?.name == "Frank")
        #expect(h.radio.contacts[janaHex] == nil)
        #expect(h.store.metaList(LoRaStore.MetaKey.pendingContacts).isEmpty)
    }

    @Test func aFullBoardIsShownAndClearedByARemoval() {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana")
        h.connect()
        h.radio.scripted[9] = [[RadioFrames.err(3)]]
        _ = h.session.addContact(publicKeyHex: feroHex, name: "Frank")
        h.run()
        #expect(h.session.isBoardFull)
        #expect(h.session.notice == GSecCoreL10n.tr("contact_failed"))
        h.session.removeContact(publicKey: janaHex)
        h.run()
        #expect(!h.session.isBoardFull)
        #expect(h.radio.contacts[janaHex] == nil)
        #expect(h.store.contact(janaHex)?.isSaved == false) // the record and its conversation stay
    }

    @Test func boardDeletionKeepsTheContact() {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana")
        h.connect()
        h.push(Data([0x8F]) + janaKey)
        #expect(h.store.boardContact(boardKey: boardKey, publicKey: janaHex) == nil)
        #expect(h.store.contact(janaHex) != nil)
        h.push(Data([0x90]))
        #expect(h.session.isBoardFull)
    }

    @Test func findRouteWritesTheFoundPath() {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana", flags: 1, pathLength: 0)
        h.connect()
        var text: String?
        h.session.findRoute(publicKey: janaHex) { text = $0 }
        h.run()
        #expect(Array(h.transport.codes.suffix(2)) == [13, 52])
        #expect(h.store.contact(janaHex)?.route == .unknown)
        h.push(RadioFrames.pathDiscovery(prefix: janaKey, length: 2, path: [0xAA, 0xBB]))
        #expect(text == GSecCoreL10n.tr("profile_route_found", GSecCoreL10n.plural("route_hops", 2)))
        #expect(h.radio.contacts[janaHex]?.outPathLength == 2)
        #expect(h.store.contact(janaHex)?.route == .hops(2))
    }

    @Test func findRouteGivesUpAfterTheWait() {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana", flags: 1)
        h.connect()
        var text: String?
        h.session.findRoute(publicKey: janaHex) { text = $0 }
        h.run()
        h.advance(10)
        #expect(text == GSecCoreL10n.tr("profile_route_not_found"))
    }

    @Test func renameIsLocal() {
        let h = RadioHarness()
        h.radio.addContact(janaKey, name: "Jana")
        h.connect()
        h.session.rename(publicKey: janaHex, alias: "Mom")
        #expect(h.store.contact(janaHex)?.displayName == "Mom")
        #expect(h.radio.contacts[janaHex]?.name == "Jana")
    }
}

// MARK: - Own advert (§7)

@MainActor
@Suite struct AdvertTests {
    @Test func autoAdvertAtMostHourlyAndManualAtMostEvery5Minutes() {
        let h = RadioHarness()
        h.connect()
        #expect(h.frames(7).count == 1)
        h.disconnect()
        h.connect()
        #expect(h.frames(7).count == 1)
        var results: [GSecCoreAnnounceResult] = []
        h.session.announce { results.append($0) }
        h.run()
        h.session.announce { results.append($0) }
        h.run()
        #expect(results == [.sent, .tooSoon])
        #expect(h.frames(7).last.map([UInt8].init) == [7, 1]) // flood
        h.advance(300)
        h.session.announce { results.append($0) }
        h.run()
        #expect(results.last == .sent)
        h.disconnect()
        h.advance(3600)
        h.connect()
        #expect(h.frames(7).last.map([UInt8].init) == [7])
    }

    @Test func renamingTheNodeAnnouncesIt() {
        let h = RadioHarness()
        h.connect()
        var ok: Bool?
        h.session.setNodeName("John Ridge") { ok = $0 }
        h.run()
        #expect(ok == true)
        #expect(h.frames(8).last.map { String(decoding: $0.dropFirst(), as: UTF8.self) } == "John Ridge")
        #expect(h.transport.lastCommand == 7)
    }
}

// MARK: - Cards (§8)

@MainActor
@Suite struct CardTests {
    func bridge() -> FakeBridge {
        let bridge = FakeBridge(userID: RadioHarness.me)
        bridge.rooms = [
            GSecCoreRoomInfo(roomID: "!dm", name: "Jana", isEncrypted: true, isDirect: true, otherUserID: "@jana:geopot.eu"),
            GSecCoreRoomInfo(roomID: "!plain", name: "Frank", isEncrypted: false, isDirect: true, otherUserID: "@frank:geopot.eu"),
            GSecCoreRoomInfo(roomID: "!group", name: "Family", isEncrypted: true, isDirect: false)
        ]
        bridge.names = ["@jana:geopot.eu": "Jana Novak"]
        return bridge
    }

    @Test func cardsGoOncePerKeyIntoEncryptedDMsOnly() async throws {
        let h = RadioHarness()
        let bridge = bridge()
        h.session.configure(bridge: bridge)
        h.connect()
        await h.session.sendCardsIfNeeded()
        await h.session.sendCardsIfNeeded()
        await h.session.roomOpened(roomID: "!dm")
        #expect(bridge.sentMessages.map(\.roomID) == ["!dm"])
        let card = try #require(GSecCoreCard.parse(content: bridge.sentMessages[0].content))
        #expect(card.publicKeyHex == GSecCoreHex.encode(h.radio.key))
        #expect(card.userID == RadioHarness.me)
        #expect(card.name == "John")
        // Another board: the new key goes again.
        h.disconnect()
        h.radio.key = RadioFrames.key(0x60)
        h.connect()
        await h.session.sendCardsIfNeeded()
        #expect(bridge.sentMessages.count == 2)
        #expect(await h.session.gsecDirectRooms().map(\.roomID) == ["!dm"])
        let text = await h.session.requestKeyExchange(room: bridge.rooms[0])
        #expect(text == GSecCoreL10n.tr("add_gsec_pending", "Jana Novak"))
    }

    @Test func aReceivedCardMakesALinkedFavourite() {
        let h = RadioHarness()
        h.connect()
        let card = GSecCoreCard(publicKeyHex: janaHex, name: "Jana T-LoRa", userID: "@jana:geopot.eu")
        let context = GSecCoreEventContext(roomID: "!dm", isRoomEncrypted: true, isDirectRoom: true, senderID: "@jana:geopot.eu",
                                           ownUserID: RadioHarness.me, timestamp: 5000)
        h.session.handle(card: card, context: context)
        h.run()
        let record = h.store.contact(janaHex)
        #expect(record?.isSaved == true)
        #expect(record?.gsecUserID == "@jana:geopot.eu")
        #expect(record?.gsecRoomID == "!dm")
        #expect(record?.name == "Jana T-LoRa")
        #expect(h.radio.contacts[janaHex]?.flags == 1)
        // An older card or one from another account changes nothing.
        let older = GSecCoreCard(publicKeyHex: janaHex, name: "Old", userID: "@jana:geopot.eu")
        var olderContext = context
        olderContext.timestamp = 100
        h.session.handle(card: older, context: olderContext)
        var otherAccount = context
        otherAccount.ownUserID = "@other:geopot.eu"
        h.session.handle(card: GSecCoreCard(publicKeyHex: feroHex, name: "F", userID: "@jana:geopot.eu"), context: otherAccount)
        #expect(h.store.contact(janaHex)?.gsecCardTimestamp == 5000)
        #expect(h.store.contact(feroHex) == nil)
    }
}

// MARK: - Device, account (§11)

@MainActor
@Suite struct DeviceTests {
    let device = GSecCoreDiscoveredDevice(id: UUID(), advertisedName: "gSecCore-SK Geo Blue", rssi: -60)

    @Test func lostLinkReconnectsAtOnceFailedConnectsBackOff() {
        let h = RadioHarness()
        h.session.connect(device)
        #expect(h.transport.connectCount == 1)
        #expect(h.session.rememberedDeviceName == "SK Geo Blue")
        h.connect()
        h.disconnect()
        #expect(h.transport.connectCount == 2) // at once after a lost connection
        h.disconnect()                          // the connect failed (not connected before)
        #expect(h.transport.connectCount == 2)
        h.advance(2)
        #expect(h.transport.connectCount == 3)
        h.disconnect()
        h.advance(3.9)
        #expect(h.transport.connectCount == 3)
        h.advance(0.1)
        #expect(h.transport.connectCount == 4)
    }

    @Test func pairingFailedStopsReconnectingUntilTheUserPicksTheDevice() {
        let h = RadioHarness()
        h.session.connect(device)
        h.transport.onPairingFailed?()
        #expect(h.session.isPairingFailed)
        #expect(h.defaults.bool(forKey: "gseccore.device.pairingFailed"))
        let count = h.transport.connectCount
        h.session.connectIfRemembered()
        h.advance(60)
        #expect(h.transport.connectCount == count)
        h.session.connect(device)
        #expect(!h.session.isPairingFailed)
        #expect(h.transport.connectCount == count + 1)
    }

    @Test func disconnectAndForget() {
        let h = RadioHarness()
        h.session.connect(device)
        h.connect()
        h.session.disconnect()
        let count = h.transport.connectCount
        h.advance(60)
        #expect(h.transport.connectCount == count) // “Disconnect”: no reconnection in this run
        h.session.forgetDevice()
        #expect(h.session.rememberedDeviceID == nil)
        #expect(h.transport.targetID == nil)
    }

    @Test func logoutDeletesTheAccountsLoRaData() {
        let h = RadioHarness()
        _ = h.session.addContact(publicKeyHex: janaHex, name: "Jana")
        let directory = LoRaStore.accountDirectory(userID: RadioHarness.me, base: h.root)
        #expect(FileManager.default.fileExists(atPath: directory.path))
        h.session.accountRemoved(userID: RadioHarness.me)
        #expect(h.session.store == nil)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(h.defaults.string(forKey: "gseccore.lastUserID") == nil)
    }

    @Test func aBackgroundRelaunchOpensTheLastAccount() {
        let h = RadioHarness()
        _ = h.session.addContact(publicKeyHex: janaHex, name: "Jana")
        let relaunched = RadioHarness.makeSession(transport: FakeTransport(), scheduler: h.scheduler, defaults: h.defaults, root: h.root,
                                                  clock: h.clock)
        relaunched.start(applicationSupport: h.root)
        #expect(relaunched.userID == RadioHarness.me)
        #expect(relaunched.store?.contact(janaHex)?.name == "Jana")
    }

    @Test func openingAnAccountMigratesThePhase1State() throws {
        let h = RadioHarness(open: false)
        let directory = LoRaStore.accountDirectory(userID: RadioHarness.me, base: h.root)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let json = #"{"contacts":{"@jana:geopot.eu":{"userID":"@jana:geopot.eu","publicKeyHex":"\#(janaHex)","name":"Jana","roomID":"!dm","cardTimestamp":5}},"messages":[{"id":"m1","conversation":{"room":{"_0":"!dm"}},"isOutgoing":false,"senderName":"Jana","text":"hi","date":786000000,"status":"received"}]}"#
        try Data(json.utf8).write(to: directory.appendingPathComponent("state.json"))
        h.session.open(userID: RadioHarness.me)
        #expect(h.store.messages(conversationID: "c:" + janaHex).map(\.text) == ["hi"])
        // Written onto the first board as a favourite.
        h.connect()
        #expect(h.radio.contacts[janaHex]?.flags == 1)
    }
}

@Suite struct MeshtasticNoticeTests {
    func setup(lastDeviceID: String?) throws -> (URL, UserDefaults) {
        let name = "gseccore.migration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        let support = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        let legacy = support.appendingPathComponent("gsec-lab-lora", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        var state: [String: Any] = ["messages": [], "peers": [:]]
        if let lastDeviceID { state["lastDeviceID"] = lastDeviceID }
        try JSONSerialization.data(withJSONObject: state).write(to: legacy.appendingPathComponent("lora-state.json"))
        return (support, defaults)
    }

    @Test func aPairedMeshtasticRadioShowsTheNoticeOnceAndAllOldDataGoes() throws {
        let (support, defaults) = try setup(lastDeviceID: UUID().uuidString)
        var keyDeleted = false
        #expect(GSecCoreMigration.run(applicationSupport: support, defaults: defaults) { keyDeleted = true })
        #expect(keyDeleted)
        #expect(!FileManager.default.fileExists(atPath: support.appendingPathComponent("gsec-lab-lora").path))
        defaults.set(false, forKey: GSecCoreMigration.pendingKey) // dismissed
        #expect(!GSecCoreMigration.run(applicationSupport: support, defaults: defaults) {})
    }

    @Test func noRadioNoNoticeButTheDataIsStillDeleted() throws {
        let (support, defaults) = try setup(lastDeviceID: nil)
        #expect(!GSecCoreMigration.run(applicationSupport: support, defaults: defaults) {})
        #expect(!FileManager.default.fileExists(atPath: support.appendingPathComponent("gsec-lab-lora").path))
    }
}
