// GSEC (LORA-CORE, LORA-PHASE2): the “LoRa” tab — its own world with “Conversations | Contacts | Groups | Network”, the
// device behind the chip and “+” (spec §12). Everything is pushed on one NavigationStack owned by the root (no sheets
// attached to list rows: SwiftUI tears them down when a list re-renders).
import GSecCoreKit
import SwiftUI

enum LoRaScreen: Hashable {
    case scan
    case device
    case deviceDetails
    case conversation(String)
    case profile(String)
    case add
    case manualAdd
    case outOfRange
    case networkOlder
    case qr(title: String, link: String)
    case gsecPicker
    case newConversation
    case scanQR
}

/// Opens a LoRa conversation from outside (a tapped notification).
@MainActor
public final class LoRaNavigator: ObservableObject {
    public static let shared = LoRaNavigator()
    @Published public var pendingConversation: String?

    public func open(conversationID: String) { pendingConversation = conversationID }
}

public struct GSecCoreTabView: View {
    @ObservedObject var session: GSecCoreSession
    @ObservedObject var navigator: LoRaNavigator
    /// Opens a gsec room (“Message over the internet”).
    let openRoom: (String) -> Void
    @State private var path: [LoRaScreen] = []
    @State private var segment: LoRaSegment = .conversations
    @State private var search = ""
    @State private var draft: [String: String] = [:]
    @State private var manualKey = ""
    @State private var manualName = ""
    @State private var manualError: String?
    @State private var routeMessage: String?
    @State private var isFindingRoute = false
    @State private var gsecRooms: [GSecCoreRoomInfo] = []
    @State private var alert: LoRaAlert?
    @State private var input = ""

    public init(session: GSecCoreSession, navigator: LoRaNavigator = .shared, openRoom: @escaping (String) -> Void = { _ in }) {
        self.session = session
        self.navigator = navigator
        self.openRoom = openRoom
    }

    public var body: some View {
        NavigationStack(path: $path) {
            LoRaHomeContent(state: session.homeState(), segment: $segment, search: $search,
                            actions: LoRaHomeActions(onChip: { path.append(.device) },
                                                     onConnect: { path.append(.scan) },
                                                     onOpenConversation: { openConversation($0) },
                                                     onOpenContact: { openConversation(LoRaConversationID.contact($0).rawValue) },
                                                     onOutOfRange: { path.append(.outOfRange) },
                                                     onNetworkOlder: { path.append(.networkOlder) }))
                .navigationTitle(GSecCoreL10n.tr("title"))
                .toolbar { ToolbarItem(placement: .primaryAction) { plusButton } }
                .navigationDestination(for: LoRaScreen.self, destination: destination)
                .onAppear {
                    session.connectIfRemembered()
                    openPendingConversation()
                }
        }
        .tint(LoRaTheme.accent)
        .onChange(of: navigator.pendingConversation) { _, _ in openPendingConversation() }
        .alert(alert?.title ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } }), presenting: alert) { alert in
            alertActions(alert)
        } message: { alert in
            if let message = alert.message { Text(message) }
        }
        .onChange(of: session.notice) { _, notice in
            guard let notice, path.last != .device else { return }
            alert = .info(notice)
            session.notice = nil
        }
    }

    // MARK: “+”

    @ViewBuilder private var plusButton: some View {
        switch segment {
        case .groups:
            Menu {
                Button(GSecCoreL10n.tr("group_create_private")) { input = ""; alert = .createPrivate }
                Button(GSecCoreL10n.tr("group_add_qr")) { path.append(.scanQR) }
                Button(GSecCoreL10n.tr("group_join_public")) { groupResult(session.joinPublicGroup()) }
                Button(GSecCoreL10n.tr("group_join_hashtag")) { input = ""; alert = .joinHashtag }
            } label: { Image(systemName: "plus") }
                .accessibilityLabel(GSecCoreL10n.tr("add"))
        case .conversations:
            Button { path.append(.newConversation) } label: { Image(systemName: "plus") }
                .accessibilityLabel(GSecCoreL10n.tr("new_conversation"))
        case .contacts, .network:
            Button { path.append(.add) } label: { Image(systemName: "plus") }
                .accessibilityLabel(GSecCoreL10n.tr("add_title"))
        }
    }

    // MARK: Screens

    @ViewBuilder private func destination(_ screen: LoRaScreen) -> some View {
        switch screen {
        case .scan:
            LoRaScanContent(devices: session.foundDevices) { found in
                if let device = session.devices.first(where: { $0.id == found.id }) { session.connect(device) }
                path = [.device]
            }
            .navigationTitle(GSecCoreL10n.tr("find"))
            .onAppear { session.startScan() }
            .onDisappear { session.stopScan() }
        case .device:
            LoRaDeviceContent(state: session.deviceState(),
                              actions: LoRaDeviceActions(onDetails: { path.append(.deviceDetails) },
                                                         onRename: { input = session.client.selfInfo?.name ?? ""; alert = .renameNode },
                                                         onChooseOther: { path.append(.scan) },
                                                         onConnect: { session.reconnect() },
                                                         onDisconnect: { session.disconnect() },
                                                         onForget: { session.forgetDevice(); path = [] }))
                .navigationTitle(GSecCoreL10n.tr("device_title"))
                .loRaInlineTitle()
        case .deviceDetails:
            LoRaDeviceDetailsContent(state: session.deviceState())
                .navigationTitle(GSecCoreL10n.tr("device_details"))
                .loRaInlineTitle()
        case .conversation(let id):
            conversation(id)
        case .profile(let key):
            if let state = session.profileState(key) {
                LoRaProfileContent(state: state, routeMessage: routeMessage, isFindingRoute: isFindingRoute,
                                   actions: LoRaProfileActions(
                                       onWriteLoRa: { openConversation(LoRaConversationID.contact(key).rawValue) },
                                       onWriteInternet: {
                                           if let room = session.store?.contact(key)?.gsecRoomID { openRoom(room) }
                                       },
                                       onShareQR: {
                                           if let link = session.contactLink(publicKey: key) { path.append(.qr(title: state.title, link: link)) }
                                       },
                                       onRename: { input = session.store?.contact(key)?.alias ?? state.title; alert = .renameContact(key) },
                                       onFindRoute: { findRoute(key) },
                                       onRemove: { alert = .removeContact(key, state.title) }))
                    .loRaInlineTitle()
                    .onDisappear { routeMessage = nil }
            }
        case .add:
            LoRaAddContent(state: session.addState(),
                           actions: LoRaAddActions(onScanQR: { path.append(.scanQR) },
                                                   onFromGsec: { path.append(.gsecPicker) },
                                                   onManual: { path.append(.manualAdd) },
                                                   onAddHeard: { key in
                                                       let name = session.store?.contact(key)?.name ?? ""
                                                       session.addContact(publicKeyHex: key, name: name)
                                                   },
                                                   onShareMine: {
                                                       if let link = session.ownContactLink {
                                                           path.append(.qr(title: GSecCoreL10n.tr("add_my_contact"), link: link))
                                                       }
                                                   },
                                                   onAnnounce: announce))
                .navigationTitle(GSecCoreL10n.tr("add_title"))
                .loRaInlineTitle()
        case .manualAdd:
            LoRaManualAddContent(publicKey: $manualKey, name: $manualName, error: manualError, onAdd: addManual)
                .navigationTitle(GSecCoreL10n.tr("add_manual"))
                .loRaInlineTitle()
        case .outOfRange:
            let state = session.outOfRangeState()
            LoRaOutOfRangeContent(state: state,
                                  onOpen: { openConversation(LoRaConversationID.contact($0).rawValue) },
                                  onCleanup: { session.removeFromBoard(publicKeys: state.cleanupKeys) })
                .navigationTitle(GSecCoreL10n.tr("out_of_range_title"))
        case .networkOlder:
            LoRaNetworkListContent(rows: session.olderNetworkRows())
                .navigationTitle(GSecCoreL10n.tr("network_older_title"))
        case .qr(let title, let link):
            LoRaQRContent(title: title, link: link)
                .loRaInlineTitle()
        case .gsecPicker:
            LoRaGsecPickerContent(rooms: gsecRooms.map { LoRaGsecRoomState(id: $0.roomID, name: pickerName($0)) }) { picked in
                guard let room = gsecRooms.first(where: { $0.roomID == picked.id }) else { return }
                Task {
                    let text = await session.requestKeyExchange(room: room)
                    alert = .info(text)
                    path = []
                    segment = .contacts
                }
            }
            .navigationTitle(GSecCoreL10n.tr("add_from_gsec"))
            .loRaInlineTitle()
            .task { gsecRooms = await session.gsecDirectRooms() }
        case .newConversation:
            LoRaContactPickerContent(rows: session.savedPeopleRows()) { key in
                path.removeLast()
                openConversation(LoRaConversationID.contact(key).rawValue)
            }
            .navigationTitle(GSecCoreL10n.tr("new_conversation"))
            .loRaInlineTitle()
        case .scanQR:
            scanner
        }
    }

    @ViewBuilder private func conversation(_ id: String) -> some View {
        if let state = session.conversationState(id) {
            LoRaConversationContent(state: state,
                                    text: Binding(get: { draft[id] ?? "" }, set: { draft[id] = $0 }),
                                    actions: LoRaConversationActions(
                                        onSend: { text in
                                            if let conversationID = LoRaConversationID(rawValue: id) {
                                                session.send(text: text, conversationID: conversationID)
                                            }
                                        },
                                        onRetry: { session.retry(messageID: $0) },
                                        onDelete: { session.deleteMessage(id: $0) },
                                        onInfo: {
                                            if let key = state.contactKey {
                                                path.append(.profile(key))
                                            } else if case .group(let secret) = LoRaConversationID(rawValue: id) {
                                                alert = .groupMenu(secret, state.title)
                                            }
                                        },
                                        onAcknowledgePublic: {
                                            if case .group(let secret) = LoRaConversationID(rawValue: id) {
                                                session.acknowledgePublicWarning(secretHex: secret)
                                            }
                                        }))
                .loRaInlineTitle()
                .onAppear { session.markRead(id) }
                .onChange(of: state.bubbles.count) { _, _ in session.markRead(id) }
        }
    }

    @ViewBuilder private var scanner: some View {
        #if os(iOS)
        LoRaQRScannerView { code in
            path.removeLast()
            handleScanned(code)
        }
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle(GSecCoreL10n.tr("add_scan_qr"))
        .loRaInlineTitle()
        #else
        Text(GSecCoreL10n.tr("qr_camera_unavailable"))
        #endif
    }

    // MARK: Actions

    private func openConversation(_ id: String) {
        session.markRead(id)
        path.append(.conversation(id))
    }

    private func openPendingConversation() {
        guard let id = navigator.pendingConversation else { return }
        navigator.pendingConversation = nil
        segment = LoRaConversationID(rawValue: id)?.isGroup == true ? .groups : .conversations
        path = [.conversation(id)]
        session.markRead(id)
    }

    private func pickerName(_ room: GSecCoreRoomInfo) -> String {
        room.otherUserID.flatMap { session.displayName(userID: $0) } ?? room.name
    }

    private func addManual() {
        switch session.addContact(publicKeyHex: manualKey, name: manualName) {
        case .invalid:
            manualError = GSecCoreL10n.tr("invalid_public_key")
        case .infrastructure, .added:
            manualError = nil
            manualKey = ""
            manualName = ""
            path = []
            segment = .contacts
        }
    }

    private func announce() {
        session.announce { result in
            switch result {
            case .sent: alert = .info(GSecCoreL10n.tr("add_announce_done"))
            case .tooSoon: alert = .info(GSecCoreL10n.tr("add_announce_too_soon"))
            case .notReady: alert = .info(GSecCoreL10n.tr("connect_first"))
            }
        }
    }

    private func findRoute(_ key: String) {
        isFindingRoute = true
        routeMessage = nil
        session.findRoute(publicKey: key) { message in
            isFindingRoute = false
            routeMessage = message
        }
    }

    private func groupResult(_ result: GSecCoreGroupResult) {
        switch result {
        case .added:
            segment = .groups
            path = []
        case .invalidName:
            break
        case .noSlot(let max):
            alert = .info(GSecCoreL10n.tr("group_no_slot", max))
        }
    }

    private func handleScanned(_ code: String) {
        guard let qr = LoRaQR.parse(code) else { alert = .info(GSecCoreL10n.tr("qr_invalid")); return }
        switch qr {
        case .contact(let name, let key, let type):
            if session.addContact(publicKeyHex: key, name: name, type: type) == .infrastructure {
                alert = .info(GSecCoreL10n.tr("qr_infrastructure"))
                segment = .network
            } else {
                segment = .contacts
            }
            path = []
        case .channel(let name, let secret):
            groupResult(session.addGroup(name: name, secretHex: secret))
        case .signedAdvert(let packet):
            session.importSignedAdvert(packet) { ok in
                if !ok { alert = .info(GSecCoreL10n.tr("contact_failed")) }
            }
            segment = .contacts
            path = []
        }
    }

    // MARK: Alerts

    @ViewBuilder private func alertActions(_ alert: LoRaAlert) -> some View {
        switch alert {
        case .info:
            Button(GSecCoreL10n.tr("got_it")) {}
        case .createPrivate:
            TextField(GSecCoreL10n.tr("group_name"), text: $input)
            Button(GSecCoreL10n.tr("add")) { groupResult(session.createPrivateGroup(name: input)) }
            Button(GSecCoreL10n.tr("cancel"), role: .cancel) {}
        case .joinHashtag:
            TextField(GSecCoreL10n.tr("group_hashtag_placeholder"), text: $input).loRaPlainInput()
            Button(GSecCoreL10n.tr("add")) { groupResult(session.joinHashtagGroup(input)) }
            Button(GSecCoreL10n.tr("cancel"), role: .cancel) {}
        case .renameContact(let key):
            TextField(GSecCoreL10n.tr("name"), text: $input)
            Button(GSecCoreL10n.tr("save")) { session.rename(publicKey: key, alias: input) }
            Button(GSecCoreL10n.tr("cancel"), role: .cancel) {}
        case .renameNode:
            TextField(GSecCoreL10n.tr("name"), text: $input)
            Button(GSecCoreL10n.tr("save")) { session.setNodeName(input) { _ in } }
            Button(GSecCoreL10n.tr("cancel"), role: .cancel) {}
        case .removeContact(let key, _):
            Button(GSecCoreL10n.tr("remove"), role: .destructive) {
                session.removeContact(publicKey: key)
                path = []
            }
            Button(GSecCoreL10n.tr("cancel"), role: .cancel) {}
        case .groupMenu(let secret, let name):
            if let link = session.groupLink(secretHex: secret) {
                Button(GSecCoreL10n.tr("group_share")) { path.append(.qr(title: name, link: link)) }
                Button(GSecCoreL10n.tr("group_copy_link")) { LoRaPasteboard.copy(link) }
            }
            Button(GSecCoreL10n.tr("group_remove"), role: .destructive) {
                DispatchQueue.main.async { self.alert = .removeGroup(secret, name) }
            }
            Button(GSecCoreL10n.tr("cancel"), role: .cancel) {}
        case .removeGroup(let secret, _):
            Button(GSecCoreL10n.tr("remove"), role: .destructive) {
                session.removeGroup(secretHex: secret)
                path = []
            }
            Button(GSecCoreL10n.tr("cancel"), role: .cancel) {}
        }
    }
}

enum LoRaAlert: Equatable {
    case info(String)
    case createPrivate
    case joinHashtag
    case renameContact(String)
    case renameNode
    case removeContact(String, String)
    case groupMenu(String, String)
    case removeGroup(String, String)

    var title: String {
        switch self {
        case .info(let text): text
        case .createPrivate: GSecCoreL10n.tr("group_create_private")
        case .joinHashtag: GSecCoreL10n.tr("group_join_hashtag")
        case .renameContact: GSecCoreL10n.tr("profile_rename")
        case .renameNode: GSecCoreL10n.tr("device_my_name")
        case .removeContact: GSecCoreL10n.tr("profile_remove")
        case .groupMenu(_, let name): name
        case .removeGroup: GSecCoreL10n.tr("group_remove")
        }
    }

    var message: String? {
        switch self {
        case .removeContact(_, let name): GSecCoreL10n.tr("profile_remove_confirm", name)
        case .removeGroup(_, let name): GSecCoreL10n.tr("group_remove_confirm", name)
        case .joinHashtag: GSecCoreL10n.tr("groups_hashtag_caption")
        default: nil
        }
    }
}
