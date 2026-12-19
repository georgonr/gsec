// GSEC (LORA-CORE): frame encode / decode, byte for byte against the layouts in MyMesh.cpp.
import Foundation
@testable import GSecCoreKit
import Testing

@Suite struct CommandEncodingTests {
    @Test func appStartIsCodeSevenReservedBytesAndTheAppName() {
        #expect([UInt8](GSecCoreCommands.appStart()) == [0x01, 0, 0, 0, 0, 0, 0, 0, 0x70, 0x73, 0x73, 0x74])
    }

    @Test func deviceQueryAsksForProtocolVersion3() {
        #expect([UInt8](GSecCoreCommands.deviceQuery()) == [0x16, 0x03])
    }

    @Test func setDeviceTimeIsLittleEndianEpoch() {
        #expect([UInt8](GSecCoreCommands.setDeviceTime(0x6939_5A80)) == [0x06, 0x80, 0x5A, 0x39, 0x69])
    }

    @Test func simpleRequests() {
        #expect([UInt8](GSecCoreCommands.getBatteryAndStorage()) == [20])
        #expect([UInt8](GSecCoreCommands.getContacts()) == [4])
        #expect([UInt8](GSecCoreCommands.getChannel(3)) == [31, 3])
        #expect([UInt8](GSecCoreCommands.syncNextMessage()) == [10])
    }

    @Test func setChannelIsFiftyBytesWithPaddedName() {
        let secret = Data((1...16).map { UInt8($0) })
        let frame = [UInt8](GSecCoreCommands.setChannel(index: 2, name: "Rodina", secret: secret))
        #expect(frame.count == 50)
        #expect(Array(frame[0..<2]) == [32, 2])
        #expect(Array(frame[2..<8]) == Array("Rodina".utf8))
        #expect(frame[8..<34].allSatisfy { $0 == 0 })
        #expect(Array(frame[34..<50]) == Array(secret))
    }

    @Test func clearingAChannelIsEmptyNameAndZeroSecret() {
        let frame = [UInt8](GSecCoreCommands.setChannel(index: 5, name: "", secret: Data(count: 16)))
        let expected = RadioFrames.cat([32, 5], [UInt8](repeating: 0, count: 48))
        #expect(frame == expected)
    }

    @Test func channelNameIsCutTo31BytesWithoutBreakingACharacter() {
        let name = String(repeating: "ü", count: 20) // 40 bytes
        let frame = [UInt8](GSecCoreCommands.setChannel(index: 0, name: name, secret: Data(count: 16)))
        let nameField = Array(frame[2..<34])
        let used = nameField.prefix { $0 != 0 }
        #expect(used.count == 30)
        #expect(String(decoding: used, as: UTF8.self) == String(repeating: "ü", count: 15))
        #expect(nameField[31] == 0)
    }

    @Test func setRadioParamsCarriesKHzAndHz() {
        let withoutRepeat = RadioFrames.cat([11], RadioFrames.le32(869_618), RadioFrames.le32(62500), [7, 5])
        #expect([UInt8](GSecCorePreset.command(keepingRepeat: nil)) == withoutRepeat)
        // No repeat byte even for a radio with repeat on: the firmware rejects repeat on 869.618 MHz.
        #expect([UInt8](GSecCorePreset.command(keepingRepeat: true)) == withoutRepeat)
        #expect([UInt8](GSecCorePreset.command(keepingRepeat: false)).count == 11)
    }

    @Test func writeContactIsTheFull148ByteLayout() {
        let key = RadioFrames.key(0x10)
        let contact = GSecCoreCommands.newContact(publicKey: key, name: "Jana")
        let frame = [UInt8](GSecCoreCommands.writeContact(contact))
        #expect(frame.count == 1 + 32 + 3 + 64 + 32 + 4 + 4 + 4 + 4)
        #expect(frame[0] == 9)
        #expect(Array(frame[1..<33]) == Array(key))
        #expect(Array(frame[33..<36]) == [1, 1, 0xFF]) // chat, favourite, unknown path (flood)
        #expect(frame[36..<100].allSatisfy { $0 == 0 })
        #expect(Array(frame[100..<104]) == Array("Jana".utf8))
        #expect(frame[104..<132].allSatisfy { $0 == 0 })
        #expect(Array(frame[132..<136]) == [0, 0, 0, 0])       // last_advert 0 (§1.5)
        #expect(Array(frame[144..<148]) == [1, 0, 0, 0])       // lastmod 1: never „heard“ (§4.2)
        // An echo write keeps the board's own fields.
        var echo = contact
        echo.lastAdvert = 0x01020304
        echo.lastModified = 0x0A0B0C0D
        let echoFrame = [UInt8](GSecCoreCommands.writeContact(echo))
        #expect(Array(echoFrame[132..<136]) == [4, 3, 2, 1])
        #expect(Array(echoFrame[144..<148]) == [0x0D, 0x0C, 0x0B, 0x0A])
        let secret = GSecCoreChannels.publicSecret
        #expect(GSecCoreFrameDecoder.decode(RadioFrames.channelInfo(index: 0, name: "Public", secret: secret))
            == .channelInfo(GSecCoreChannelSlot(index: 0, name: "Public", secret: secret)))
        let empty = GSecCoreChannelSlot(index: 3, name: "", secret: Data(count: 16))
        #expect(empty.isEmpty)
    }

    @Test func batteryLogAndSimpleFrames() {
        #expect(GSecCoreFrameDecoder.decode(RadioFrames.battery(4012)) == .batteryAndStorage(millivolts: 4012, usedKB: 10, totalKB: 100))
        #expect(GSecCoreFrameDecoder.decode(Data([0x88, UInt8(bitPattern: -20), UInt8(bitPattern: -97), 0x11])) == .pushLogRxData(snr: -5, rssi: -97, raw: Data([0x11])))
        #expect(GSecCoreFrameDecoder.decode(RadioFrames.ok) == .ok)
        #expect(GSecCoreFrameDecoder.decode(RadioFrames.err(2)) == .error(code: 2))
        #expect(GSecCoreFrameDecoder.decode(RadioFrames.noMoreMessages) == .noMoreMessages)
        #expect(GSecCoreFrameDecoder.decode(RadioFrames.messageWaiting) == .pushMessageWaiting)
        #expect(GSecCoreFrameDecoder.decode(RadioFrames.contactsStart(3)) == .contactsStart(count: 3))
        #expect(GSecCoreFrameDecoder.decode(Data()) == nil)
        #expect(GSecCoreFrameDecoder.decode(Data([5, 1])) == nil) // truncated self info
    }
}
