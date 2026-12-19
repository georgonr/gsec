// GSEC (LORA-CORE): MeshCore companion protocol codes (examples/companion_radio/MyMesh.cpp, FIRMWARE_VER_CODE 14).
import Foundation

/// Command codes (app → radio, first byte of a frame written to the RX characteristic).
public enum GSecCoreCommand: UInt8, Sendable {
    case appStart = 1
    case sendTextMessage = 2
    case sendChannelTextMessage = 3
    case getContacts = 4
    case getDeviceTime = 5
    case setDeviceTime = 6
    case sendSelfAdvert = 7
    case setAdvertName = 8
    case addUpdateContact = 9
    case syncNextMessage = 10
    case setRadioParams = 11
    case resetPath = 13
    case removeContact = 15
    case exportContact = 17
    case importContact = 18
    case getBatteryAndStorage = 20
    case deviceQuery = 22
    case getContactByKey = 30
    case getChannel = 31
    case setChannel = 32
    case setOtherParams = 38
    case getAdvertPath = 42
    case sendPathDiscoveryRequest = 52
    case setAutoaddConfig = 58
    case getAutoaddConfig = 59
}

/// Response codes (radio → app, < 0x80).
public enum GSecCoreResponseCode: UInt8, Sendable {
    case ok = 0
    case err = 1
    case contactsStart = 2
    case contact = 3
    case endOfContacts = 4
    case selfInfo = 5
    case sent = 6
    case contactMessage = 7
    case channelMessage = 8
    case currentTime = 9
    case noMoreMessages = 10
    case exportContact = 11
    case batteryAndStorage = 12
    case deviceInfo = 13
    case disabled = 15
    case contactMessageV3 = 16
    case channelMessageV3 = 17
    case channelInfo = 18
    case advertPath = 22
    case autoaddConfig = 25
    case channelDataReceived = 27
}

/// Push codes (radio → app, ≥ 0x80, may arrive at any time).
public enum GSecCorePushCode: UInt8, Sendable {
    case advert = 0x80
    case pathUpdated = 0x81
    case sendConfirmed = 0x82
    case messageWaiting = 0x83
    case logRxData = 0x88
    case newAdvert = 0x8A
    case pathDiscoveryResponse = 0x8D
    case contactDeleted = 0x8F
    case contactsFull = 0x90
}

/// `ERR_CODE_*` of a `RESP_CODE_ERR` frame.
public enum GSecCoreErrorCode: UInt8, Sendable {
    case unsupportedCommand = 1
    case notFound = 2
    case tableFull = 3
    case badState = 4
    case fileIOError = 5
    case illegalArgument = 6
}

/// Firmware limits used by the app.
public enum GSecCoreLimits {
    /// `MAX_TEXT_LEN` (10 × CIPHER_BLOCK_SIZE) in BaseChatMesh.h: longer direct texts are refused by the radio.
    public static let maxTextBytes = 160
    /// Channel names are 32-byte NUL-terminated fields.
    public static let maxNameBytes = 31
    public static let publicKeyBytes = 32
    public static let pubKeyPrefixBytes = 6
    public static let channelSecretBytes = 16
    /// `MAX_PATH_SIZE` in MeshCore.h (the out_path field of a contact frame).
    public static let maxPathBytes = 64
    /// `out_path_len` of a contact whose route is unknown (flood).
    public static let outPathUnknown: UInt8 = 0xFF
    /// `ADV_TYPE_CHAT`.
    public static let contactTypeChat: UInt8 = 1
    /// `autoadd_config` gsec sets (§4.3): bit 0 = overwrite the oldest non-favourite contact when full, bit 1 = add
    /// people (type 1) automatically.
    public static let autoaddConfig: UInt8 = 0x03
    /// The protocol version the app understands (sent with CMD_DEVICE_QUERY; ≥ 3 gives the V3 message frames).
    public static let appProtocolVersion: UInt8 = 3
}
