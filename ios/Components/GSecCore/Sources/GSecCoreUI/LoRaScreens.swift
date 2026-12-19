// GSEC (LORA-PHASE2): the pushed LoRa screens — contact profile (mockup 05), LoRa device (07) and its details, “Add
// LoRa kontakt“ (09), manual entry, “Out of range” (02b), older network nodes, the QR code, the gsec DM picker, the new
// conversation picker, the group menu and the scan list.
import GSecCoreKit
import SwiftUI

// MARK: - Profile (§12.7)

public struct LoRaProfileActions {
    public var onWriteLoRa: () -> Void = {}
    public var onWriteInternet: () -> Void = {}
    public var onShareQR: () -> Void = {}
    public var onRename: () -> Void = {}
    public var onFindRoute: () -> Void = {}
    public var onRemove: () -> Void = {}

    public init(onWriteLoRa: @escaping () -> Void = {}, onWriteInternet: @escaping () -> Void = {}, onShareQR: @escaping () -> Void = {},
                onRename: @escaping () -> Void = {}, onFindRoute: @escaping () -> Void = {}, onRemove: @escaping () -> Void = {}) {
        self.onWriteLoRa = onWriteLoRa
        self.onWriteInternet = onWriteInternet
        self.onShareQR = onShareQR
        self.onRename = onRename
        self.onFindRoute = onFindRoute
        self.onRemove = onRemove
    }
}

public struct LoRaProfileContent: View {
    let state: LoRaProfileState
    let routeMessage: String?
    let isFindingRoute: Bool
    let actions: LoRaProfileActions

    public init(state: LoRaProfileState, routeMessage: String? = nil, isFindingRoute: Bool = false,
                actions: LoRaProfileActions = LoRaProfileActions()) {
        self.state = state
        self.routeMessage = routeMessage
        self.isFindingRoute = isFindingRoute
        self.actions = actions
    }

    public var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    LoRaAvatar(title: state.title, kind: .person, size: 110)
                    Text(state.title).font(.largeTitle.weight(.bold)).multilineTextAlignment(.center)
                    Text(state.subtitle).font(.body).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        actionTile("📡", GSecCoreL10n.tr("profile_write_lora"), color: LoRaTheme.accent, action: actions.onWriteLoRa)
                        if state.gsecUser != nil {
                            actionTile("🌐", GSecCoreL10n.tr("profile_write_internet"), color: .blue, action: actions.onWriteInternet)
                        }
                        actionTile("▦", GSecCoreL10n.tr("profile_share_qr"), color: LoRaTheme.accent, action: actions.onShareQR)
                    }
                    .padding(.top, 8)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section(GSecCoreL10n.tr("profile_section_range")) {
                LabeledContent(GSecCoreL10n.tr("profile_last_heard"), value: state.lastHeard)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(GSecCoreL10n.tr("profile_route"))
                        Text(state.routeExplanation).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(state.route).foregroundStyle(.secondary)
                }
                if let signal = state.signal {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(GSecCoreL10n.tr("profile_signal"))
                            Text(signal.value).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        LoRaSignalBars(bars: signal.bars)
                        Text(signal.word).foregroundStyle(.secondary)
                    }
                }
                Button(action: actions.onFindRoute) {
                    HStack {
                        Text(GSecCoreL10n.tr("profile_find_route")).foregroundStyle(LoRaTheme.accent)
                        if isFindingRoute { Spacer(); ProgressView() }
                    }
                }
                .disabled(isFindingRoute)
                if let routeMessage {
                    Text(routeMessage).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if let user = state.gsecUser {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(GSecCoreL10n.tr("profile_gsec_account"))
                            Text(GSecCoreL10n.tr("profile_keys_exchanged")).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(user).foregroundStyle(.secondary).lineLimit(1)
                    }
                } header: {
                    Text("gsec")
                } footer: {
                    Text(GSecCoreL10n.tr("profile_separate_footer"))
                }
            }
            if state.isSaved {
                Section {
                    Button(GSecCoreL10n.tr("profile_remove"), role: .destructive, action: actions.onRemove)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: actions.onRename) { Image(systemName: "pencil") }
                    .tint(LoRaTheme.accent)
                    .accessibilityLabel(GSecCoreL10n.tr("profile_rename"))
            }
        }
    }

    private func actionTile(_ icon: String, _ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Text(icon).font(.title2).foregroundStyle(color)
                Text(title).font(.subheadline).foregroundStyle(color).multilineTextAlignment(.center).lineLimit(2)
            }
            .frame(maxWidth: .infinity, minHeight: 84)
            .padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 14).fill(LoRaTheme.background))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Device (§12.10)

public struct LoRaDeviceActions {
    public var onDetails: () -> Void = {}
    public var onRename: () -> Void = {}
    public var onChooseOther: () -> Void = {}
    public var onConnect: () -> Void = {}
    public var onDisconnect: () -> Void = {}
    public var onForget: () -> Void = {}

    public init(onDetails: @escaping () -> Void = {}, onRename: @escaping () -> Void = {}, onChooseOther: @escaping () -> Void = {},
                onConnect: @escaping () -> Void = {}, onDisconnect: @escaping () -> Void = {}, onForget: @escaping () -> Void = {}) {
        self.onDetails = onDetails
        self.onRename = onRename
        self.onChooseOther = onChooseOther
        self.onConnect = onConnect
        self.onDisconnect = onDisconnect
        self.onForget = onForget
    }
}

public struct LoRaDeviceContent: View {
    let state: LoRaDeviceState
    let actions: LoRaDeviceActions

    public init(state: LoRaDeviceState, actions: LoRaDeviceActions = LoRaDeviceActions()) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14).fill(LoRaTheme.accentSoft).frame(width: 60, height: 60)
                        Text("📡").font(.system(size: 30))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.name ?? GSecCoreL10n.tr("device")).font(.title2.weight(.semibold))
                        HStack(spacing: 6) {
                            Circle().fill(statusColor).frame(width: 10, height: 10)
                            Text(state.statusText).foregroundStyle(statusColor)
                        }
                        .font(.subheadline)
                    }
                }
                .padding(.vertical, 6)
            }
            if state.phase == .connected {
                Section {
                    if let battery = state.battery { LabeledContent(GSecCoreL10n.tr("device_battery"), value: battery) }
                    if let reception = state.reception {
                        HStack {
                            Text(GSecCoreL10n.tr("device_radio_reception"))
                            Spacer()
                            if reception.bars > 0 { LoRaSignalBars(bars: reception.bars) }
                            Text(reception.word).foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(GSecCoreL10n.tr("device_background"))
                            Text(GSecCoreL10n.tr("device_background_sub")).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(GSecCoreL10n.tr("device_background_value")).foregroundStyle(.secondary)
                    }
                    Button(action: actions.onDetails) {
                        HStack {
                            Text(GSecCoreL10n.tr("device_details")).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                } header: {
                    Text(GSecCoreL10n.tr("device_section_status"))
                } footer: {
                    Text(GSecCoreL10n.tr("device_background_footer_ios"))
                }
                if let myName = state.myName {
                    Section(GSecCoreL10n.tr("device_my_name")) {
                        Button(action: actions.onRename) {
                            HStack {
                                Text(myName).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            } else if state.phase == .connecting {
                Section {
                    GSecCorePinNote()
                }
            }
            if let notice = state.notice {
                Section { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                Button(GSecCoreL10n.tr("device_choose_other"), action: actions.onChooseOther)
                if state.name != nil {
                    switch state.phase {
                    case .disconnected, .bluetoothOff, .pairingFailed:
                        Button(GSecCoreL10n.tr("connect"), action: actions.onConnect)
                    case .connected, .connecting:
                        Button(GSecCoreL10n.tr("device_disconnect"), action: actions.onDisconnect)
                    case .noDevice:
                        EmptyView()
                    }
                    Button(GSecCoreL10n.tr("device_forget"), role: .destructive, action: actions.onForget)
                }
            }
        }
    }

    private var statusColor: Color {
        switch state.phase {
        case .connected: .green
        case .connecting: .orange
        case .pairingFailed: .red
        default: .secondary
        }
    }
}

/// “Details”: radio, firmware, voltage, capacities.
public struct LoRaDeviceDetailsContent: View {
    let state: LoRaDeviceState

    public init(state: LoRaDeviceState) { self.state = state }

    public var body: some View {
        List {
            if let radio = state.radio { LabeledContent(GSecCoreL10n.tr("device_radio"), value: radio) }
            if let firmware = state.firmware { LabeledContent(GSecCoreL10n.tr("device_firmware"), value: firmware) }
            if let voltage = state.voltage { LabeledContent(GSecCoreL10n.tr("device_voltage"), value: voltage) }
            if let contacts = state.contactsCapacity { Text(contacts) }
            if let groups = state.groupsCapacity { Text(groups) }
        }
    }
}

public struct GSecCorePinNote: View {
    public init() {}

    public var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "key.fill").foregroundStyle(LoRaTheme.accent)
            Text(GSecCoreL10n.tr("pin_hint")).font(.footnote)
        }
    }
}

/// A device found while searching.
public struct LoRaFoundDevice: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var advertisedName: String
    public var rssi: Int

    public init(id: UUID, name: String, advertisedName: String, rssi: Int) {
        self.id = id
        self.name = name
        self.advertisedName = advertisedName
        self.rssi = rssi
    }
}

/// Search results while pairing.
public struct LoRaScanContent: View {
    let devices: [LoRaFoundDevice]
    let onSelect: (LoRaFoundDevice) -> Void

    public init(devices: [LoRaFoundDevice], onSelect: @escaping (LoRaFoundDevice) -> Void) {
        self.devices = devices
        self.onSelect = onSelect
    }

    public var body: some View {
        List {
            Section {
                if devices.isEmpty {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(GSecCoreL10n.tr("searching")).foregroundStyle(.secondary)
                    }
                    Text(GSecCoreL10n.tr("no_devices_hint")).font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(devices) { device in
                    Button {
                        onSelect(device)
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(device.name)
                                Text(device.advertisedName).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(device.rssi) dBm").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                }
            } footer: {
                Text(GSecCoreL10n.tr("pin_hint"))
            }
        }
    }
}

// MARK: - Add (§12.9)

public struct LoRaAddActions {
    public var onScanQR: () -> Void = {}
    public var onFromGsec: () -> Void = {}
    public var onManual: () -> Void = {}
    public var onAddHeard: (String) -> Void = { _ in }
    public var onShareMine: () -> Void = {}
    public var onAnnounce: () -> Void = {}

    public init(onScanQR: @escaping () -> Void = {}, onFromGsec: @escaping () -> Void = {}, onManual: @escaping () -> Void = {},
                onAddHeard: @escaping (String) -> Void = { _ in }, onShareMine: @escaping () -> Void = {},
                onAnnounce: @escaping () -> Void = {}) {
        self.onScanQR = onScanQR
        self.onFromGsec = onFromGsec
        self.onManual = onManual
        self.onAddHeard = onAddHeard
        self.onShareMine = onShareMine
        self.onAnnounce = onAnnounce
    }
}

public struct LoRaAddContent: View {
    let state: LoRaAddState
    let actions: LoRaAddActions

    public init(state: LoRaAddState, actions: LoRaAddActions = LoRaAddActions()) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        List {
            Section {
                Button(action: actions.onScanQR) { Label(GSecCoreL10n.tr("add_scan_qr"), systemImage: "qrcode.viewfinder") }
                Button(action: actions.onFromGsec) {
                    HStack {
                        Label(GSecCoreL10n.tr("add_from_gsec"), systemImage: "person.crop.circle")
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                Button(action: actions.onManual) { Label(GSecCoreL10n.tr("add_manual"), systemImage: "keyboard") }
            } footer: {
                Text(GSecCoreL10n.tr("add_gsec_footer"))
            }
            .foregroundStyle(LoRaTheme.accent)
            if !state.heardNearby.isEmpty {
                Section(GSecCoreL10n.tr("add_heard_nearby")) {
                    ForEach(state.heardNearby) { row in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.title)
                                Text("\(row.heard) · \(row.route)").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(GSecCoreL10n.tr("add")) { actions.onAddHeard(row.id) }
                                .foregroundStyle(LoRaTheme.accent)
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
            Section {
                Button(GSecCoreL10n.tr("add_share_mine"), action: actions.onShareMine).disabled(state.ownContactLink == nil)
                Button(GSecCoreL10n.tr("add_announce"), action: actions.onAnnounce)
            } header: {
                Text(GSecCoreL10n.tr("add_my_contact"))
            } footer: {
                Text(GSecCoreL10n.tr("add_announce_footer"))
            }
            .foregroundStyle(LoRaTheme.accent)
        }
    }
}

/// “Enter manually (public key)”.
public struct LoRaManualAddContent: View {
    @Binding var publicKey: String
    @Binding var name: String
    let error: String?
    let onAdd: () -> Void

    public init(publicKey: Binding<String>, name: Binding<String>, error: String?, onAdd: @escaping () -> Void) {
        _publicKey = publicKey
        _name = name
        self.error = error
        self.onAdd = onAdd
    }

    public var body: some View {
        Form {
            Section(GSecCoreL10n.tr("public_key")) {
                TextField(GSecCoreL10n.tr("public_key_placeholder"), text: $publicKey, axis: .vertical)
                    .font(.system(.body, design: .monospaced))
                    .loRaPlainInput()
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            Section {
                TextField(GSecCoreL10n.tr("contact_name_optional"), text: $name)
            }
            Section {
                Button(GSecCoreL10n.tr("add"), action: onAdd)
                    .foregroundStyle(LoRaTheme.accent)
                    .disabled(publicKey.isEmpty)
            }
        }
    }
}

/// “Out of range” (mockup 02b).
public struct LoRaOutOfRangeContent: View {
    let state: LoRaOutOfRangeState
    let onOpen: (String) -> Void
    let onCleanup: () -> Void

    public init(state: LoRaOutOfRangeState, onOpen: @escaping (String) -> Void = { _ in }, onCleanup: @escaping () -> Void = {}) {
        self.state = state
        self.onOpen = onOpen
        self.onCleanup = onCleanup
    }

    public var body: some View {
        List {
            Section {
                Text(GSecCoreL10n.tr("out_of_range_body")).font(.subheadline).foregroundStyle(.secondary).listRowSeparator(.hidden)
            }
            Section {
                ForEach(state.rows) { row in
                    Button { onOpen(row.id) } label: { LoRaContactRow(row: row) }.buttonStyle(.plain)
                }
            }
            if !state.cleanupKeys.isEmpty {
                Section {
                    Button(GSecCoreL10n.tr("cleanup_action", state.cleanupKeys.count), role: .destructive, action: onCleanup)
                } footer: {
                    Text(GSecCoreL10n.tr("cleanup_hint"))
                }
            }
        }
        .listStyle(.plain)
    }
}

/// Older network nodes (more than 24 h).
public struct LoRaNetworkListContent: View {
    let rows: [LoRaNetworkRowState]

    public init(rows: [LoRaNetworkRowState]) { self.rows = rows }

    public var body: some View {
        List(rows) { LoRaNetworkRow(row: $0) }.listStyle(.plain)
    }
}

/// A QR code with a caption and “Copy link”.
public struct LoRaQRContent: View {
    let title: String
    let link: String

    public init(title: String, link: String) {
        self.title = title
        self.link = link
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Text(title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                LoRaQRImage(text: link)
                    .frame(width: 260, height: 260)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 20).fill(Color.white))
                Text(link).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).multilineTextAlignment(.center)
                Button(GSecCoreL10n.tr("group_copy_link")) { LoRaPasteboard.copy(link) }
                    .foregroundStyle(LoRaTheme.accent)
            }
            .padding(24)
        }
    }
}

/// “Choose from gSec contacts”: encrypted one-to-one DMs.
public struct LoRaGsecPickerContent: View {
    let rooms: [LoRaGsecRoomState]
    let onPick: (LoRaGsecRoomState) -> Void

    public init(rooms: [LoRaGsecRoomState], onPick: @escaping (LoRaGsecRoomState) -> Void) {
        self.rooms = rooms
        self.onPick = onPick
    }

    public var body: some View {
        List {
            if rooms.isEmpty {
                Text(GSecCoreL10n.tr("add_gsec_empty")).foregroundStyle(.secondary)
            }
            ForEach(rooms) { room in
                Button { onPick(room) } label: {
                    HStack(spacing: 12) {
                        Circle().fill(Color.secondary.opacity(0.25))
                            .frame(width: 36, height: 36)
                            .overlay(Text(String(room.name.prefix(1)).uppercased()).font(.headline))
                        Text(room.name).foregroundStyle(.primary)
                    }
                }
            }
        }
        .listStyle(.plain)
    }
}

/// “New conversation”: saved people.
public struct LoRaContactPickerContent: View {
    let rows: [LoRaContactRowState]
    let onPick: (String) -> Void

    public init(rows: [LoRaContactRowState], onPick: @escaping (String) -> Void) {
        self.rows = rows
        self.onPick = onPick
    }

    public var body: some View {
        List {
            if rows.isEmpty { Text(GSecCoreL10n.tr("contacts_empty")).foregroundStyle(.secondary) }
            ForEach(rows) { row in
                Button { onPick(row.id) } label: { LoRaContactRow(row: row) }.buttonStyle(.plain)
            }
        }
        .listStyle(.plain)
    }
}
