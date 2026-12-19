// GSEC (LORA-PHASE2): plain view state of the LoRa screens (spec §12, mockups 01–09). The views draw only these values,
// so they render with injected state (snapshot tests); LoRaSessionState.swift maps the live session onto them.
import Foundation
import GSecCoreKit

/// The four segments of the LoRa tab.
public enum LoRaSegment: Hashable, Sendable, CaseIterable {
    case conversations
    case contacts
    case groups
    case network

    public var title: String {
        switch self {
        case .conversations: GSecCoreL10n.tr("seg_conversations")
        case .contacts: GSecCoreL10n.tr("seg_contacts")
        case .groups: GSecCoreL10n.tr("seg_groups")
        case .network: GSecCoreL10n.tr("seg_network")
        }
    }
}

/// Connection of the board, as the chip and the device screen show it.
public enum LoRaDevicePhase: Equatable, Sendable {
    case noDevice
    case connecting
    case connected
    case disconnected
    case bluetoothOff
    case pairingFailed
}

/// §12.1 the chip under the title.
public struct LoRaChipState: Equatable, Sendable {
    public var deviceName: String
    public var phase: LoRaDevicePhase

    public init(deviceName: String, phase: LoRaDevicePhase) {
        self.deviceName = deviceName
        self.phase = phase
    }

    public var text: String {
        switch phase {
        case .connected: GSecCoreL10n.tr("chip_connected", deviceName)
        case .connecting: GSecCoreL10n.tr("chip_connecting", deviceName)
        case .disconnected, .noDevice: GSecCoreL10n.tr("chip_disconnected", deviceName)
        case .bluetoothOff: GSecCoreL10n.tr("chip_bt_off")
        case .pairingFailed: GSecCoreL10n.tr("chip_pairing_failed")
        }
    }
}

/// What an avatar shows.
public enum LoRaAvatarKind: Equatable, Sendable {
    /// Initials + the 📡 badge.
    case person
    case privateGroup
    case publicGroup
    case repeater
    case roomServer
    case sensor
}

/// §12.3 a row of “Conversations” (and of “Groups”).
public struct LoRaConversationRowState: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case none
        case delivered
        case unconfirmed
        case waiting
    }

    public var id: String
    public var title: String
    public var avatar: LoRaAvatarKind
    /// The last message, already with “You: ” / “Name: ”.
    public var preview: String?
    public var status: Status
    public var time: String?
    public var unread: Int
    /// Groups: “Anyone in range can read” / “Anyone who knows the name can read”.
    public var caption: String?

    public init(id: String, title: String, avatar: LoRaAvatarKind = .person, preview: String? = nil, status: Status = .none,
                time: String? = nil, unread: Int = 0, caption: String? = nil) {
        self.id = id
        self.title = title
        self.avatar = avatar
        self.preview = preview
        self.status = status
        self.time = time
        self.unread = unread
        self.caption = caption
    }
}

/// §12.4 a person in “Contacts”, “Out of range”, “Heard nearby”.
public struct LoRaContactRowState: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    /// “3 min ago”.
    public var heard: String
    /// “direct” (green), “via 2 repeaters”, “route found…”.
    public var route: String
    public var isDirect: Bool

    public init(id: String, title: String, heard: String, route: String, isDirect: Bool = false) {
        self.id = id
        self.title = title
        self.heard = heard
        self.route = route
        self.isDirect = isDirect
    }
}

/// §12.5 a node in “Network”.
public struct LoRaNetworkRowState: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var avatar: LoRaAvatarKind
    public var detail: String
    /// Signal bars 1…3 (only directly in range).
    public var bars: Int?
    public var time: String?

    public init(id: String, title: String, avatar: LoRaAvatarKind, detail: String, bars: Int? = nil, time: String? = nil) {
        self.id = id
        self.title = title
        self.avatar = avatar
        self.detail = detail
        self.bars = bars
        self.time = time
    }
}

/// The LoRa tab.
public struct LoRaHomeState: Equatable, Sendable {
    public var chip: LoRaChipState?
    /// §12.2: no board remembered and nothing in the database.
    public var isEmpty: Bool
    public var isBoardFull: Bool
    public var conversations: [LoRaConversationRowState]
    public var contactsInRange: [LoRaContactRowState]
    public var outOfRangeCount: Int
    public var privateGroups: [LoRaConversationRowState]
    public var publicGroups: [LoRaConversationRowState]
    public var networkLastHour: [LoRaNetworkRowState]
    public var networkLastDay: [LoRaNetworkRowState]
    public var networkOlderCount: Int

    public init(chip: LoRaChipState?, isEmpty: Bool = false, isBoardFull: Bool = false, conversations: [LoRaConversationRowState] = [],
                contactsInRange: [LoRaContactRowState] = [], outOfRangeCount: Int = 0, privateGroups: [LoRaConversationRowState] = [],
                publicGroups: [LoRaConversationRowState] = [], networkLastHour: [LoRaNetworkRowState] = [],
                networkLastDay: [LoRaNetworkRowState] = [], networkOlderCount: Int = 0) {
        self.chip = chip
        self.isEmpty = isEmpty
        self.isBoardFull = isBoardFull
        self.conversations = conversations
        self.contactsInRange = contactsInRange
        self.outOfRangeCount = outOfRangeCount
        self.privateGroups = privateGroups
        self.publicGroups = publicGroups
        self.networkLastHour = networkLastHour
        self.networkLastDay = networkLastDay
        self.networkOlderCount = networkOlderCount
    }
}

/// §12.6 a message bubble.
public struct LoRaBubbleState: Identifiable, Equatable, Sendable {
    public var id: String
    public var text: String
    public var isOutgoing: Bool
    /// Groups: the (unverified) sender name of a received message.
    public var senderName: String?
    public var time: String
    /// “Delivered ✓✓”, “Sending…” …
    public var status: String?
    /// Unconfirmed / failed: red, “Retry”.
    public var isError: Bool
    /// A day header before this bubble (“Today”, “Yesterday”, “8 Dec”).
    public var dayHeader: String?

    public init(id: String, text: String, isOutgoing: Bool, senderName: String? = nil, time: String, status: String? = nil,
                isError: Bool = false, dayHeader: String? = nil) {
        self.id = id
        self.text = text
        self.isOutgoing = isOutgoing
        self.senderName = senderName
        self.time = time
        self.status = status
        self.isError = isError
        self.dayHeader = dayHeader
    }
}

/// §12.6 a conversation (person or group).
public struct LoRaConversationScreenState: Equatable, Sendable {
    public var id: String
    public var title: String
    public var avatar: LoRaAvatarKind
    public var subtitle: String
    public var bubbles: [LoRaBubbleState]
    /// Bytes a text may have (§3.6).
    public var limit: Int
    public var isWritable: Bool
    /// A public / #hashtag group not acknowledged yet: the warning dialog first.
    public var needsPublicWarning: Bool
    /// A person (the ⓘ opens the profile).
    public var contactKey: String?

    public init(id: String, title: String, avatar: LoRaAvatarKind, subtitle: String, bubbles: [LoRaBubbleState], limit: Int,
                isWritable: Bool = true, needsPublicWarning: Bool = false, contactKey: String? = nil) {
        self.id = id
        self.title = title
        self.avatar = avatar
        self.subtitle = subtitle
        self.bubbles = bubbles
        self.limit = limit
        self.isWritable = isWritable
        self.needsPublicWarning = needsPublicWarning
        self.contactKey = contactKey
    }
}

/// §12.7 the profile of a person.
public struct LoRaProfileState: Equatable, Sendable {
    public var publicKey: String
    public var title: String
    public var subtitle: String
    public var lastHeard: String
    public var route: String
    public var routeExplanation: String
    /// “SNR 6.5 dB” + level (hidden without a received message).
    public var signal: (value: String, word: String, bars: Int)?
    public var gsecUser: String?
    public var isSaved: Bool

    public init(publicKey: String, title: String, subtitle: String, lastHeard: String, route: String, routeExplanation: String,
                signal: (value: String, word: String, bars: Int)? = nil, gsecUser: String? = nil, isSaved: Bool = true) {
        self.publicKey = publicKey
        self.title = title
        self.subtitle = subtitle
        self.lastHeard = lastHeard
        self.route = route
        self.routeExplanation = routeExplanation
        self.signal = signal
        self.gsecUser = gsecUser
        self.isSaved = isSaved
    }

    public static func == (lhs: LoRaProfileState, rhs: LoRaProfileState) -> Bool {
        lhs.publicKey == rhs.publicKey && lhs.title == rhs.title && lhs.subtitle == rhs.subtitle && lhs.lastHeard == rhs.lastHeard
            && lhs.route == rhs.route && lhs.routeExplanation == rhs.routeExplanation && lhs.signal?.value == rhs.signal?.value
            && lhs.signal?.word == rhs.signal?.word && lhs.signal?.bars == rhs.signal?.bars && lhs.gsecUser == rhs.gsecUser
            && lhs.isSaved == rhs.isSaved
    }
}

/// §12.10 the “LoRa device” screen.
public struct LoRaDeviceState: Equatable, Sendable {
    public var name: String?
    public var phase: LoRaDevicePhase
    public var battery: String?
    public var reception: (word: String, bars: Int)?
    public var myName: String?
    public var radio: String?
    public var firmware: String?
    public var voltage: String?
    public var contactsCapacity: String?
    public var groupsCapacity: String?
    public var notice: String?

    public init(name: String?, phase: LoRaDevicePhase, battery: String? = nil, reception: (word: String, bars: Int)? = nil,
                myName: String? = nil, radio: String? = nil, firmware: String? = nil, voltage: String? = nil,
                contactsCapacity: String? = nil, groupsCapacity: String? = nil, notice: String? = nil) {
        self.name = name
        self.phase = phase
        self.battery = battery
        self.reception = reception
        self.myName = myName
        self.radio = radio
        self.firmware = firmware
        self.voltage = voltage
        self.contactsCapacity = contactsCapacity
        self.groupsCapacity = groupsCapacity
        self.notice = notice
    }

    public var statusText: String {
        switch phase {
        case .connected: GSecCoreL10n.tr("device_connected_bt")
        case .connecting: GSecCoreL10n.tr("device_connecting")
        case .disconnected, .noDevice: GSecCoreL10n.tr("device_disconnected")
        case .bluetoothOff: GSecCoreL10n.tr("bt_off")
        case .pairingFailed: GSecCoreL10n.tr("device_pairing_failed")
        }
    }

    public static func == (lhs: LoRaDeviceState, rhs: LoRaDeviceState) -> Bool {
        lhs.name == rhs.name && lhs.phase == rhs.phase && lhs.battery == rhs.battery && lhs.reception?.word == rhs.reception?.word
            && lhs.reception?.bars == rhs.reception?.bars && lhs.myName == rhs.myName && lhs.radio == rhs.radio
            && lhs.firmware == rhs.firmware && lhs.voltage == rhs.voltage && lhs.contactsCapacity == rhs.contactsCapacity
            && lhs.groupsCapacity == rhs.groupsCapacity && lhs.notice == rhs.notice
    }
}

/// §12.9 “Add LoRa contact”.
public struct LoRaAddState: Equatable, Sendable {
    public var heardNearby: [LoRaContactRowState]
    /// The own `meshcore://contact/add` link (nil without SELF_INFO).
    public var ownContactLink: String?
    public var isReady: Bool

    public init(heardNearby: [LoRaContactRowState] = [], ownContactLink: String? = nil, isReady: Bool = false) {
        self.heardNearby = heardNearby
        self.ownContactLink = ownContactLink
        self.isReady = isReady
    }
}

/// “Out of range” (mockup 02b).
public struct LoRaOutOfRangeState: Equatable, Sendable {
    public var rows: [LoRaContactRowState]
    /// Keys of the cleanup proposal (§4.3).
    public var cleanupKeys: [String]

    public init(rows: [LoRaContactRowState], cleanupKeys: [String] = []) {
        self.rows = rows
        self.cleanupKeys = cleanupKeys
    }
}

/// A gsec DM for “Choose from gSec contacts”.
public struct LoRaGsecRoomState: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}
