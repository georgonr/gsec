// GSEC (LORA-PHASE2): the live session → the view state of the LoRa screens (spec §12). Pure mapping over the database;
// `nowMs` and the calendar are parameters so the texts are testable.
import Foundation
import GSecCoreKit

@MainActor
public extension GSecCoreSession {
    var devicePhase: LoRaDevicePhase {
        if rememberedDeviceID == nil { return .noDevice }
        if isPairingFailed { return .pairingFailed }
        if bluetoothState == .poweredOff { return .bluetoothOff }
        if isReady { return .connected }
        if linkState != .disconnected || client.state == .handshaking { return .connecting }
        return .disconnected
    }

    var deviceDisplayName: String {
        client.selfInfo?.name ?? rememberedDeviceName ?? GSecCoreL10n.tr("device")
    }

    var chipState: LoRaChipState? {
        rememberedDeviceID == nil ? nil : LoRaChipState(deviceName: rememberedDeviceName ?? deviceDisplayName, phase: devicePhase)
    }

    var currentNowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    // MARK: Home

    func homeState(nowMs: Int64? = nil, calendar: Calendar = .current) -> LoRaHomeState {
        let nowMs = nowMs ?? currentNowMs
        guard let store else { return LoRaHomeState(chip: chipState, isEmpty: rememberedDeviceID == nil) }
        let contacts = store.allContacts()
        let people = contacts.filter { $0.type == LoRaNodeType.chat.rawValue && $0.isSaved }
        let inRange = people.filter { !LoRaRules.isOutOfRange(heardAtMs: $0.heardAtMs, nowMs: nowMs) }
            .sorted { ($0.heardAtMs ?? 0) > ($1.heardAtMs ?? 0) }
        let network = contacts.filter { $0.type >= LoRaNodeType.repeater.rawValue && $0.type <= LoRaNodeType.sensor.rawValue }
            .sorted { ($0.heardAtMs ?? 0) > ($1.heardAtMs ?? 0) }
        let lastHour = network.filter { ($0.heardAtMs ?? 0) > nowMs - LoRaRules.hourMs }
        let lastDay = network.filter { ($0.heardAtMs ?? 0) <= nowMs - LoRaRules.hourMs && ($0.heardAtMs ?? 0) > nowMs - LoRaRules.dayMs }
        let groups = activeGroups()
        let conversations = conversationRows(nowMs: nowMs, calendar: calendar)
        let isEmpty = rememberedDeviceID == nil && conversations.isEmpty && people.isEmpty && groups.isEmpty
        return LoRaHomeState(chip: chipState, isEmpty: isEmpty, isBoardFull: isBoardFull,
                             conversations: conversations,
                             contactsInRange: inRange.map { contactRow($0, nowMs: nowMs, calendar: calendar) },
                             outOfRangeCount: people.count - inRange.count,
                             privateGroups: groups.filter { $0.kind == .private }.map { groupRow($0, nowMs: nowMs, calendar: calendar) },
                             publicGroups: groups.filter { $0.kind != .private }.map { groupRow($0, nowMs: nowMs, calendar: calendar) },
                             networkLastHour: lastHour.map { networkRow($0, nowMs: nowMs, calendar: calendar) },
                             networkLastDay: lastDay.map { networkRow($0, nowMs: nowMs, calendar: calendar) },
                             networkOlderCount: network.count - lastHour.count - lastDay.count)
    }

    /// People and read-only conversations with messages, most recent first (groups are under “Groups”).
    private func conversationRows(nowMs: Int64, calendar: Calendar) -> [LoRaConversationRowState] {
        guard let store else { return [] }
        return store.allConversations().compactMap { conversation in
            guard let id = conversation.conversationID, !id.isGroup, !id.isHidden,
                  let last = store.lastMessage(conversationID: conversation.id) else { return nil }
            let status: LoRaConversationRowState.Status = if !last.isOutgoing {
                .none
            } else {
                switch last.state {
                case .delivered: .delivered
                case .unconfirmed, .failed: .unconfirmed
                case .queued where !isReady: .waiting
                default: .none
                }
            }
            return LoRaConversationRowState(id: conversation.id, title: title(of: id), avatar: .person,
                                            preview: last.isOutgoing ? GSecCoreL10n.tr("you_prefix", last.text) : last.text,
                                            status: status,
                                            time: LoRaText.conversationTime(last.displayMs, nowMs: nowMs, calendar: calendar),
                                            unread: conversation.unread)
        }
    }

    private func groupRow(_ group: LoRaGroupRecord, nowMs: Int64, calendar: Calendar) -> LoRaConversationRowState {
        let id = LoRaConversationID.group(group.secretHex).rawValue
        let last = store?.lastMessage(conversationID: id)
        var preview: String?
        if let last {
            preview = last.isOutgoing ? GSecCoreL10n.tr("you_prefix", last.text) : (last.senderName.map { "\($0): \(last.text)" } ?? last.text)
        }
        let caption: String? = switch group.kind {
        case .private: nil
        case .public: GSecCoreL10n.tr("groups_public_caption")
        case .hashtag: GSecCoreL10n.tr("groups_hashtag_caption")
        }
        return LoRaConversationRowState(id: id, title: group.name, avatar: group.kind == .private ? .privateGroup : .publicGroup,
                                        preview: preview,
                                        time: last.map { LoRaText.conversationTime($0.displayMs, nowMs: nowMs, calendar: calendar) },
                                        unread: store?.conversation(id)?.unread ?? 0, caption: caption)
    }

    func contactRow(_ contact: LoRaContactRecord, nowMs: Int64, calendar: Calendar = .current) -> LoRaContactRowState {
        LoRaContactRowState(id: contact.publicKey, title: contact.displayName,
                            heard: LoRaText.heard(contact.heardAtMs, nowMs: nowMs, calendar: calendar),
                            route: LoRaText.route(contact.route), isDirect: contact.route == .direct)
    }

    func networkRow(_ contact: LoRaContactRecord, nowMs: Int64, calendar: Calendar = .current) -> LoRaNetworkRowState {
        let type = LoRaNodeType(rawValue: contact.type) ?? .repeater
        let (typeText, avatar): (String, LoRaAvatarKind) = switch type {
        case .room: (GSecCoreL10n.tr("type_room"), .roomServer)
        case .sensor: (GSecCoreL10n.tr("type_sensor"), .sensor)
        default: (GSecCoreL10n.tr("type_repeater"), .repeater)
        }
        var detail = typeText
        var bars: Int?
        if let hops = contact.advertHops {
            if hops == 0 {
                if let snr = contact.advertSNR {
                    let level = LoRaText.SignalLevel(snr: snr)
                    detail += " · " + level.signalText
                    bars = level.bars
                }
                detail += " · " + GSecCoreL10n.tr("in_direct_range")
            } else {
                detail += " · " + GSecCoreL10n.plural("route_hops", hops)
            }
        }
        return LoRaNetworkRowState(id: contact.publicKey, title: contact.displayName, avatar: avatar, detail: detail, bars: bars,
                                   time: LoRaText.networkTime(contact.heardAtMs, nowMs: nowMs, calendar: calendar))
    }

    func title(of id: LoRaConversationID) -> String {
        switch id {
        case .contact(let key):
            return store?.contact(key)?.displayName ?? String(key.prefix(12))
        case .group(let secret):
            return store?.group(secret)?.name ?? String(secret.prefix(8))
        case .pending(let rest):
            if rest.hasPrefix("room:") { return roomName(roomID: String(rest.dropFirst(5))) ?? "📡 LoRa" }
            return rest
        }
    }

    // MARK: Conversation

    func conversationState(_ rawID: String, nowMs: Int64? = nil, calendar: Calendar = .current) -> LoRaConversationScreenState? {
        guard let store, let id = LoRaConversationID(rawValue: rawID) else { return nil }
        let nowMs = nowMs ?? currentNowMs
        var subtitle = "📡 LoRa"
        var avatar = LoRaAvatarKind.person
        var needsWarning = false
        var contactKey: String?
        switch id {
        case .contact(let key):
            contactKey = key
            if let contact = store.contact(key) {
                subtitle = GSecCoreL10n.tr("conv_subtitle",
                                           LoRaText.heard(contact.heardAtMs, nowMs: nowMs, calendar: calendar) + " · " + LoRaText.route(contact.route))
            }
        case .group(let secret):
            let group = store.group(secret)
            switch group?.kind ?? .private {
            case .private:
                subtitle = GSecCoreL10n.tr("group_subtitle_private")
                avatar = .privateGroup
            case .public:
                subtitle = GSecCoreL10n.tr("group_subtitle_public")
                avatar = .publicGroup
                needsWarning = group?.publicAck == false
            case .hashtag:
                subtitle = GSecCoreL10n.tr("group_subtitle_hashtag")
                avatar = .publicGroup
                needsWarning = group?.publicAck == false
            }
        case .pending:
            break
        }
        return LoRaConversationScreenState(id: rawID, title: title(of: id), avatar: avatar, subtitle: subtitle,
                                           bubbles: bubbles(store.messages(conversationID: rawID), isGroup: id.isGroup, nowMs: nowMs,
                                                            calendar: calendar),
                                           limit: textLimit(for: id), isWritable: id.isWritable, needsPublicWarning: needsWarning,
                                           contactKey: contactKey)
    }

    private func bubbles(_ messages: [LoRaMessageRecord], isGroup: Bool, nowMs: Int64, calendar: Calendar) -> [LoRaBubbleState] {
        var result: [LoRaBubbleState] = []
        var previousDay: DateComponents?
        let now = Date(timeIntervalSince1970: TimeInterval(nowMs) / 1000)
        for message in messages {
            let date = message.displayDate
            let day = calendar.dateComponents([.year, .month, .day], from: date)
            var header: String?
            if day != previousDay {
                if calendar.isDate(date, inSameDayAs: now) {
                    header = GSecCoreL10n.tr("today")
                } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
                    header = GSecCoreL10n.tr("yesterday")
                } else {
                    header = LoRaText.shortDate(message.displayMs, nowMs: nowMs, calendar: calendar)
                }
                previousDay = day
            }
            let isError = message.isOutgoing && (message.state == .unconfirmed || message.state == .failed)
            result.append(LoRaBubbleState(id: message.id, text: message.text, isOutgoing: message.isOutgoing,
                                          senderName: isGroup && !message.isOutgoing ? (message.senderName ?? "?") : nil,
                                          time: LoRaText.clock(message.displayMs, calendar: calendar),
                                          status: message.isOutgoing ? LoRaText.state(message, isReady: isReady) : nil,
                                          isError: isError, dayHeader: header))
        }
        return result
    }

    // MARK: Profile, device, add

    func profileState(_ publicKey: String, nowMs: Int64? = nil, calendar: Calendar = .current) -> LoRaProfileState? {
        guard let contact = store?.contact(publicKey) else { return nil }
        let nowMs = nowMs ?? currentNowMs
        var signal: (value: String, word: String, bars: Int)?
        if let snr = contact.lastMessageSNR {
            let level = LoRaText.SignalLevel(snr: snr)
            signal = (GSecCoreL10n.tr("profile_signal_value", LoRaText.decimal(snr)), level.word, level.bars)
        }
        let user = contact.gsecUserID.map { id in
            let local = id.hasPrefix("@") ? String(id.dropFirst().split(separator: ":").first ?? "") : id
            return "@" + local
        }
        return LoRaProfileState(publicKey: publicKey, title: contact.displayName,
                                subtitle: GSecCoreL10n.tr("profile_subtitle", LoRaText.heard(contact.heardAtMs, nowMs: nowMs, calendar: calendar)),
                                lastHeard: LoRaText.lastHeard(contact.heardAtMs, nowMs: nowMs, calendar: calendar),
                                route: LoRaText.route(contact.route), routeExplanation: LoRaText.routeExplanation(contact.route),
                                signal: signal, gsecUser: user, isSaved: contact.isSaved)
    }

    func deviceState() -> LoRaDeviceState {
        var state = LoRaDeviceState(name: rememberedDeviceID == nil ? nil : (rememberedDeviceName ?? deviceDisplayName), phase: devicePhase,
                                    notice: notice)
        guard isReady else { return state }
        if let millivolts = client.batteryMillivolts {
            state.battery = GSecCoreBattery.percent(millivolts: millivolts).map { "\($0) %" } ?? "\(millivolts) mV"
            state.voltage = String(format: "%.2f V", Double(millivolts) / 1000).replacingOccurrences(of: ".", with: GSecCoreL10n.decimalSeparator)
        }
        let recent = client.lastSNRDate.map { Date().timeIntervalSince($0) <= 60 } ?? false
        let reception = LoRaText.Reception(snr: recent ? client.lastSNR : nil)
        let bars = switch reception {
        case .good: 3
        case .weak: 1
        case .none: 0
        }
        state.reception = (reception.word, bars)
        state.myName = client.selfInfo?.name
        state.radio = client.selfInfo.map { GSecCoreDisplay.preset($0) }
        if let info = client.deviceInfo {
            if let version = info.firmwareVersion, !version.isEmpty {
                state.firmware = info.buildDate.map { $0.isEmpty ? version : "\(version) (\($0))" } ?? version
            } else {
                state.firmware = "v\(info.firmwareVersionCode)"
            }
        }
        if let boardKey = client.boardKey, let store {
            if let max = client.maxContacts {
                state.contactsCapacity = GSecCoreL10n.tr("device_contacts_capacity", store.countBoardContacts(boardKey: boardKey), max)
            }
            let used = client.channels.filter { !$0.isEmpty }.count
            state.groupsCapacity = GSecCoreL10n.tr("device_groups_capacity", used, client.maxChannels)
        }
        return state
    }

    var foundDevices: [LoRaFoundDevice] {
        devices.map { LoRaFoundDevice(id: $0.id, name: $0.displayName, advertisedName: $0.advertisedName, rssi: $0.rssi) }
    }

    func addState(nowMs: Int64? = nil, calendar: Calendar = .current) -> LoRaAddState {
        let nowMs = nowMs ?? currentNowMs
        let heard = (store?.allContacts() ?? []).filter {
            $0.type == LoRaNodeType.chat.rawValue && !$0.isSaved && !LoRaRules.isOutOfRange(heardAtMs: $0.heardAtMs, nowMs: nowMs)
        }
        .sorted { ($0.heardAtMs ?? 0) > ($1.heardAtMs ?? 0) }
        .map { contact in
            var row = contactRow(contact, nowMs: nowMs, calendar: calendar)
            if let hops = contact.advertHops { row.route = LoRaText.route(hops == 0 ? .direct : .hops(hops)) }
            return row
        }
        return LoRaAddState(heardNearby: heard, ownContactLink: ownContactLink, isReady: isReady)
    }

    /// `meshcore://contact/add?name=…&public_key=…&type=1` of this node.
    var ownContactLink: String? {
        guard let info = client.selfInfo else { return nil }
        return LoRaQR.contactLink(name: info.name, publicKeyHex: info.publicKeyHex)
    }

    func outOfRangeState(nowMs: Int64? = nil, calendar: Calendar = .current) -> LoRaOutOfRangeState {
        let nowMs = nowMs ?? currentNowMs
        guard let store else { return LoRaOutOfRangeState(rows: []) }
        let people = store.allContacts().filter {
            $0.type == LoRaNodeType.chat.rawValue && $0.isSaved && LoRaRules.isOutOfRange(heardAtMs: $0.heardAtMs, nowMs: nowMs)
        }
        .sorted { ($0.heardAtMs ?? 0) > ($1.heardAtMs ?? 0) }
        let boardKey = client.boardKey
        let cleanup = people.filter { contact in
            LoRaRules.isCleanupCandidate(type: contact.type, heardAtMs: contact.heardAtMs,
                                         hasConversation: store.hasMessages(conversationID: LoRaConversationID.contact(contact.publicKey).rawValue),
                                         isOnBoard: boardKey.map { store.boardContact(boardKey: $0, publicKey: contact.publicKey) != nil } ?? false,
                                         nowMs: nowMs)
        }
        return LoRaOutOfRangeState(rows: people.map { contactRow($0, nowMs: nowMs, calendar: calendar) }, cleanupKeys: cleanup.map(\.publicKey))
    }

    func olderNetworkRows(nowMs: Int64? = nil, calendar: Calendar = .current) -> [LoRaNetworkRowState] {
        let nowMs = nowMs ?? currentNowMs
        return (store?.allContacts() ?? [])
            .filter { $0.type >= LoRaNodeType.repeater.rawValue && ($0.heardAtMs ?? 0) <= nowMs - LoRaRules.dayMs }
            .sorted { ($0.heardAtMs ?? 0) > ($1.heardAtMs ?? 0) }
            .map { networkRow($0, nowMs: nowMs, calendar: calendar) }
    }

    func savedPeopleRows(nowMs: Int64? = nil, calendar: Calendar = .current) -> [LoRaContactRowState] {
        let nowMs = nowMs ?? currentNowMs
        return (store?.allContacts() ?? []).filter { $0.type == LoRaNodeType.chat.rawValue && $0.isSaved }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            .map { contactRow($0, nowMs: nowMs, calendar: calendar) }
    }

    /// The `meshcore://channel/add` link of a private group (Public and #hashtag are shared by name only).
    func groupLink(secretHex: String) -> String? {
        guard let group = store?.group(secretHex), group.kind == .private else { return nil }
        return LoRaQR.channelLink(name: group.name, secretHex: group.secretHex)
    }

    /// The link of a contact for “Share (QR)”.
    func contactLink(publicKey: String) -> String? {
        guard let contact = store?.contact(publicKey) else { return nil }
        return LoRaQR.contactLink(name: contact.name.isEmpty ? contact.displayName : contact.name, publicKeyHex: publicKey, type: contact.type)
    }
}
