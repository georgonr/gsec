// GSEC (LORA-CORE, LORA-PHASE2): CoreBluetooth transport for the MeshCore companion protocol — Nordic UART service: the
// app writes frames to RX (6e400002), the board notifies frames on TX (6e400003); one write / notification = one frame.
// Background (spec §11.1): the app has the `bluetooth-central` mode; the central has a restore identifier
// („eu.geopot.gsec.lora.central“) and is created at launch when a board is remembered or iOS relaunched the app for
// Bluetooth; a notification, a connection or a disconnection wakes the app for ~10 s, which runs in a background task.
// After a disconnection `connect` is called again at once (it never times out). Pairing: the board requires an
// authenticated bond (PIN); a cancelled PIN prompt / a removed bond / TX notifications failing 3× in one connection stop
// the automatic reconnection (“Pairing failed”). Never logs frames (no PIN of DEVICE_INFO, no raw 0x88).
@preconcurrency import CoreBluetooth
import Foundation
import GSecCoreKit
#if canImport(UIKit)
import UIKit
#endif

@MainActor
public final class GSecCoreBLETransport: NSObject, GSecCoreTransport {
    public static let serviceUUID = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    public static let rxUUID = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
    public static let txUUID = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")
    public static let restoreIdentifier = "eu.geopot.gsec.lora.central"
    /// §11: three failed TX subscriptions within one connection mean the pairing failed.
    static let maxSubscribeFailures = 3
    static let subscribeRetryDelays: [TimeInterval] = [10, 20]

    public static let shared = GSecCoreBLETransport()

    public var onFrame: ((Data) -> Void)?
    public var onLinkState: ((GSecCoreLinkState) -> Void)?
    public var onBluetoothState: ((GSecCoreBluetoothState) -> Void)?
    public var onDiscovered: (([GSecCoreDiscoveredDevice]) -> Void)?
    public var onPairingFailed: (() -> Void)?
    /// The app was woken by the board (connection): the session checks its timers and queue.
    public var onWake: (() -> Void)?
    public var targetID: UUID?

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var rx: CBCharacteristic?
    private var tx: CBCharacteristic?
    private var wantScan = false
    private var wantConnect = false
    private var subscribeFailures = 0
    private var discovered: [UUID: GSecCoreDiscoveredDevice] = [:]
    private var discoveryOrder: [UUID] = []
    #if canImport(UIKit)
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var backgroundEnd: Task<Void, Never>?
    #endif

    override public init() {
        super.init()
    }

    /// At launch (`didFinishLaunching`): the central is created at once when a board is remembered or iOS relaunched the
    /// app for Bluetooth, so state restoration works. Otherwise lazily (creating it asks for the permission).
    public func activateAtLaunch(hasRememberedDevice: Bool, launchedForBluetooth: Bool) {
        if hasRememberedDevice || launchedForBluetooth { ensureCentral() }
    }

    private func ensureCentral() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionRestoreIdentifierKey: Self.restoreIdentifier,
                                             CBCentralManagerOptionShowPowerAlertKey: false])
    }

    // MARK: Scanning

    public func startScan() {
        wantScan = true
        discovered = [:]
        discoveryOrder = []
        onDiscovered?([])
        ensureCentral()
        if central?.state == .poweredOn {
            central?.scanForPeripherals(withServices: [Self.serviceUUID], options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        }
    }

    public func stopScan() {
        wantScan = false
        central?.stopScan()
    }

    private func ingest(id: UUID, name: String, rssi: Int) {
        if discovered[id] == nil { discoveryOrder.append(id) }
        let previous = discovered[id]
        discovered[id] = GSecCoreDiscoveredDevice(id: id, advertisedName: name, rssi: rssi)
        if previous?.advertisedName != name || previous == nil {
            onDiscovered?(discoveryOrder.compactMap { discovered[$0] })
        }
    }

    // MARK: Connection

    public func connect() {
        wantConnect = true
        ensureCentral()
        onLinkState?(.connecting)
        guard central?.state == .poweredOn else { return } // continues in centralManagerDidUpdateState
        connectTarget()
    }

    private func connectTarget() {
        guard let central, let id = targetID else {
            onLinkState?(.disconnected)
            return
        }
        if let peripheral, peripheral.identifier == id {
            switch peripheral.state {
            case .connected:
                if tx == nil || !(tx?.isNotifying ?? false) { peripheral.discoverServices([Self.serviceUUID]) }
                return
            case .connecting:
                return
            default:
                break
            }
        }
        guard let known = central.retrievePeripherals(withIdentifiers: [id]).first else {
            // Not known to iOS any more: scan and connect when it shows up.
            central.scanForPeripherals(withServices: [Self.serviceUUID], options: nil)
            return
        }
        peripheral = known
        known.delegate = self
        // iOS keeps the connect request open (no timeout) until the board is in range, also in the background.
        central.connect(known, options: nil)
    }

    public func disconnect() {
        wantConnect = false
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        rx = nil
        tx = nil
        onLinkState?(.disconnected)
    }

    public func send(_ frame: Data) {
        guard let peripheral, let rx else { return }
        peripheral.writeValue(frame, for: rx, type: .withResponse)
    }

    private func subscribe() {
        guard let peripheral, let tx else { return }
        peripheral.setNotifyValue(true, for: tx)
    }

    static func describe(_ state: CBManagerState) -> GSecCoreBluetoothState {
        switch state {
        case .poweredOn: .poweredOn
        case .poweredOff: .poweredOff
        case .unauthorized: .unauthorized
        case .unsupported: .unsupported
        default: .unknown
        }
    }

    /// A bond the board no longer has: no PIN prompt comes, pairing must start again.
    nonisolated static func isBondRemoved(_ error: Error?) -> Bool {
        guard let error = error as NSError? else { return false }
        return error.domain == CBErrorDomain && error.code == CBError.peerRemovedPairingInformation.rawValue
    }

    /// The errors of a cancelled PIN prompt or a bond the board no longer has.
    nonisolated static func isPairingError(_ error: Error?) -> Bool {
        guard let error = error as NSError? else { return false }
        if error.domain == CBATTErrorDomain {
            return error.code == CBATTError.insufficientAuthentication.rawValue || error.code == CBATTError.insufficientEncryption.rawValue
        }
        if error.domain == CBErrorDomain {
            return error.code == CBError.peerRemovedPairingInformation.rawValue
        }
        return false
    }

    // MARK: Background (§11)

    /// Keeps the app running for a few seconds after a wake-up (frames, connection), so the queue is drained and stored.
    private func keepAwake() {
        #if canImport(UIKit)
        guard UIApplication.shared.applicationState != .active else { return }
        if backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "gsec LoRa") { [weak self] in
                MainActor.assumeIsolated { self?.endBackgroundTask() }
            }
        }
        backgroundEnd?.cancel()
        backgroundEnd = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.endBackgroundTask()
        }
        #endif
    }

    private func endBackgroundTask() {
        #if canImport(UIKit)
        backgroundEnd?.cancel()
        backgroundEnd = nil
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
        #endif
    }
}

extension GSecCoreBLETransport: CBCentralManagerDelegate {
    nonisolated public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated {
            onBluetoothState?(Self.describe(state))
            guard state == .poweredOn else {
                if peripheral != nil || wantConnect {
                    rx = nil
                    tx = nil
                    onLinkState?(.disconnected)
                }
                return
            }
            if wantScan { startScan() }
            if wantConnect || targetID != nil { connectTarget() }
        }
    }

    /// iOS relaunched the app for Bluetooth: take over the peripheral it kept.
    nonisolated public func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        nonisolated(unsafe) let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]) ?? []
        MainActor.assumeIsolated {
            keepAwake()
            guard let restoredPeripheral = restored.first(where: { targetID == nil || $0.identifier == targetID }) ?? restored.first else { return }
            peripheral = restoredPeripheral
            restoredPeripheral.delegate = self
            if targetID == nil { targetID = restoredPeripheral.identifier }
            wantConnect = true
            if restoredPeripheral.state == .connected {
                // Services and notifications again if they are not on (frames flow once TX notifies).
                let service = restoredPeripheral.services?.first { $0.uuid == Self.serviceUUID }
                let characteristics = service?.characteristics ?? []
                rx = characteristics.first { $0.uuid == Self.rxUUID }
                tx = characteristics.first { $0.uuid == Self.txUUID }
                if let tx, tx.isNotifying, rx != nil {
                    onLinkState?(.connected)
                } else if service != nil, tx != nil {
                    subscribe()
                } else {
                    restoredPeripheral.discoverServices([Self.serviceUUID])
                }
            }
            // Otherwise the pending connect stays (iOS keeps it).
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                           advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let id = peripheral.identifier
        let rssi = RSSI.intValue
        MainActor.assumeIsolated {
            if wantScan { ingest(id: id, name: name, rssi: rssi) }
            if wantConnect, self.peripheral == nil, id == targetID {
                if !wantScan { central.stopScan() }
                self.peripheral = peripheral
                peripheral.delegate = self
                central.connect(peripheral, options: nil)
            }
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            keepAwake()
            subscribeFailures = 0
            peripheral.discoverServices([Self.serviceUUID])
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let pairing = Self.isBondRemoved(error)
        MainActor.assumeIsolated {
            gSecCoreLog.error("BLE connect failed")
            self.peripheral = nil
            onLinkState?(.disconnected)
            if pairing { onPairingFailed?() }
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let pairing = Self.isBondRemoved(error)
        MainActor.assumeIsolated {
            keepAwake()
            rx = nil
            tx = nil
            onLinkState?(.disconnected) // the session asks for the connection again at once
            if pairing { onPairingFailed?() }
        }
    }
}

extension GSecCoreBLETransport: CBPeripheralDelegate {
    nonisolated public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let service = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID }) else {
                gSecCoreLog.error("BLE: no Nordic UART service")
                central?.cancelPeripheralConnection(peripheral)
                return
            }
            peripheral.discoverCharacteristics([Self.rxUUID, Self.txUUID], for: service)
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            for characteristic in service.characteristics ?? [] {
                if characteristic.uuid == Self.rxUUID { rx = characteristic }
                if characteristic.uuid == Self.txUUID { tx = characteristic }
            }
            guard rx != nil, tx != nil else {
                gSecCoreLog.error("BLE: RX / TX characteristic missing")
                central?.cancelPeripheralConnection(peripheral)
                return
            }
            // The first access to the encrypted characteristic: iOS asks for the PIN here the first time.
            subscribe()
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                                       error: Error?) {
        let isNotifying = characteristic.isNotifying
        let failed = error != nil || !isNotifying
        MainActor.assumeIsolated {
            guard characteristic.uuid == Self.txUUID else { return }
            if isNotifying, !failed {
                subscribeFailures = 0
                onLinkState?(.connected)
                onWake?()
                return
            }
            // iOS answers „insufficient authentication“ while its PIN prompt is still open: the attempts are spread over
            // the 30 s the prompt gives (retry after 10 s and 20 s); the third failure in a row ends it.
            subscribeFailures += 1
            if subscribeFailures >= Self.maxSubscribeFailures {
                gSecCoreLog.error("BLE: pairing failed")
                onPairingFailed?()
                return
            }
            let delay = Self.subscribeRetryDelays[min(subscribeFailures - 1, Self.subscribeRetryDelays.count - 1)]
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                self?.subscribe()
            }
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let value = characteristic.value
        let uuid = characteristic.uuid
        MainActor.assumeIsolated {
            guard uuid == Self.txUUID, error == nil, let value, !value.isEmpty else { return }
            keepAwake()
            onFrame?(value)
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if error != nil {
            MainActor.assumeIsolated { gSecCoreLog.error("BLE write failed") }
        }
    }
}
