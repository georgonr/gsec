// GSEC (LORA-CORE): frame encoding (commands) and decoding (responses and pushes), byte for byte as in
// examples/companion_radio/MyMesh.cpp (handleCmdFrame, writeContactRespFrame, queueMessage, onChannelMessageRecv,
// processAck, logRxRaw). All integers are little-endian. Over BLE one write / notification is exactly one frame.
import Foundation

// MARK: - Models

/// RESP_CODE_SELF_INFO — reply to CMD_APP_START.
public struct GSecCoreSelfInfo: Equatable, Sendable {
    public var advertType: UInt8
    public var txPowerDbm: UInt8
    public var maxTxPowerDbm: UInt8
    public var publicKey: Data
    public var latitude: Int32
    public var longitude: Int32
    /// SELF_INFO[47]: 1 = the board adds contacts only as the app says (spec §1.2).
    public var manualAddContacts: UInt8
    /// `_prefs.freq * 1000` — kHz (869.618 MHz → 869618).
    public var frequencyKHz: UInt32
    /// `_prefs.bw * 1000` — Hz (62.5 kHz → 62500).
    public var bandwidthHz: UInt32
    public var spreadingFactor: UInt8
    public var codingRate: UInt8
    public var name: String

    public var publicKeyHex: String { GSecCoreHex.encode(publicKey) }

    public init(advertType: UInt8 = 1, txPowerDbm: UInt8 = 0, maxTxPowerDbm: UInt8 = 0, publicKey: Data, latitude: Int32 = 0,
                longitude: Int32 = 0, manualAddContacts: UInt8 = 1, frequencyKHz: UInt32, bandwidthHz: UInt32, spreadingFactor: UInt8,
                codingRate: UInt8, name: String) {
        self.advertType = advertType
        self.txPowerDbm = txPowerDbm
        self.maxTxPowerDbm = maxTxPowerDbm
        self.publicKey = publicKey
        self.latitude = latitude
        self.longitude = longitude
        self.manualAddContacts = manualAddContacts
        self.frequencyKHz = frequencyKHz
        self.bandwidthHz = bandwidthHz
        self.spreadingFactor = spreadingFactor
        self.codingRate = codingRate
        self.name = name
    }
}

/// RESP_CODE_DEVICE_INFO — reply to CMD_DEVICE_QUERY. The BLE PIN in bytes 4…7 is skipped on purpose (never kept).
public struct GSecCoreDeviceInfo: Equatable, Sendable {
    public var firmwareVersionCode: UInt8
    public var maxContacts: Int?
    public var maxChannels: Int?
    public var buildDate: String?
    public var manufacturer: String?
    public var firmwareVersion: String?
    /// v9+: client repeat enabled (kept when the radio preset is set).
    public var clientRepeat: Bool?
}

/// A contact on the radio (RESP_CODE_CONTACT, PUSH_CODE_NEW_ADVERT).
public struct GSecCoreContact: Equatable, Sendable, Codable, Identifiable {
    public var publicKey: Data
    public var type: UInt8
    public var flags: UInt8
    /// 0xFF = unknown route (flood); otherwise bits 0…5 are the hop count, bits 6…7 the hash size − 1.
    public var outPathLength: UInt8
    /// The meaningful bytes of out_path (`(len & 63) × ((len >> 6) + 1)`), empty for an unknown route.
    public var outPath: Data
    public var name: String
    /// Their board's clock: never shown, echoed back on an update (spec §1.5).
    public var lastAdvert: UInt32
    public var latitude: Int32
    public var longitude: Int32
    /// Our board's clock.
    public var lastModified: UInt32

    public var id: String { publicKeyHex }
    public var publicKeyHex: String { GSecCoreHex.encode(publicKey) }

    /// Hops of the known route; nil = unknown route (flood).
    public var hops: Int? {
        outPathLength == GSecCoreLimits.outPathUnknown ? nil : Int(outPathLength & 63)
    }

    public init(publicKey: Data, type: UInt8 = GSecCoreLimits.contactTypeChat, flags: UInt8 = 0,
                outPathLength: UInt8 = GSecCoreLimits.outPathUnknown, outPath: Data = Data(), name: String, lastAdvert: UInt32,
                latitude: Int32 = 0, longitude: Int32 = 0, lastModified: UInt32 = 0) {
        self.publicKey = publicKey
        self.type = type
        self.flags = flags
        self.outPathLength = outPathLength
        self.outPath = outPath
        self.name = name
        self.lastAdvert = lastAdvert
        self.latitude = latitude
        self.longitude = longitude
        self.lastModified = lastModified
    }
}

/// A channel slot (RESP_CODE_CHANNEL_INFO).
public struct GSecCoreChannelSlot: Equatable, Sendable, Identifiable {
    public var index: Int
    public var name: String
    public var secret: Data

    public var id: Int { index }
    public var secretHex: String { GSecCoreHex.encode(secret) }
    /// An empty slot: empty name and an all-zero secret.
    public var isEmpty: Bool { name.isEmpty && secret.allSatisfy { $0 == 0 } }

    public init(index: Int, name: String, secret: Data) {
        self.index = index
        self.name = name
        self.secret = secret
    }
}

/// RESP_CODE_SENT — reply to CMD_SEND_TXT_MSG.
public struct GSecCoreSentInfo: Equatable, Sendable {
    public var isFlood: Bool
    public var expectedAck: UInt32
    public var suggestedTimeoutMs: UInt32
}

/// A received direct message (RESP_CODE_CONTACT_MSG_RECV / _V3).
public struct GSecCoreContactMessage: Equatable, Sendable {
    public var senderPrefix: Data
    public var pathLength: UInt8
    public var textType: UInt8
    public var senderTimestamp: UInt32
    public var text: String
    /// V3 only: SNR in dB.
    public var snr: Double?
}

/// A received channel message (RESP_CODE_CHANNEL_MSG_RECV / _V3). The text is "<node name>: <text>".
public struct GSecCoreChannelMessage: Equatable, Sendable {
    /// 0xFF (as sent by the radio) when the channel is not in a slot any more.
    public var channelIndex: UInt8
    public var pathLength: UInt8
    public var textType: UInt8
    public var senderTimestamp: UInt32
    public var text: String
    public var snr: Double?
}

/// Everything the radio can send.
public enum GSecCoreFrame: Equatable, Sendable {
    case ok
    case error(code: UInt8?)
    case disabled
    case contactsStart(count: UInt32)
    case contact(GSecCoreContact)
    case endOfContacts(lastModified: UInt32)
    case selfInfo(GSecCoreSelfInfo)
    case sent(GSecCoreSentInfo)
    case contactMessage(GSecCoreContactMessage)
    case channelMessage(GSecCoreChannelMessage)
    case noMoreMessages
    case batteryAndStorage(millivolts: UInt16, usedKB: UInt32?, totalKB: UInt32?)
    case deviceInfo(GSecCoreDeviceInfo)
    case channelInfo(GSecCoreChannelSlot)
    case currentTime(UInt32)
    /// RESP_CODE_EXPORT_CONTACT: a raw signed advert packet.
    case exportContact(Data)
    /// RESP_CODE_AUTOADD_CONFIG.
    case autoaddConfig(config: UInt8, maxHops: UInt8?)
    /// A response this app does not use (code kept for request matching).
    case otherResponse(code: UInt8)

    // Pushes (≥ 0x80)
    case pushAdvert(publicKey: Data)
    case pushPathUpdated(publicKey: Data)
    case pushSendConfirmed(ack: UInt32, roundTripMs: UInt32)
    case pushMessageWaiting
    /// Every received packet before it is processed (F11). `raw` is never logged.
    case pushLogRxData(snr: Double, rssi: Int, raw: Data)
    /// PUSH 0x8D: the answer to SEND_PATH_DISCOVERY_REQ (the contact is not updated by the board, F9).
    case pushPathDiscovery(prefix: Data, outPathLength: UInt8, outPath: Data)
    case pushNewAdvert(GSecCoreContact)
    case pushContactDeleted(publicKey: Data)
    case pushContactsFull
    case otherPush(code: UInt8)

    public var isPush: Bool {
        switch self {
        case .pushAdvert, .pushPathUpdated, .pushSendConfirmed, .pushMessageWaiting, .pushLogRxData, .pushNewAdvert,
             .pushContactDeleted, .pushContactsFull, .pushPathDiscovery, .otherPush:
            true
        default:
            false
        }
    }
}

// MARK: - Commands

public enum GSecCoreCommands {
    /// CMD_APP_START: code, 7 reserved bytes, app name.
    public static func appStart(appName: String = "gsec") -> Data {
        var writer = ByteWriter()
        writer.u8(GSecCoreCommand.appStart.rawValue)
        writer.bytes(Data(repeating: 0, count: 7))
        writer.bytes(Data(appName.utf8))
        return writer.data
    }

    /// CMD_DEVICE_QUERY: code, the protocol version the app understands.
    public static func deviceQuery(appVersion: UInt8 = GSecCoreLimits.appProtocolVersion) -> Data {
        Data([GSecCoreCommand.deviceQuery.rawValue, appVersion])
    }

    /// CMD_SET_DEVICE_TIME: code, UTC epoch seconds.
    public static func setDeviceTime(_ epochSeconds: UInt32) -> Data {
        var writer = ByteWriter()
        writer.u8(GSecCoreCommand.setDeviceTime.rawValue)
        writer.u32(epochSeconds)
        return writer.data
    }

    public static func getBatteryAndStorage() -> Data { Data([GSecCoreCommand.getBatteryAndStorage.rawValue]) }

    /// CMD_GET_CONTACTS without the optional `since` (all contacts).
    public static func getContacts() -> Data { Data([GSecCoreCommand.getContacts.rawValue]) }

    /// CMD_GET_CONTACTS with `since`: only records with `lastmod > since` (0 = all).
    public static func getContacts(since: UInt32) -> Data {
        guard since > 0 else { return getContacts() }
        var writer = ByteWriter()
        writer.u8(GSecCoreCommand.getContacts.rawValue)
        writer.u32(since)
        return writer.data
    }

    /// CMD_GET_CONTACT_BY_KEY.
    public static func getContactByKey(_ publicKey: Data) -> Data {
        var writer = ByteWriter()
        writer.u8(GSecCoreCommand.getContactByKey.rawValue)
        writer.fixed(publicKey, size: GSecCoreLimits.publicKeyBytes)
        return writer.data
    }

    public static func getDeviceTime() -> Data { Data([GSecCoreCommand.getDeviceTime.rawValue]) }

    /// CMD_SEND_SELF_ADVERT: `07` = zero-hop (nearby), `07 01` = flood (the whole network).
    public static func sendSelfAdvert(flood: Bool) -> Data {
        flood ? Data([GSecCoreCommand.sendSelfAdvert.rawValue, 1]) : Data([GSecCoreCommand.sendSelfAdvert.rawValue])
    }

    /// CMD_SET_ADVERT_NAME: at most 31 UTF-8 bytes.
    public static func setAdvertName(_ name: String) -> Data {
        Data([GSecCoreCommand.setAdvertName.rawValue]) + Data(GSecCoreText.truncateUTF8(name, maxBytes: GSecCoreLimits.maxNameBytes).utf8)
    }

    public static func removeContact(_ publicKey: Data) -> Data {
        var writer = ByteWriter()
        writer.u8(GSecCoreCommand.removeContact.rawValue)
        writer.fixed(publicKey, size: GSecCoreLimits.publicKeyBytes)
        return writer.data
    }

    public static func resetPath(_ publicKey: Data) -> Data {
        var writer = ByteWriter()
        writer.u8(GSecCoreCommand.resetPath.rawValue)
        writer.fixed(publicKey, size: GSecCoreLimits.publicKeyBytes)
        return writer.data
    }

    /// CMD_EXPORT_CONTACT: own signed advert (nil) or the stored advert of a contact.
    public static func exportContact(_ publicKey: Data?) -> Data {
        var writer = ByteWriter()
        writer.u8(GSecCoreCommand.exportContact.rawValue)
        if let publicKey { writer.fixed(publicKey, size: GSecCoreLimits.publicKeyBytes) }
        return writer.data
    }

    /// CMD_IMPORT_CONTACT: a raw signed advert packet (processed by the board like a received advert).
    public static func importContact(_ packet: Data) -> Data {
        Data([GSecCoreCommand.importContact.rawValue]) + packet
    }

    /// CMD_SET_OTHER_PARAMS with exactly 2 bytes: only `manual_add_contacts = 1` (3+ bytes would overwrite telemetry,
    /// location and multi-ack).
    public static func setManualAddContacts() -> Data { Data([GSecCoreCommand.setOtherParams.rawValue, 1]) }

    /// CMD_SET_AUTOADD_CONFIG without the optional max_hops byte.
    public static func setAutoaddConfig(_ config: UInt8 = GSecCoreLimits.autoaddConfig) -> Data {
        Data([GSecCoreCommand.setAutoaddConfig.rawValue, config])
    }

    public static func getAutoaddConfig() -> Data { Data([GSecCoreCommand.getAutoaddConfig.rawValue]) }

    /// CMD_SEND_PATH_DISCOVERY_REQ: code, 0 (must be 0), pubkey.
    public static func sendPathDiscovery(_ publicKey: Data) -> Data {
        var writer = ByteWriter()
        writer.u8(GSecCoreCommand.sendPathDiscoveryRequest.rawValue)
        writer.u8(0)
        writer.fixed(publicKey, size: GSecCoreLimits.publicKeyBytes)
        return writer.data
    }

    /// CMD_ADD_UPDATE_CONTACT, the full 148-byte frame: pubkey, type, flags, out_path_len, out_path (64), name (32),
    /// last_advert, lat, lon, lastmod. The app always sends lastmod, so its own write is never taken as „heard“ (§4.2).
    public static func writeContact(_ contact: GSecCoreContact) -> Data {
        var writer = ByteWriter()
        writer.u8(GSecCoreCommand.addUpdateContact.rawValue)
        writer.fixed(contact.publicKey, size: GSecCoreLimits.publicKeyBytes)
        writer.u8(contact.type)
        writer.u8(contact.flags)
        writer.u8(contact.outPathLength)
        writer.fixed(contact.outPathLength == GSecCoreLimits.outPathUnknown ? Data() : contact.outPath, size: GSecCoreLimits.maxPathBytes)
        writer.fixed(Data(GSecCoreText.truncateUTF8(contact.name, maxBytes: GSecCoreLimits.maxNameBytes).utf8), size: 32)
        writer.u32(contact.lastAdvert)
        writer.i32(contact.latitude)
        writer.i32(contact.longitude)
        writer.u32(contact.lastModified)
        return writer.data
    }

    /// A new contact written by the app (§4.3): favourite, unknown route, last_advert 0, lastmod 1.
    public static func newContact(publicKey: Data, name: String, type: UInt8 = GSecCoreLimits.contactTypeChat) -> GSecCoreContact {
        GSecCoreContact(publicKey: publicKey, type: type, flags: 0x01, outPathLength: GSecCoreLimits.outPathUnknown,
                        name: GSecCoreText.truncateUTF8(name, maxBytes: GSecCoreLimits.maxNameBytes), lastAdvert: 0,
                        latitude: 0, longitude: 0, lastModified: 1)
    }

    public static func getChannel(_ index: UInt8) -> Data { Data([GSecCoreCommand.getChannel.rawValue, index]) }

    /// CMD_SET_CHANNEL: code, index, name (32 bytes, NUL padded), 16-byte secret. Empty name + zero secret clears it.
    public static func setChannel(index: UInt8, name: String, secret: Data) -> Data {
        var writer = ByteWriter()
        writer.u8(GSecCoreCommand.setChannel.rawValue)
        writer.u8(index)
        writer.fixed(Data(GSecCoreText.truncateUTF8(name, maxBytes: GSecCoreLimits.maxNameBytes).utf8), size: 32)
        writer.fixed(secret, size: GSecCoreLimits.channelSecretBytes)
        return writer.data
    }

    public static func syncNextMessage() -> Data { Data([GSecCoreCommand.syncNextMessage.rawValue]) }

    /// CMD_SET_RADIO_PARAMS: code, freq (kHz) u32, bw (Hz) u32, sf, cr [, client repeat]. The firmware sets repeat to
    /// off when the byte is missing, so a radio with repeat on gets it back (`clientRepeat: true`).
    public static func setRadioParams(frequencyKHz: UInt32, bandwidthHz: UInt32, spreadingFactor: UInt8, codingRate: UInt8,
                                      clientRepeat: Bool? = nil) -> Data {
        var writer = ByteWriter()
        writer.u8(GSecCoreCommand.setRadioParams.rawValue)
        writer.u32(frequencyKHz)
        writer.u32(bandwidthHz)
        writer.u8(spreadingFactor)
        writer.u8(codingRate)
        if let clientRepeat { writer.u8(clientRepeat ? 1 : 0) }
        return writer.data
    }

    /// CMD_SEND_TXT_MSG: code, txt_type (0 plain), attempt, timestamp, 6-byte pubkey prefix, UTF-8 text.
    public static func sendTextMessage(text: String, recipientPrefix: Data, timestamp: UInt32, attempt: UInt8 = 0) -> Data {
        var writer = ByteWriter()
        writer.u8(GSecCoreCommand.sendTextMessage.rawValue)
        writer.u8(0)
        writer.u8(attempt)
        writer.u32(timestamp)
        writer.fixed(recipientPrefix, size: GSecCoreLimits.pubKeyPrefixBytes)
        writer.bytes(Data(text.utf8))
        return writer.data
    }

    /// CMD_SEND_CHANNEL_TXT_MSG: code, txt_type (0 plain), channel index, timestamp, UTF-8 text.
    public static func sendChannelTextMessage(text: String, channelIndex: UInt8, timestamp: UInt32) -> Data {
        var writer = ByteWriter()
        writer.u8(GSecCoreCommand.sendChannelTextMessage.rawValue)
        writer.u8(0)
        writer.u8(channelIndex)
        writer.u32(timestamp)
        writer.bytes(Data(text.utf8))
        return writer.data
    }
}

// MARK: - Decoding

public enum GSecCoreFrameDecoder {
    /// Decodes one frame; nil for an empty or truncated frame.
    public static func decode(_ data: Data) -> GSecCoreFrame? {
        var reader = ByteReader(data)
        guard let code = reader.u8() else { return nil }
        if code >= 0x80 { return decodePush(code: code, reader: &reader) }
        guard let response = GSecCoreResponseCode(rawValue: code) else { return .otherResponse(code: code) }
        switch response {
        case .ok:
            return .ok
        case .err:
            return .error(code: reader.u8())
        case .disabled:
            return .disabled
        case .contactsStart:
            return reader.u32().map { .contactsStart(count: $0) }
        case .contact:
            return contact(&reader).map { .contact($0) }
        case .endOfContacts:
            return .endOfContacts(lastModified: reader.u32() ?? 0)
        case .selfInfo:
            return selfInfo(&reader).map { .selfInfo($0) }
        case .sent:
            guard let flood = reader.u8(), let ack = reader.u32(), let timeout = reader.u32() else { return nil }
            return .sent(GSecCoreSentInfo(isFlood: flood == 1, expectedAck: ack, suggestedTimeoutMs: timeout))
        case .contactMessage:
            return contactMessage(&reader, snr: nil).map { .contactMessage($0) }
        case .contactMessageV3:
            guard let snr = reader.i8(), reader.data(2) != nil else { return nil }
            return contactMessage(&reader, snr: Double(snr) / 4).map { .contactMessage($0) }
        case .channelMessage:
            return channelMessage(&reader, snr: nil).map { .channelMessage($0) }
        case .channelMessageV3:
            guard let snr = reader.i8(), reader.data(2) != nil else { return nil }
            return channelMessage(&reader, snr: Double(snr) / 4).map { .channelMessage($0) }
        case .noMoreMessages:
            return .noMoreMessages
        case .currentTime:
            return reader.u32().map { .currentTime($0) }
        case .batteryAndStorage:
            guard let millivolts = reader.u16() else { return nil }
            return .batteryAndStorage(millivolts: millivolts, usedKB: reader.u32(), totalKB: reader.u32())
        case .deviceInfo:
            return deviceInfo(&reader).map { .deviceInfo($0) }
        case .channelInfo:
            guard let index = reader.u8(), let nameField = reader.data(32), let secret = reader.data(16) else { return nil }
            return .channelInfo(GSecCoreChannelSlot(index: Int(index), name: GSecCoreText.decodeCString(nameField), secret: secret))
        case .exportContact:
            return .exportContact(reader.rest())
        case .autoaddConfig:
            guard let config = reader.u8() else { return nil }
            return .autoaddConfig(config: config, maxHops: reader.u8())
        case .advertPath:
            return .otherResponse(code: code)
        case .channelDataReceived:
            return .otherResponse(code: code)
        }
    }

    private static func decodePush(code: UInt8, reader: inout ByteReader) -> GSecCoreFrame? {
        guard let push = GSecCorePushCode(rawValue: code) else { return .otherPush(code: code) }
        switch push {
        case .advert:
            return reader.data(GSecCoreLimits.publicKeyBytes).map { .pushAdvert(publicKey: $0) }
        case .pathUpdated:
            return reader.data(GSecCoreLimits.publicKeyBytes).map { .pushPathUpdated(publicKey: $0) }
        case .sendConfirmed:
            guard let ack = reader.u32() else { return nil }
            return .pushSendConfirmed(ack: ack, roundTripMs: reader.u32() ?? 0)
        case .messageWaiting:
            return .pushMessageWaiting
        case .logRxData:
            guard let snr = reader.i8(), let rssi = reader.i8() else { return nil }
            return .pushLogRxData(snr: Double(snr) / 4, rssi: Int(rssi), raw: reader.rest())
        case .pathDiscoveryResponse:
            guard reader.u8() != nil, let prefix = reader.data(GSecCoreLimits.pubKeyPrefixBytes), let length = reader.u8() else { return nil }
            let count = length == GSecCoreLimits.outPathUnknown ? 0 : LoRaRules.pathBytes(length)
            guard let path = reader.data(min(count, GSecCoreLimits.maxPathBytes)) else { return nil }
            return .pushPathDiscovery(prefix: prefix, outPathLength: length, outPath: path)
        case .newAdvert:
            return contact(&reader).map { .pushNewAdvert($0) }
        case .contactDeleted:
            return reader.data(GSecCoreLimits.publicKeyBytes).map { .pushContactDeleted(publicKey: $0) }
        case .contactsFull:
            return .pushContactsFull
        }
    }

    /// writeContactRespFrame after the code: pubkey, type, flags, out_path_len, out_path (64), name (32),
    /// last_advert, lat, lon, lastmod.
    private static func contact(_ reader: inout ByteReader) -> GSecCoreContact? {
        guard let key = reader.data(GSecCoreLimits.publicKeyBytes), let type = reader.u8(), let flags = reader.u8(),
              let pathLength = reader.u8(), let pathField = reader.data(GSecCoreLimits.maxPathBytes),
              let nameField = reader.data(32), let lastAdvert = reader.u32() else { return nil }
        let latitude = reader.i32() ?? 0
        let longitude = reader.i32() ?? 0
        let lastModified = reader.u32() ?? 0
        let path = pathLength == GSecCoreLimits.outPathUnknown ? Data() : pathField.prefix(min(LoRaRules.pathBytes(pathLength), 64))
        return GSecCoreContact(publicKey: key, type: type, flags: flags, outPathLength: pathLength, outPath: Data(path),
                               name: GSecCoreText.decodeCString(nameField), lastAdvert: lastAdvert, latitude: latitude,
                               longitude: longitude, lastModified: lastModified)
    }

    private static func selfInfo(_ reader: inout ByteReader) -> GSecCoreSelfInfo? {
        guard let type = reader.u8(), let txPower = reader.u8(), let maxTxPower = reader.u8(),
              let key = reader.data(GSecCoreLimits.publicKeyBytes), let lat = reader.i32(), let lon = reader.i32(),
              reader.data(3) != nil, // multi_acks, advert_loc_policy, telemetry modes
              let manualAdd = reader.u8(),
              let frequency = reader.u32(), let bandwidth = reader.u32(), let sf = reader.u8(), let cr = reader.u8() else {
            return nil
        }
        let name = GSecCoreText.decodeCString(reader.rest())
        return GSecCoreSelfInfo(advertType: type, txPowerDbm: txPower, maxTxPowerDbm: maxTxPower, publicKey: key,
                                latitude: lat, longitude: lon, manualAddContacts: manualAdd, frequencyKHz: frequency, bandwidthHz: bandwidth,
                                spreadingFactor: sf, codingRate: cr, name: name)
    }

    private static func deviceInfo(_ reader: inout ByteReader) -> GSecCoreDeviceInfo? {
        guard let versionCode = reader.u8() else { return nil }
        var info = GSecCoreDeviceInfo(firmwareVersionCode: versionCode)
        guard let maxContactsHalf = reader.u8(), let maxChannels = reader.u8() else { return info }
        info.maxContacts = Int(maxContactsHalf) * 2
        info.maxChannels = Int(maxChannels)
        guard reader.data(4) != nil else { return info } // BLE PIN: skipped, never kept or logged
        info.buildDate = reader.cString(size: 12)
        info.manufacturer = reader.cString(size: 40)
        info.firmwareVersion = reader.cString(size: 20)
        info.clientRepeat = reader.u8().map { $0 != 0 }
        return info
    }

    private static func contactMessage(_ reader: inout ByteReader, snr: Double?) -> GSecCoreContactMessage? {
        guard let prefix = reader.data(GSecCoreLimits.pubKeyPrefixBytes), let pathLength = reader.u8(),
              let textType = reader.u8(), let timestamp = reader.u32() else { return nil }
        if textType == 2 { _ = reader.data(4) } // TXT_TYPE_SIGNED_PLAIN: 4-byte sender prefix before the text
        return GSecCoreContactMessage(senderPrefix: prefix, pathLength: pathLength, textType: textType,
                                      senderTimestamp: timestamp, text: GSecCoreText.decodeCString(reader.rest()), snr: snr)
    }

    private static func channelMessage(_ reader: inout ByteReader, snr: Double?) -> GSecCoreChannelMessage? {
        guard let index = reader.u8(), let pathLength = reader.u8(), let textType = reader.u8(), let timestamp = reader.u32() else {
            return nil
        }
        return GSecCoreChannelMessage(channelIndex: index, pathLength: pathLength, textType: textType,
                                      senderTimestamp: timestamp, text: GSecCoreText.decodeCString(reader.rest()), snr: snr)
    }
}
