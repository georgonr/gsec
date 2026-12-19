// GSEC (LORA-CORE): test doubles — a transport that records frames, a manual clock / scheduler, a Matrix bridge, and
// radio frames built byte by byte like MyMesh.cpp writes them.
import Foundation
@testable import GSecCoreKit

/// The phone clock of a test (moved by the scheduler).
final class TestClock: @unchecked Sendable {
    var date: Date
    init(_ date: Date = Date(timeIntervalSince1970: 1_765_400_100)) { self.date = date }
    var ms: Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded(.down)) }
}

@MainActor
final class FakeTransport: GSecCoreTransport {
    var onFrame: ((Data) -> Void)?
    var onLinkState: ((GSecCoreLinkState) -> Void)?
    var onBluetoothState: ((GSecCoreBluetoothState) -> Void)?
    var onDiscovered: (([GSecCoreDiscoveredDevice]) -> Void)?
    var onPairingFailed: (() -> Void)?
    var targetID: UUID?
    var sent: [Data] = []
    /// Frames the fake radio has not answered yet (see `RadioHarness.run`).
    var unanswered: [Data] = []
    var connectCount = 0
    var disconnectCount = 0

    func startScan() {}
    func stopScan() {}
    func connect() { connectCount += 1; onLinkState?(.connecting) }
    func disconnect() { disconnectCount += 1; onLinkState?(.disconnected) }
    func send(_ frame: Data) { sent.append(frame); unanswered.append(frame) }

    /// The radio answers.
    func reply(_ frame: Data) { onFrame?(frame) }

    var lastCommand: UInt8? { sent.last?.first }
    var codes: [UInt8] { sent.map { $0.first ?? 0 } }
}

@MainActor
final class ManualScheduler: GSecCoreScheduling {
    private struct Item { let id: Int; let fireAt: TimeInterval; let action: @MainActor @Sendable () -> Void }
    private var items: [Item] = []
    private var nextID = 0
    private var cancelled = Set<Int>()
    private(set) var time: TimeInterval = 0
    let clock: TestClock
    /// After every fired timer (the fake radio answers what the timer sent).
    var onFired: (() -> Void)?

    init(clock: TestClock = TestClock()) { self.clock = clock }

    func after(_ seconds: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> GSecCoreCancellable {
        nextID += 1
        let id = nextID
        items.append(Item(id: id, fireAt: time + seconds, action: action))
        let box = CancelBox(scheduler: self, id: id)
        return GSecCoreCancellable { box.cancel() }
    }

    func cancel(_ id: Int) { cancelled.insert(id) }

    func advance(by seconds: TimeInterval) {
        let target = time + seconds
        while let next = items.filter({ $0.fireAt <= target && !cancelled.contains($0.id) }).min(by: { $0.fireAt < $1.fireAt }) {
            items.removeAll { $0.id == next.id }
            clock.date += next.fireAt - time
            time = next.fireAt
            next.action()
            onFired?()
        }
        clock.date += target - time
        time = target
    }
}

/// A gSecCore board in memory: answers every command like MyMesh.cpp (contacts table, channel slots, a message queue,
/// acks). `scripted` overrides the answers of one command code (consumed in order; `[]` = no answer → timeout).
@MainActor
final class FakeRadio {
    var key = RadioFrames.key(0x40)
    var name = "John"
    var frequency: UInt32 = 869_618
    var manualAdd: UInt8 = 1
    var autoadd: UInt8 = 0x03
    var boardTime: UInt32 = 1_765_400_100
    var maxChannels: UInt8 = 4
    var channels: [Int: (name: String, secret: Data)] = [0: ("Public", GSecCoreChannels.publicSecret)]
    var contacts: [String: GSecCoreContact] = [:]
    var inbox: [Data] = []
    var nextAck: UInt32 = 0x1000
    var suggestedTimeout: UInt32 = 10_000
    var flood = true
    var scripted: [UInt8: [[Data]]] = [:]
    var batteryMillivolts: UInt16 = 3900

    func addContact(_ key: Data, name: String, type: UInt8 = 1, flags: UInt8 = 0, pathLength: UInt8 = 0xFF, lastmod: UInt32 = 1_765_390_000) {
        contacts[GSecCoreHex.encode(key)] = GSecCoreContact(publicKey: key, type: type, flags: flags, outPathLength: pathLength,
                                                            outPath: Data(), name: name, lastAdvert: lastmod, latitude: 0, longitude: 0,
                                                            lastModified: lastmod)
    }

    static func frame(_ contact: GSecCoreContact, code: UInt8 = 3) -> Data {
        RadioFrames.contact(code: code, key: contact.publicKey, name: contact.name, type: contact.type, flags: contact.flags,
                            pathLength: contact.outPathLength, lastAdvert: contact.lastAdvert, lastmod: contact.lastModified)
    }

    func answer(_ frame: Data) -> [Data] {
        guard let code = frame.first else { return [] }
        if var queue = scripted[code], !queue.isEmpty {
            let answer = queue.removeFirst()
            scripted[code] = queue
            return answer
        }
        let bytes = [UInt8](frame)
        switch code {
        case 1: return [RadioFrames.selfInfo(key: key, name: name, freq: frequency, manualAdd: manualAdd)]
        case 22: return [RadioFrames.deviceInfo(maxChannels: maxChannels)]
        case 11: frequency = 869_618; return [RadioFrames.ok]
        case 38: manualAdd = bytes.count > 1 ? bytes[1] : 0; return [RadioFrames.ok]
        case 59: return [RadioFrames.autoadd(autoadd)]
        case 58: autoadd = bytes.count > 1 ? bytes[1] : 0; return [RadioFrames.ok]
        case 5: return [RadioFrames.time(boardTime)]
        case 6: return [RadioFrames.ok]
        case 4:
            let since = bytes.count >= 5 ? UInt32(bytes[1]) | UInt32(bytes[2]) << 8 | UInt32(bytes[3]) << 16 | UInt32(bytes[4]) << 24 : 0
            let all = contacts.values.sorted { $0.publicKeyHex < $1.publicKeyHex }
            let newer = all.filter { $0.lastModified > since }
            let mostRecent = all.map(\.lastModified).max() ?? 0
            return [RadioFrames.contactsStart(UInt32(all.count))] + newer.map { Self.frame($0) } + [RadioFrames.endOfContacts(mostRecent: mostRecent)]
        case 31:
            let index = Int(bytes[1])
            guard index < Int(maxChannels) else { return [RadioFrames.err(2)] }
            let slot = channels[index] ?? ("", Data(count: 16))
            return [RadioFrames.channelInfo(index: UInt8(index), name: slot.name, secret: slot.secret)]
        case 32:
            let index = Int(bytes[1])
            let name = String(decoding: bytes[2..<34].prefix { $0 != 0 }, as: UTF8.self)
            let secret = Data(bytes[34..<50])
            channels[index] = secret.allSatisfy { $0 == 0 } ? nil : (name, secret)
            return [RadioFrames.ok]
        case 20: return [RadioFrames.battery(batteryMillivolts)]
        case 10: return inbox.isEmpty ? [RadioFrames.noMoreMessages] : [inbox.removeFirst()]
        case 7, 8, 18: return [RadioFrames.ok]
        case 30:
            let hex = GSecCoreHex.encode(Data(bytes[1..<33]))
            return [contacts[hex].map { Self.frame($0) } ?? RadioFrames.err(2)]
        case 9:
            let key = Data(bytes[1..<33])
            let name = String(decoding: bytes[100..<132].prefix { $0 != 0 }, as: UTF8.self)
            func u32(_ at: Int) -> UInt32 { UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24 }
            contacts[GSecCoreHex.encode(key)] = GSecCoreContact(publicKey: key, type: bytes[33], flags: bytes[34], outPathLength: bytes[35],
                                                                outPath: Data(), name: name, lastAdvert: u32(132), latitude: 0, longitude: 0,
                                                                lastModified: u32(144))
            return [RadioFrames.ok]
        case 15:
            contacts[GSecCoreHex.encode(Data(bytes[1..<33]))] = nil
            return [RadioFrames.ok]
        case 13: return [RadioFrames.ok]
        case 2:
            let prefix = GSecCoreHex.encode(Data(bytes[7..<13]))
            guard contacts.keys.contains(where: { $0.hasPrefix(prefix) }) else { return [RadioFrames.err(2)] }
            nextAck += 1
            return [RadioFrames.sent(ack: nextAck, timeout: suggestedTimeout, flood: flood)]
        case 3: return [RadioFrames.ok]
        case 52:
            nextAck += 1
            return [RadioFrames.sent(ack: nextAck, timeout: 8000, flood: true)]
        default: return [RadioFrames.err(1)]
        }
    }
}

/// Cancels on the main actor (GSecCoreCancellable's closure is @Sendable).
final class CancelBox: @unchecked Sendable {
    weak var scheduler: ManualScheduler?
    let id: Int
    init(scheduler: ManualScheduler, id: Int) { self.scheduler = scheduler; self.id = id }
    func cancel() { MainActor.assumeIsolated { scheduler?.cancel(id) } }
}

@MainActor
final class FakeBridge: GSecCoreMatrixBridge {
    let userID: String
    var rooms: [GSecCoreRoomInfo] = []
    var sentMessages: [(roomID: String, content: [String: Any])] = []
    var names: [String: String] = [:]

    init(userID: String) { self.userID = userID }

    func cardRooms(limit: Int) async -> [GSecCoreRoomInfo] { Array(rooms.filter { $0.isDirect && $0.isEncrypted }.prefix(limit)) }
    func roomInfo(roomID: String) async -> GSecCoreRoomInfo? { rooms.first { $0.roomID == roomID } }
    func sendMessage(contentJSON: String, roomID: String) async -> Bool {
        sentMessages.append((roomID, GSecCoreJSON.object(contentJSON) ?? [:]))
        return true
    }
    func displayName(userID: String) -> String? { names[userID] }
    func roomName(roomID: String) -> String? { rooms.first { $0.roomID == roomID }?.name }
}

/// Radio frames as MyMesh.cpp writes them.
enum RadioFrames {
    /// Concatenation without long `+` chains (they time out the type checker inside #expect).
    static func cat(_ parts: [UInt8]...) -> [UInt8] { parts.flatMap { $0 } }
    static func le32(_ value: UInt32) -> [UInt8] { (0..<4).map { UInt8((value >> UInt32(8 * $0)) & 0xFF) } }
    static func field(_ string: String, size: Int) -> [UInt8] {
        let bytes = Array(string.utf8.prefix(size - 1))
        return bytes + [UInt8](repeating: 0, count: size - bytes.count)
    }

    static func key(_ seed: UInt8) -> Data { Data((0..<32).map { seed &+ UInt8($0) }) }

    static func selfInfo(key: Data, name: String = "John", freq: UInt32 = 869_618, bw: UInt32 = 62500, sf: UInt8 = 7, cr: UInt8 = 5,
                         manualAdd: UInt8 = 1) -> Data {
        var bytes: [UInt8] = [5, 1, 22, 22]
        bytes += key
        bytes += le32(0) + le32(0)        // lat, lon
        bytes += [0, 0, 0, manualAdd]     // multi_acks, advert_loc_policy, telemetry, manual_add_contacts
        bytes += le32(freq) + le32(bw) + [sf, cr]
        bytes += Array(name.utf8)
        return Data(bytes)
    }

    static func deviceInfo(maxChannels: UInt8 = 4, repeat clientRepeat: UInt8 = 0) -> Data {
        var bytes: [UInt8] = [13, 14, 50, maxChannels]
        bytes += [0x40, 0xE2, 0x01, 0x00] // BLE PIN 123456 — must be skipped
        bytes += field("10 Dec 2026", size: 12)
        bytes += field("Heltec V2", size: 40)
        bytes += field("v1.19.0-gseccore.1", size: 20)
        bytes += [clientRepeat, 0]
        return Data(bytes)
    }

    static func contact(code: UInt8 = 3, key: Data, name: String, type: UInt8 = 1, flags: UInt8 = 0, pathLength: UInt8 = 0xFF,
                        lastAdvert: UInt32 = 1_765_390_000, lastmod: UInt32? = nil) -> Data {
        var bytes: [UInt8] = [code]
        bytes += key
        bytes += [type, flags, pathLength]
        bytes += [UInt8](repeating: 0, count: 64)
        bytes += field(name, size: 32)
        bytes += le32(lastAdvert) + le32(0) + le32(0) + le32(lastmod ?? lastAdvert)
        return Data(bytes)
    }

    static func autoadd(_ config: UInt8 = 0x03) -> Data { Data([25, config, 0]) }
    static func time(_ seconds: UInt32) -> Data { Data([9] + le32(seconds)) }
    static func endOfContacts(mostRecent: UInt32) -> Data { Data([4] + le32(mostRecent)) }
    static func pushAdvert(_ key: Data) -> Data { Data([0x80]) + key }
    static func pathDiscovery(prefix: Data, length: UInt8, path: [UInt8]) -> Data {
        Data([0x8D, 0] + Array(prefix.prefix(6)) + [length] + path + [0])
    }

    static func channelInfo(index: UInt8, name: String, secret: Data) -> Data {
        Data([18, index] + field(name, size: 32) + Array(secret))
    }

    static let ok = Data([0])
    static func err(_ code: UInt8 = 2) -> Data { Data([1, code]) }
    static let noMoreMessages = Data([10])
    static let messageWaiting = Data([0x83])
    static func battery(_ millivolts: UInt16) -> Data { Data([12, UInt8(millivolts & 0xFF), UInt8(millivolts >> 8)] + le32(10) + le32(100)) }
    static func contactsStart(_ count: UInt32) -> Data { Data([2] + le32(count)) }
    static let endOfContacts = Data([4] + le32(0))
    static func sent(ack: UInt32, timeout: UInt32 = 8000, flood: Bool = true) -> Data { Data([6, flood ? 1 : 0] + le32(ack) + le32(timeout)) }
    static func confirmed(ack: UInt32) -> Data { Data([0x82] + le32(ack) + le32(1200)) }

    static func contactMessageV3(prefix: Data, text: String, snrQuarter: Int8 = 26, timestamp: UInt32 = 1_765_400_000) -> Data {
        Data([16, UInt8(bitPattern: snrQuarter), 0, 0] + Array(prefix.prefix(6)) + [0xFF, 0] + le32(timestamp) + Array(text.utf8))
    }

    static func channelMessageV3(index: UInt8, text: String, snrQuarter: Int8 = -8, timestamp: UInt32 = 1_765_400_000) -> Data {
        Data([17, UInt8(bitPattern: snrQuarter), 0, 0, index, 2, 0] + le32(timestamp) + Array(text.utf8))
    }
}
