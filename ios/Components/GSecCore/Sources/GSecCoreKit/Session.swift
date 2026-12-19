// GSEC (LORA-CORE, LORA-PHASE2): the LoRa session of the app — one board (remembered, reconnected), the client, the
// account's database (spec §2) and the thin hook to the gsec account (cards §8). LoRa has its own contacts,
// conversations and groups; nothing of it appears in the Matrix chats (§10).
// The app has the `bluetooth-central` background mode (§11): a notification of the board wakes the app for ~10 s, the
// session drains the board's queue, stores, notifies and checks the wall-clock timers (`due_ms`).
// Split over Session*.swift: this file (device, board events), SessionMessages (§3), SessionContacts (§4, §7),
// SessionGroups (§6), SessionCards (§8).
import Combine
import Foundation

/// A gsec room as the session needs it (only DMs matter: cards).
public struct GSecCoreRoomInfo: Equatable, Sendable {
    public var roomID: String
    public var name: String
    public var isEncrypted: Bool
    /// A DM: at most 2 active members.
    public var isDirect: Bool
    /// The other member of a DM.
    public var otherUserID: String?

    public init(roomID: String, name: String, isEncrypted: Bool, isDirect: Bool, otherUserID: String? = nil) {
        self.roomID = roomID
        self.name = name
        self.isEncrypted = isEncrypted
        self.isDirect = isDirect
        self.otherUserID = otherUserID
    }
}

/// The thin hook to the gsec account (implemented by the app over the Rust SDK): who I am, the DMs for cards,
/// sending a card, names.
@MainActor
public protocol GSecCoreMatrixBridge: AnyObject {
    var userID: String { get }
    /// Joined encrypted DMs, most recent first, at most `limit`.
    func cardRooms(limit: Int) async -> [GSecCoreRoomInfo]
    func roomInfo(roomID: String) async -> GSecCoreRoomInfo?
    /// Sends an `m.room.message` with this content through the SDK (encrypted in encrypted rooms).
    func sendMessage(contentJSON: String, roomID: String) async -> Bool
    func displayName(userID: String) -> String?
    /// The name of a gsec room (migrated read-only conversations `p:room:<id>`).
    func roomName(roomID: String) -> String?
}

/// A received message to show as a local notification.
public struct GSecCoreIncoming: Equatable, Sendable {
    public var conversationID: String
    public var title: String
    public var body: String
    public var messageID: String
}

@MainActor
public final class GSecCoreSession: ObservableObject {
    /// Posted on the main thread when LoRa data changes.
    public static let didChangeNotification = Notification.Name("GSecCoreSessionDidChange")

    static let deviceIDKey = "gseccore.device.id"
    static let deviceNameKey = "gseccore.device.name"
    static let pairingFailedKey = "gseccore.device.pairingFailed"
    /// The last configured account: a background relaunch by the board (§11) stores messages before the UI exists.
    static let lastUserIDKey = "gseccore.lastUserID"
    static let maxCardRoomsPerRun = 30

    @Published public private(set) var linkState: GSecCoreLinkState = .disconnected
    @Published public private(set) var bluetoothState: GSecCoreBluetoothState = .unknown
    @Published public private(set) var devices: [GSecCoreDiscoveredDevice] = []
    @Published public private(set) var isScanning = false
    /// Bumped on every change (client or database); views observe the session.
    @Published public private(set) var revision = 0
    /// One-line info (toast) in the LoRa tab.
    @Published public var notice: String?
    @Published public var isMigrationNoticePending: Bool
    /// §11: pairing failed (PIN cancelled / wrong): no automatic reconnection until the user picks the device again.
    @Published public private(set) var isPairingFailed: Bool
    /// §4.3: the board's contact table is full (0x90 / ERR 3 on a write) until a write or a removal succeeds.
    @Published public private(set) var isBoardFull = false

    public private(set) var userID: String?
    public let client: GSecCoreClient
    public private(set) var store: LoRaStore?

    /// Set by the UI layer: a received LoRa message (local notification).
    public var onIncomingMessage: ((GSecCoreIncoming) -> Void)?

    let transport: GSecCoreTransport
    let scheduler: GSecCoreScheduling
    let defaults: UserDefaults
    let storeRoot: URL?
    let now: () -> Date
    weak var bridge: GSecCoreMatrixBridge?
    var didStart = false
    var userDisconnected = false
    var reconnectDelay: TimeInterval = 2
    var reconnectTimer: GSecCoreCancellable?
    var batteryTimer: GSecCoreCancellable?
    var dueTimer: GSecCoreCancellable?
    /// §3.2 F6: the 1:1 message being processed (at most one).
    var activeDirectID: String?
    var groupInFlight = Set<String>()
    var cardRoomsInProgress = Set<String>()
    var isSendingCards = false
    /// §4.5: copies of one advert within 30 s (pubkey → window start, smallest hops).
    var advertWindows: [String: (startMs: Int64, hops: Int)] = [:]
    /// §4.4: running path discoveries (prefix12 → completion).
    var pathDiscoveries: [String: (publicKey: String, timer: GSecCoreCancellable, done: (String?) -> Void)] = [:]

    public init(transport: GSecCoreTransport, scheduler: GSecCoreScheduling? = nil, defaults: UserDefaults = .standard,
                storeRoot: URL? = nil, now: @escaping () -> Date = Date.init) {
        let scheduler = scheduler ?? GSecCoreMainScheduler()
        self.transport = transport
        self.scheduler = scheduler
        self.defaults = defaults
        self.storeRoot = storeRoot
        self.now = now
        GSecCoreRenameMigration.run(defaults: defaults, storeRoot: storeRoot ?? LoRaStore.defaultRoot)
        isMigrationNoticePending = defaults.bool(forKey: GSecCoreMigration.pendingKey)
        isPairingFailed = defaults.bool(forKey: Self.pairingFailedKey)
        client = GSecCoreClient(write: { [weak transport] frame in transport?.send(frame) }, scheduler: scheduler, now: now)
        client.onChange = { [weak self] in self?.revision &+= 1 }
        client.onEvent = { [weak self] event in self?.handle(event) }
        client.contactSyncPlan = { [weak self] boardKey in
            self?.contactSyncPlan(boardKey: boardKey) ?? GSecCoreContactSyncPlan(since: 0, knownCount: 0)
        }
        transport.onFrame = { [weak self] frame in self?.client.receive(frame) }
        transport.onLinkState = { [weak self] state in self?.linkStateChanged(state) }
        transport.onBluetoothState = { [weak self] state in self?.bluetoothStateChanged(state) }
        transport.onDiscovered = { [weak self] devices in self?.devices = GSecCoreScanList.visible(devices) }
        transport.onPairingFailed = { [weak self] in self?.pairingFailed() }
        if let id = rememberedDeviceID { transport.targetID = id }
    }

    var nowMs: Int64 { Int64((now().timeIntervalSince1970 * 1000).rounded(.down)) }

    // MARK: - Start, account

    /// Once at app start: the migration from Meshtastic, the connection to the remembered board.
    public func start(applicationSupport: URL? = nil) {
        guard !didStart else { connectIfRemembered(); return }
        didStart = true
        let support = applicationSupport ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        isMigrationNoticePending = GSecCoreMigration.run(applicationSupport: support, defaults: defaults)
        if userID == nil, let last = defaults.string(forKey: Self.lastUserIDKey) { open(userID: last) }
        connectIfRemembered()
    }

    /// The signed-in account (called whenever the home screen of an account appears; cheap when unchanged).
    public func configure(bridge: GSecCoreMatrixBridge) {
        self.bridge = bridge
        guard bridge.userID != userID else { return }
        open(userID: bridge.userID)
        if client.state == .ready { radioReady() }
    }

    /// Opens the database of an account (tests use it without a bridge).
    public func open(userID: String) {
        self.userID = userID
        defaults.set(userID, forKey: Self.lastUserIDKey)
        let directory = LoRaStore.accountDirectory(userID: userID, base: storeRoot)
        do {
            let store = try LoRaStore.open(directory: directory)
            if store.meta(LoRaStore.MetaKey.migratedFrom) == nil {
                _ = LoRaLegacyMigration.run(directory: directory, store: store, nowMs: nowMs)
            }
            self.store = store
        } catch {
            gSecCoreLog.error("LoRa database could not be opened")
            store = nil
        }
        activeDirectID = nil
        recoverAfterStart()
        changed()
    }

    /// Logout: everything LoRa of the account is deleted.
    public func accountRemoved(userID removedID: String) {
        if defaults.string(forKey: Self.lastUserIDKey) == removedID { defaults.removeObject(forKey: Self.lastUserIDKey) }
        if removedID == userID {
            userID = nil
            store = nil
            bridge = nil
            activeDirectID = nil
            changed()
        }
        try? FileManager.default.removeItem(at: LoRaStore.accountDirectory(userID: removedID, base: storeRoot))
    }

    public func dismissMigrationNotice() {
        defaults.set(false, forKey: GSecCoreMigration.pendingKey)
        isMigrationNoticePending = false
    }

    // MARK: - Device

    public var rememberedDeviceID: UUID? {
        defaults.string(forKey: Self.deviceIDKey).flatMap(UUID.init(uuidString:))
    }

    public var rememberedDeviceName: String? { defaults.string(forKey: Self.deviceNameKey) }

    public var isReady: Bool { client.state == .ready }

    public func startScan() {
        isScanning = true
        transport.startScan()
    }

    public func stopScan() {
        isScanning = false
        transport.stopScan()
    }

    public func connect(_ device: GSecCoreDiscoveredDevice) {
        stopScan()
        transport.disconnect()
        defaults.set(device.id.uuidString, forKey: Self.deviceIDKey)
        defaults.set(device.displayName, forKey: Self.deviceNameKey)
        setPairingFailed(false)
        transport.targetID = device.id
        userDisconnected = false
        reconnectDelay = 2
        transport.connect()
    }

    /// Connects to the remembered board unless the user disconnected it (“Disconnect”) in this run or pairing failed.
    public func connectIfRemembered() {
        guard rememberedDeviceID != nil, !userDisconnected, !isPairingFailed, linkState == .disconnected else { return }
        transport.targetID = rememberedDeviceID
        transport.connect()
    }

    /// “Disconnect”: until the next start of the app or a tap on the device.
    public func disconnect() {
        userDisconnected = true
        reconnectTimer?.cancel()
        transport.disconnect()
    }

    public func reconnect() {
        userDisconnected = false
        setPairingFailed(false)
        reconnectDelay = 2
        connectIfRemembered()
    }

    /// “Forget device”.
    public func forgetDevice() {
        disconnect()
        defaults.removeObject(forKey: Self.deviceIDKey)
        defaults.removeObject(forKey: Self.deviceNameKey)
        setPairingFailed(false)
        transport.targetID = nil
        userDisconnected = false
        changed()
    }

    private func linkStateChanged(_ newState: GSecCoreLinkState) {
        let previous = linkState
        linkState = newState
        switch newState {
        case .connected:
            reconnectDelay = 2
            reconnectTimer?.cancel()
            client.linkUp()
        case .disconnected:
            if previous == .connected || client.state != .disconnected { client.linkDown() }
            batteryTimer?.cancel()
            linkLost()
            // §11: after a lost connection iOS keeps a pending connect open (no timeout): ask again at once. A failure
            // before the connection was up backs off (2 s → 30 s).
            if previous == .connected {
                reconnectDelay = 2
                connectIfRemembered()
            } else {
                scheduleReconnect()
            }
        case .connecting:
            break
        }
        revision &+= 1
    }

    private func bluetoothStateChanged(_ newState: GSecCoreBluetoothState) {
        bluetoothState = newState
        if newState == .poweredOn { connectIfRemembered() }
    }

    private func scheduleReconnect() {
        guard rememberedDeviceID != nil, !userDisconnected, !isPairingFailed, bluetoothState != .poweredOff else { return }
        reconnectTimer?.cancel()
        let delay = reconnectDelay
        reconnectDelay = min(30, reconnectDelay * 2)
        reconnectTimer = scheduler.after(delay) { [weak self] in self?.connectIfRemembered() }
    }

    /// §11: the PIN prompt was cancelled or the bond is gone.
    private func pairingFailed() {
        setPairingFailed(true)
        reconnectTimer?.cancel()
        transport.disconnect()
    }

    private func setPairingFailed(_ failed: Bool) {
        guard failed != isPairingFailed else { return }
        isPairingFailed = failed
        defaults.set(failed, forKey: Self.pairingFailedKey)
    }

    // MARK: - Wake (§11)

    /// The app was woken (board notification, foreground): timers by the wall clock, the queue.
    public func wake() {
        checkDueMessages()
        pumpQueue()
    }

    // MARK: - Board events

    private func handle(_ event: GSecCoreClientEvent) {
        switch event {
        case .ready:
            radioReady()
        case .presetSet:
            notice = GSecCoreL10n.tr("preset_set")
        case .contactsSynced(let sync):
            contactsSynced(sync)
        case .channelsLoaded(let slots):
            channelsLoaded(slots)
        case .contactMessage(let message):
            received(message)
        case .channelMessage(let message):
            received(message)
        case .sendConfirmed(let ack, let roundTrip):
            confirmed(ack: ack, roundTripMs: roundTrip)
        case .advert(let publicKey):
            heardContact(publicKey: publicKey, refresh: true)
        case .newAdvert(let contact):
            newAdvert(contact)
        case .pathUpdated(let publicKey):
            heardContact(publicKey: publicKey, refresh: true)
        case .contactDeleted(let publicKey):
            boardDeletedContact(publicKey)
        case .contactsFull:
            setBoardFull(true)
        case .heardAdvert(let advert, let snr):
            heardAdvert(advert, snr: snr)
        case .pathDiscovery(let prefix, let length, let path):
            pathDiscovered(prefix: prefix, outPathLength: length, outPath: path)
        }
    }

    /// §1.4 after the handshake: the board record, missing contacts and groups, the queue, the advert, cards.
    private func radioReady() {
        guard client.state == .ready, let store, let boardKey = client.boardKey else { return }
        var board = store.board(boardKey) ?? LoRaBoardRecord(boardKey: boardKey, name: client.selfInfo?.name ?? "")
        board.name = client.selfInfo?.name ?? board.name
        board.maxContacts = client.maxContacts ?? board.maxContacts
        board.maxChannels = client.maxChannels
        board.lastSeenMs = nowMs
        store.upsertBoard(board)
        store.setMeta(LoRaStore.MetaKey.lastBoardKey, boardKey)
        writePendingContacts()
        applyPendingGroupRemovals()
        writePendingGroups()
        favouriteConversationContacts()
        scheduleBatteryRefresh()
        autoAdvertIfNeeded()
        checkDueMessages()
        pumpQueue()
        Task { await sendCardsIfNeeded() }
        changed()
    }

    private func scheduleBatteryRefresh() {
        batteryTimer?.cancel()
        batteryTimer = scheduler.after(300) { [weak self] in
            guard let self, client.state == .ready else { return }
            client.refreshBattery()
            scheduleBatteryRefresh()
        }
    }

    // MARK: - Helpers

    func changed() {
        revision &+= 1
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func setBoardFull(_ full: Bool) {
        guard full != isBoardFull else { return }
        isBoardFull = full
    }

    /// The name of this node in the network (SELF_INFO), else the last board's.
    public var ownNodeName: String {
        if let name = client.selfInfo?.name { return name }
        guard let store, let key = store.meta(LoRaStore.MetaKey.lastBoardKey) else { return "" }
        return store.board(key)?.name ?? ""
    }

    /// The current board, else the last one (lists stay meaningful while disconnected).
    public var currentBoardKey: String? {
        client.boardKey ?? store?.meta(LoRaStore.MetaKey.lastBoardKey)
    }
}
