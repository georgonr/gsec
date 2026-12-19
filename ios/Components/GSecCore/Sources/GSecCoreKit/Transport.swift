// GSEC (LORA-CORE): what the session needs from the Bluetooth transport (CoreBluetooth in GSecCoreUI, a fake in tests),
// the scan list (spec §1) and the migration from Meshtastic (spec §9).
import Foundation
import Security

public enum GSecCoreLinkState: Equatable, Sendable {
    case disconnected
    /// Connecting, discovering, subscribing (the system asks for the PIN here the first time).
    case connecting
    /// Notifications on the TX characteristic are on: frames can flow.
    case connected
}

public enum GSecCoreBluetoothState: Equatable, Sendable {
    case unknown
    case poweredOn
    case poweredOff
    case unauthorized
    case unsupported
}

public struct GSecCoreDiscoveredDevice: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var advertisedName: String
    public var rssi: Int

    public init(id: UUID, advertisedName: String, rssi: Int) {
        self.id = id
        self.advertisedName = advertisedName
        self.rssi = rssi
    }

    /// The BLE name prefix of gSecCore firmware; scanning shows only these devices.
    public static let gSecCorePrefix = "gSecCore-"

    public var isGSecCore: Bool { advertisedName.hasPrefix(Self.gSecCorePrefix) }
    public var isAccepted: Bool { isGSecCore }

    /// The advertised name without the prefix.
    public var displayName: String {
        guard isGSecCore else { return advertisedName }
        let rest = String(advertisedName.dropFirst(Self.gSecCorePrefix.count))
        return rest.isEmpty ? advertisedName : rest
    }
}

public enum GSecCoreScanList {
    /// Only gSecCore devices (BLE name `gSecCore-…`), in the order first seen (rows never jump).
    public static func visible(_ devices: [GSecCoreDiscoveredDevice]) -> [GSecCoreDiscoveredDevice] {
        devices.filter(\.isAccepted)
    }
}

@MainActor
public protocol GSecCoreTransport: AnyObject {
    var onFrame: ((Data) -> Void)? { get set }
    var onLinkState: ((GSecCoreLinkState) -> Void)? { get set }
    var onBluetoothState: ((GSecCoreBluetoothState) -> Void)? { get set }
    /// All devices seen by the current scan, in the order first seen.
    var onDiscovered: (([GSecCoreDiscoveredDevice]) -> Void)? { get set }
    /// The peripheral to connect to (remembered identifier).
    var targetID: UUID? { get set }
    /// §11: the PIN prompt was cancelled, the bond is gone, or TX notifications failed 3× in one connection.
    var onPairingFailed: (() -> Void)? { get set }

    func startScan()
    func stopScan()
    func connect()
    func disconnect()
    func send(_ frame: Data)
}

// MARK: - Migration from Meshtastic

/// The firmware and this module were renamed to gSecCore (BLE prefix `gSecCore-`). Builds before the rename kept the
/// remembered board and the LoRa databases under the old name; this moves them once so nothing is lost on update.
/// The old names below are kept only for this one-time move.
public enum GSecCoreRenameMigration {
    static let legacyKeyPrefix = "gcore."
    static let legacyDirectoryName = "gcore"

    public static func run(defaults: UserDefaults, storeRoot: URL) {
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix(legacyKeyPrefix) {
            let newKey = "gseccore." + key.dropFirst(legacyKeyPrefix.count)
            if defaults.object(forKey: newKey) == nil { defaults.set(value, forKey: newKey) }
            defaults.removeObject(forKey: key)
        }
        let legacy = storeRoot.deletingLastPathComponent().appendingPathComponent(legacyDirectoryName, isDirectory: true)
        let fileManager = FileManager.default
        guard legacy.standardizedFileURL != storeRoot.standardizedFileURL,
              fileManager.fileExists(atPath: legacy.path), !fileManager.fileExists(atPath: storeRoot.path) else { return }
        do {
            try fileManager.moveItem(at: legacy, to: storeRoot)
            gSecCoreLog.info("LoRa data moved to the gSecCore folder")
        } catch {
            gSecCoreLog.error("Moving the LoRa data to the gSecCore folder failed")
        }
    }
}

public enum GSecCoreMigration {
    public static let pendingKey = "gseccore.migration.pending"
    /// Where the Meshtastic layer (GsecLab) kept its state: Application Support/gsec-lab-lora/lora-state.json.
    public static let legacyDirectoryName = "gsec-lab-lora"

    /// Detects the old Meshtastic data. If a radio was paired (the persisted `lastDeviceID`), the notice is flagged
    /// pending (shown once); then all old LoRa data — cards, peers, conversations, the radio id, the X25519 key — is
    /// deleted. Returns whether the notice is pending.
    @discardableResult
    public static func run(applicationSupport: URL, defaults: UserDefaults, deleteLegacyKey: () -> Void = deleteLegacyKeychainItem) -> Bool {
        let directory = applicationSupport.appendingPathComponent(legacyDirectoryName, isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) {
            if hadPairedRadio(stateURL: directory.appendingPathComponent("lora-state.json")) {
                defaults.set(true, forKey: pendingKey)
            }
            try? FileManager.default.removeItem(at: directory)
            deleteLegacyKey()
            gSecCoreLog.info("Old Meshtastic LoRa data deleted")
        }
        return defaults.bool(forKey: pendingKey)
    }

    public static func hadPairedRadio(stateURL: URL) -> Bool {
        guard let data = try? Data(contentsOf: stateURL),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let deviceID = object["lastDeviceID"] as? String else { return false }
        return !deviceID.isEmpty
    }

    /// The old X25519 key of the gsec lab LoRa encryption (Keychain, service "<bundle id>.lora").
    public static func deleteLegacyKeychainItem() {
        let service = (Bundle.main.bundleIdentifier ?? "eu.geopot.gsec") + ".lora"
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service]
        SecItemDelete(query as CFDictionary)
    }
}
