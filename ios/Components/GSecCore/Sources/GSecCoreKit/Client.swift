// GSEC (LORA-CORE, LORA-PHASE2): the companion protocol client (spec lora-faza2-spec.md §1): one request in flight
// (queue), 5 s response timeout, pushes (≥ 0x80) at any time. The connection order of §1.4:
//   APP_START → DEVICE_QUERY 03 → the Slovak preset if needed → manual_add_contacts / autoadd_config 0x03 →
//   GET_DEVICE_TIME (skew) → GET_CONTACTS(since) (full when the count differs) → SET_DEVICE_TIME → GET_CHANNEL (all
//   slots) → GET_BATT_AND_STORAGE → drain the queue → ready.
// The client keeps no contact list of its own: records go to the session (database) as events.
// Logging: lengths and codes only — never message text, keys, secrets, the PIN, DEVICE_INFO or raw 0x88 packets.
import Foundation
import os

public let gSecCoreLog = Logger(subsystem: "eu.geopot.gsec", category: "GSecCore")

// MARK: - Scheduling

public final class GSecCoreCancellable: Sendable {
    private let onCancel: @Sendable () -> Void

    public init(_ onCancel: @escaping @Sendable () -> Void) {
        self.onCancel = onCancel
    }

    public func cancel() { onCancel() }
}

@MainActor
public protocol GSecCoreScheduling: AnyObject {
    func after(_ seconds: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> GSecCoreCancellable
}

/// Timers on the main actor (Task.sleep). Only for short waits and as wake-up hints: the send timers are wall-clock
/// times in the database (§3.2 step 8), checked again on every wake-up.
@MainActor
public final class GSecCoreMainScheduler: GSecCoreScheduling {
    public init() {}

    public func after(_ seconds: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> GSecCoreCancellable {
        let task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            action()
        }
        return GSecCoreCancellable { task.cancel() }
    }
}

// MARK: - Client

public enum GSecCoreClientError: Error, Equatable, Sendable {
    case radio(code: UInt8?)
    case timeout
    case disconnected
}

public enum GSecCoreClientState: Equatable, Sendable {
    case disconnected
    case handshaking
    case ready
}

/// What the session tells the client before GET_CONTACTS (§1.4 step 7).
public struct GSecCoreContactSyncPlan: Equatable, Sendable {
    /// `board.since_lastmod` (0 on the first connection of this board).
    public var since: UInt32
    /// Rows of `board_contact` of this board in the database.
    public var knownCount: Int

    public init(since: UInt32, knownCount: Int) {
        self.since = since
        self.knownCount = knownCount
    }
}

/// The result of GET_CONTACTS.
public struct GSecCoreContactSync: Equatable, Sendable {
    public var boardKey: String
    public var contacts: [GSecCoreContact]
    /// All records of the board (since = 0): rows missing from it were removed from the board.
    public var isFull: Bool
    /// The `END_OF_CONTACTS` value (0 when no record came).
    public var mostRecentLastmod: UInt32
    /// phone − board clock in seconds (§1.4 step 6).
    public var skewSeconds: Int64
}

/// Discrete things the radio told the app.
public enum GSecCoreClientEvent: Equatable, Sendable {
    case ready
    case presetSet
    case contactsSynced(GSecCoreContactSync)
    case channelsLoaded([GSecCoreChannelSlot])
    case contactMessage(GSecCoreContactMessage)
    case channelMessage(GSecCoreChannelMessage)
    case sendConfirmed(ack: UInt32, roundTripMs: UInt32)
    /// PUSH 0x80: a contact in the table (or just auto-added) sent an advert.
    case advert(publicKey: Data)
    /// PUSH 0x8A: an advert the board did not store.
    case newAdvert(GSecCoreContact)
    case pathUpdated(publicKey: Data)
    case contactDeleted(publicKey: Data)
    case contactsFull
    /// PUSH 0x88 with an ADVERT packet (§4.5).
    case heardAdvert(LoRaRules.HeardAdvert, snr: Double)
    case pathDiscovery(prefix: Data, outPathLength: UInt8, outPath: Data)
}

@MainActor
public final class GSecCoreClient {
    public static let responseTimeout: TimeInterval = 5

    public private(set) var state: GSecCoreClientState = .disconnected
    public private(set) var selfInfo: GSecCoreSelfInfo?
    public private(set) var deviceInfo: GSecCoreDeviceInfo?
    public private(set) var batteryMillivolts: Int?
    /// All slots below `max_channels` (empty ones have the name "").
    public private(set) var channels: [GSecCoreChannelSlot] = []
    public private(set) var lastRSSI: Int?
    /// SNR of the last received packet (PUSH 0x88) and when (device screen: “Radio reception” within 60 s).
    public private(set) var lastSNR: Double?
    public private(set) var lastSNRDate: Date?
    /// phone − board clock in seconds, from GET_DEVICE_TIME of this connection.
    public private(set) var skewSeconds: Int64 = 0

    /// Asked before GET_CONTACTS; nil = a full sync.
    public var contactSyncPlan: ((_ boardKey: String) -> GSecCoreContactSyncPlan)?
    /// Any property above changed.
    public var onChange: (() -> Void)?
    public var onEvent: ((GSecCoreClientEvent) -> Void)?

    private let write: (Data) -> Void
    private let scheduler: GSecCoreScheduling
    private let now: () -> Date

    private struct Request {
        enum Kind { case selfInfo, deviceInfo, simple, battery, contacts, contact, channel, sent, sync, time, autoadd, export }
        let name: String
        let frame: Data
        let kind: Kind
        let completion: (Result<GSecCoreFrame, GSecCoreClientError>) -> Void
    }

    private var queue: [Request] = []
    private var inFlight: Request?
    private var timeout: GSecCoreCancellable?
    private var collectedContacts: [GSecCoreContact] = []
    private var contactsTotal: UInt32?
    private var isDraining = false
    private var drainAgain = false
    private var canDrain = false
    private var drainCompletions: [() -> Void] = []
    /// Bumped on every link change, so completions of an old link do nothing.
    private var generation = 0

    public init(write: @escaping (Data) -> Void, scheduler: GSecCoreScheduling, now: @escaping () -> Date = Date.init) {
        self.write = write
        self.scheduler = scheduler
        self.now = now
    }

    public var boardKey: String? { selfInfo?.publicKeyHex }
    public var maxChannels: Int { deviceInfo?.maxChannels ?? channels.count }
    public var maxContacts: Int? { deviceInfo?.maxContacts }

    // MARK: Link

    /// The BLE link is up and notifications are on: start the handshake.
    public func linkUp() {
        generation += 1
        reset()
        state = .handshaking
        onChange?()
        handshake(generation: generation)
    }

    public func linkDown() {
        generation += 1
        reset()
        state = .disconnected
        onChange?()
    }

    private func reset() {
        timeout?.cancel()
        timeout = nil
        let pending = (inFlight.map { [$0] } ?? []) + queue
        inFlight = nil
        queue = []
        isDraining = false
        drainAgain = false
        canDrain = false
        drainCompletions = []
        collectedContacts = []
        contactsTotal = nil
        for request in pending { request.completion(.failure(.disconnected)) }
    }

    // MARK: Handshake (§1.4)

    private func handshake(generation: Int) {
        enqueue("APP_START", GSecCoreCommands.appStart(), .selfInfo) { [weak self] result in
            guard let self, self.generation == generation else { return }
            if case .success(.selfInfo(let info)) = result { selfInfo = info; onChange?() }
            enqueue("DEVICE_QUERY", GSecCoreCommands.deviceQuery(), .deviceInfo) { [weak self] result in
                guard let self, self.generation == generation else { return }
                if case .success(.deviceInfo(let info)) = result { deviceInfo = info; onChange?() }
                applyPresetIfNeeded(generation: generation) { [weak self] in
                    self?.applyContactSettings(generation: generation) { [weak self] in
                        self?.syncState(generation: generation)
                    }
                }
            }
        }
    }

    private func applyPresetIfNeeded(generation: Int, then next: @escaping () -> Void) {
        guard let info = selfInfo, !GSecCorePreset.matches(info) else { next(); return }
        gSecCoreLog.info("Radio params differ from the Slovak preset, setting it")
        enqueue("SET_RADIO_PARAMS", GSecCorePreset.command(keepingRepeat: deviceInfo?.clientRepeat), .simple) { [weak self] result in
            guard let self, self.generation == generation else { return }
            if case .success(.ok) = result {
                selfInfo?.frequencyKHz = GSecCorePreset.frequencyKHz
                selfInfo?.bandwidthHz = GSecCorePreset.bandwidthHz
                selfInfo?.spreadingFactor = GSecCorePreset.spreadingFactor
                selfInfo?.codingRate = GSecCorePreset.codingRate
                onChange?()
                onEvent?(.presetSet)
            } else {
                gSecCoreLog.error("Setting the Slovak preset failed")
            }
            next()
        }
    }

    /// §1.4 step 5 / §4.3: manual_add_contacts = 1, autoadd_config = 0x03 (people only, overwrite the oldest).
    private func applyContactSettings(generation: Int, then next: @escaping () -> Void) {
        let readAutoadd = { [weak self] in
            guard let self, self.generation == generation else { return }
            enqueue("GET_AUTOADD_CONFIG", GSecCoreCommands.getAutoaddConfig(), .autoadd) { [weak self] result in
                guard let self, self.generation == generation else { return }
                if case .success(.autoaddConfig(let config, _)) = result, config == GSecCoreLimits.autoaddConfig {
                    next()
                    return
                }
                enqueue("SET_AUTOADD_CONFIG", GSecCoreCommands.setAutoaddConfig(), .simple) { [weak self] _ in
                    guard let self, self.generation == generation else { return }
                    next()
                }
            }
        }
        if selfInfo?.manualAddContacts != 1 {
            enqueue("SET_OTHER_PARAMS", GSecCoreCommands.setManualAddContacts(), .simple) { [weak self] result in
                guard let self, self.generation == generation else { return }
                if case .success(.ok) = result { selfInfo?.manualAddContacts = 1 }
                readAutoadd()
            }
        } else {
            readAutoadd()
        }
    }

    private func syncState(generation: Int) {
        enqueue("GET_DEVICE_TIME", GSecCoreCommands.getDeviceTime(), .time) { [weak self] result in
            guard let self, self.generation == generation else { return }
            if case .success(.currentTime(let boardSeconds)) = result {
                skewSeconds = Int64(now().timeIntervalSince1970.rounded(.down)) - Int64(boardSeconds)
            } else {
                skewSeconds = 0
            }
            syncContacts { [weak self] in
                guard let self, self.generation == generation else { return }
                // The board never moves its clock back (ERR 6 when it is ahead): fine, the skew covers it.
                enqueue("SET_DEVICE_TIME", GSecCoreCommands.setDeviceTime(nowSeconds), .simple) { _ in }
                reloadChannels { [weak self] in
                    guard let self, self.generation == generation else { return }
                    refreshBattery()
                    canDrain = true
                    drainMessages { [weak self] in
                        guard let self, self.generation == generation else { return }
                        state = .ready
                        onChange?()
                        onEvent?(.ready)
                    }
                }
            }
        }
    }

    private var nowSeconds: UInt32 { UInt32(max(0, min(Double(UInt32.max), now().timeIntervalSince1970))) }

    // MARK: Contacts

    /// GET_CONTACTS(since) of §1.4 step 7: a full sync when the board's count differs from the database's.
    public func syncContacts(then next: @escaping () -> Void = {}) {
        guard let boardKey else { next(); return }
        let plan = contactSyncPlan?(boardKey) ?? GSecCoreContactSyncPlan(since: 0, knownCount: 0)
        fetchContacts(since: plan.since) { [weak self] result in
            guard let self else { return }
            guard let result else { next(); return }
            if plan.since > 0, Int(result.total) != plan.knownCount {
                fetchContacts(since: 0) { [weak self] full in
                    guard let self else { return }
                    if let full {
                        onEvent?(.contactsSynced(GSecCoreContactSync(boardKey: boardKey, contacts: full.contacts, isFull: true,
                                                                     mostRecentLastmod: full.mostRecent, skewSeconds: skewSeconds)))
                    }
                    next()
                }
                return
            }
            onEvent?(.contactsSynced(GSecCoreContactSync(boardKey: boardKey, contacts: result.contacts, isFull: plan.since == 0,
                                                         mostRecentLastmod: result.mostRecent, skewSeconds: skewSeconds)))
            next()
        }
    }

    private func fetchContacts(since: UInt32,
                               completion: @escaping ((contacts: [GSecCoreContact], total: UInt32, mostRecent: UInt32)?) -> Void) {
        enqueue("GET_CONTACTS", GSecCoreCommands.getContacts(since: since), .contacts) { [weak self] result in
            guard let self else { return }
            let contacts = collectedContacts
            let total = contactsTotal ?? UInt32(contacts.count)
            collectedContacts = []
            contactsTotal = nil
            if case .success(.endOfContacts(let mostRecent)) = result {
                completion((contacts, total, mostRecent))
            } else {
                completion(nil)
            }
        }
    }

    /// CMD_GET_CONTACT_BY_KEY: the board's record (nil = not on the board).
    public func contact(publicKey: Data, completion: @escaping (GSecCoreContact?) -> Void) {
        enqueue("GET_CONTACT_BY_KEY", GSecCoreCommands.getContactByKey(publicKey), .contact) { result in
            if case .success(.contact(let contact)) = result { completion(contact) } else { completion(nil) }
        }
    }

    /// CMD_ADD_UPDATE_CONTACT with the full record.
    public func writeContact(_ contact: GSecCoreContact, completion: @escaping (Result<Void, GSecCoreClientError>) -> Void) {
        enqueue("ADD_UPDATE_CONTACT", GSecCoreCommands.writeContact(contact), .simple) { result in
            completion(Self.okResult(result))
        }
    }

    public func removeContact(publicKey: Data, completion: @escaping (Bool) -> Void) {
        enqueue("REMOVE_CONTACT", GSecCoreCommands.removeContact(publicKey), .simple) { result in
            if case .success(.ok) = result { completion(true) } else { completion(false) }
        }
    }

    public func resetPath(publicKey: Data, completion: @escaping (Bool) -> Void = { _ in }) {
        enqueue("RESET_PATH", GSecCoreCommands.resetPath(publicKey), .simple) { result in
            if case .success(.ok) = result { completion(true) } else { completion(false) }
        }
    }

    public func sendPathDiscovery(publicKey: Data, completion: @escaping (Result<GSecCoreSentInfo, GSecCoreClientError>) -> Void) {
        enqueue("SEND_PATH_DISCOVERY_REQ", GSecCoreCommands.sendPathDiscovery(publicKey), .sent) { result in
            completion(Self.sentResult(result))
        }
    }

    public func importContact(packet: Data, completion: @escaping (Bool) -> Void) {
        enqueue("IMPORT_CONTACT", GSecCoreCommands.importContact(packet), .simple) { result in
            if case .success(.ok) = result { completion(true) } else { completion(false) }
        }
    }

    // MARK: Self

    public func sendSelfAdvert(flood: Bool, completion: @escaping (Bool) -> Void = { _ in }) {
        enqueue("SEND_SELF_ADVERT", GSecCoreCommands.sendSelfAdvert(flood: flood), .simple) { result in
            if case .success(.ok) = result { completion(true) } else { completion(false) }
        }
    }

    public func setAdvertName(_ name: String, completion: @escaping (Bool) -> Void) {
        let cut = GSecCoreText.truncateUTF8(name, maxBytes: GSecCoreLimits.maxNameBytes)
        enqueue("SET_ADVERT_NAME", GSecCoreCommands.setAdvertName(cut), .simple) { [weak self] result in
            guard case .success(.ok) = result else { completion(false); return }
            self?.selfInfo?.name = cut
            self?.onChange?()
            completion(true)
        }
    }

    public func refreshBattery() {
        enqueue("GET_BATT_AND_STORAGE", GSecCoreCommands.getBatteryAndStorage(), .battery) { [weak self] result in
            guard let self, case .success(.batteryAndStorage(let millivolts, _, _)) = result else { return }
            batteryMillivolts = Int(millivolts)
            onChange?()
        }
    }

    // MARK: Channels

    /// GET_CHANNEL 0 … max_channels − 1 (all slots, empty ones too), until an error.
    public func reloadChannels(then next: @escaping () -> Void = {}) {
        let limit = min(deviceInfo?.maxChannels ?? 64, 64)
        var slots: [GSecCoreChannelSlot] = []
        func load(_ index: Int) {
            guard index < limit else { finish(); return }
            enqueue("GET_CHANNEL", GSecCoreCommands.getChannel(UInt8(index)), .channel) { result in
                if case .success(.channelInfo(let slot)) = result {
                    slots.append(slot)
                    load(index + 1)
                } else {
                    finish()
                }
            }
        }
        func finish() {
            channels = slots
            onChange?()
            onEvent?(.channelsLoaded(slots))
            next()
        }
        load(0)
    }

    public func setChannel(index: Int, name: String, secret: Data, completion: @escaping (Bool) -> Void) {
        guard (0...255).contains(index) else { completion(false); return }
        let frame = GSecCoreCommands.setChannel(index: UInt8(index), name: name, secret: secret)
        enqueue("SET_CHANNEL", frame, .simple) { [weak self] result in
            guard let self else { return }
            guard case .success(.ok) = result else { completion(false); return }
            let slot = GSecCoreChannelSlot(index: index, name: GSecCoreText.truncateUTF8(name, maxBytes: GSecCoreLimits.maxNameBytes),
                                           secret: secret.prefix(GSecCoreLimits.channelSecretBytes))
            if let existing = channels.firstIndex(where: { $0.index == index }) {
                channels[existing] = slot
            } else {
                channels.append(slot)
                channels.sort { $0.index < $1.index }
            }
            onChange?()
            completion(true)
        }
    }

    // MARK: Messages

    public func sendText(_ text: String, to publicKey: Data, timestamp: UInt32, attempt: UInt8 = 0,
                         completion: @escaping (Result<GSecCoreSentInfo, GSecCoreClientError>) -> Void) {
        let frame = GSecCoreCommands.sendTextMessage(text: text, recipientPrefix: publicKey.prefix(GSecCoreLimits.pubKeyPrefixBytes),
                                                     timestamp: timestamp, attempt: attempt)
        enqueue("SEND_TXT_MSG", frame, .sent) { result in
            completion(Self.sentResult(result))
        }
    }

    public func sendChannelText(_ text: String, channelIndex: Int, timestamp: UInt32,
                                completion: @escaping (Result<Void, GSecCoreClientError>) -> Void) {
        guard (0...255).contains(channelIndex) else { completion(.failure(.radio(code: GSecCoreErrorCode.notFound.rawValue))); return }
        let frame = GSecCoreCommands.sendChannelTextMessage(text: text, channelIndex: UInt8(channelIndex), timestamp: timestamp)
        enqueue("SEND_CHANNEL_TXT_MSG", frame, .simple) { result in
            completion(Self.okResult(result))
        }
    }

    /// SYNC_NEXT_MESSAGE until NO_MORE_MESSAGES (also on every PUSH 0x83); `done` when the queue is empty.
    public func drainMessages(done: (() -> Void)? = nil) {
        guard canDrain else { drainAgain = true; done?(); return }
        if let done { drainCompletions.append(done) }
        guard !isDraining else { drainAgain = true; return }
        isDraining = true
        drainAgain = false
        syncNext()
    }

    private func syncNext() {
        let generation = generation
        enqueue("SYNC_NEXT_MESSAGE", GSecCoreCommands.syncNextMessage(), .sync) { [weak self] result in
            guard let self, self.generation == generation else { return }
            switch result {
            case .success(.contactMessage(let message)):
                onEvent?(.contactMessage(message))
                syncNext()
            case .success(.channelMessage(let message)):
                onEvent?(.channelMessage(message))
                syncNext()
            case .success(.otherResponse):
                syncNext() // a channel datagram: not used by gsec
            default:
                isDraining = false
                if drainAgain {
                    drainMessages()
                } else {
                    let completions = drainCompletions
                    drainCompletions = []
                    completions.forEach { $0() }
                }
            }
        }
    }

    // MARK: Queue

    private static func okResult(_ result: Result<GSecCoreFrame, GSecCoreClientError>) -> Result<Void, GSecCoreClientError> {
        switch result {
        case .success(.ok): .success(())
        case .success(.error(let code)): .failure(.radio(code: code))
        case .success: .failure(.radio(code: nil))
        case .failure(let error): .failure(error)
        }
    }

    private static func sentResult(_ result: Result<GSecCoreFrame, GSecCoreClientError>) -> Result<GSecCoreSentInfo, GSecCoreClientError> {
        switch result {
        case .success(.sent(let info)): .success(info)
        case .success(.error(let code)): .failure(.radio(code: code))
        case .success: .failure(.radio(code: nil))
        case .failure(let error): .failure(error)
        }
    }

    private func enqueue(_ name: String, _ frame: Data, _ kind: Request.Kind,
                         completion: @escaping (Result<GSecCoreFrame, GSecCoreClientError>) -> Void) {
        guard state != .disconnected else { completion(.failure(.disconnected)); return }
        queue.append(Request(name: name, frame: frame, kind: kind, completion: completion))
        sendNext()
    }

    private func sendNext() {
        guard inFlight == nil, !queue.isEmpty else { return }
        let request = queue.removeFirst()
        inFlight = request
        gSecCoreLog.debug("→ \(request.name, privacy: .public) (\(request.frame.count) B)")
        armTimeout()
        write(request.frame)
    }

    private func armTimeout() {
        timeout?.cancel()
        let generation = generation
        timeout = scheduler.after(Self.responseTimeout) { [weak self] in
            guard let self, self.generation == generation, let request = inFlight else { return }
            gSecCoreLog.error("No response to \(request.name, privacy: .public) within 5 s")
            complete(.failure(.timeout))
        }
    }

    private func complete(_ result: Result<GSecCoreFrame, GSecCoreClientError>) {
        timeout?.cancel()
        timeout = nil
        guard let request = inFlight else { return }
        inFlight = nil
        request.completion(result)
        sendNext()
    }

    // MARK: Receiving

    public func receive(_ data: Data) {
        guard let frame = GSecCoreFrameDecoder.decode(data) else {
            gSecCoreLog.error("Undecodable frame (\(data.count) B)")
            return
        }
        if frame.isPush {
            handlePush(frame)
        } else {
            handleResponse(frame)
        }
    }

    private func handleResponse(_ frame: GSecCoreFrame) {
        guard let request = inFlight else {
            gSecCoreLog.debug("Response without a request")
            return
        }
        switch (request.kind, frame) {
        case (_, .error), (_, .disabled):
            complete(.success(frame == .disabled ? .error(code: nil) : frame))
        case (.selfInfo, .selfInfo), (.deviceInfo, .deviceInfo), (.simple, .ok), (.battery, .batteryAndStorage),
             (.channel, .channelInfo), (.sent, .sent), (.contact, .contact), (.time, .currentTime), (.autoadd, .autoaddConfig),
             (.export, .exportContact),
             (.sync, .contactMessage), (.sync, .channelMessage), (.sync, .noMoreMessages), (.sync, .otherResponse):
            complete(.success(frame))
        case (.contacts, .contactsStart(let count)):
            collectedContacts = []
            contactsTotal = count
            armTimeout()
        case (.contacts, .contact(let contact)):
            collectedContacts.append(contact)
            armTimeout()
        case (.contacts, .endOfContacts):
            complete(.success(frame))
        default:
            gSecCoreLog.debug("Unexpected response for \(request.name, privacy: .public)")
        }
    }

    private func handlePush(_ frame: GSecCoreFrame) {
        switch frame {
        case .pushMessageWaiting:
            drainMessages()
        case .pushSendConfirmed(let ack, let roundTrip):
            onEvent?(.sendConfirmed(ack: ack, roundTripMs: roundTrip))
        case .pushLogRxData(let snr, let rssi, let raw):
            lastSNR = snr
            lastSNRDate = now()
            lastRSSI = rssi
            if let advert = LoRaRules.advert(fromRawPacket: raw) { onEvent?(.heardAdvert(advert, snr: snr)) }
            onChange?()
        case .pushNewAdvert(let contact):
            onEvent?(.newAdvert(contact))
        case .pushAdvert(let publicKey):
            onEvent?(.advert(publicKey: publicKey))
        case .pushPathUpdated(let publicKey):
            onEvent?(.pathUpdated(publicKey: publicKey))
        case .pushContactDeleted(let publicKey):
            onEvent?(.contactDeleted(publicKey: publicKey))
        case .pushContactsFull:
            onEvent?(.contactsFull)
        case .pushPathDiscovery(let prefix, let length, let path):
            onEvent?(.pathDiscovery(prefix: prefix, outPathLength: length, outPath: path))
        default:
            break
        }
    }
}
