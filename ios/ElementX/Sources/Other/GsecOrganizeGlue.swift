//
// GSEC (L2-B): gsec lab — the bridge between the GsecOrganize package (folders, saved messages, no forwarding;
// all logic, codecs, view models and views, tested with `swift test` in Components/GsecOrganize) and the
// Matrix Rust SDK / Element X types.
//
//   account data  eu.geopot.gsec.folders, eu.geopot.gsec.saved_messages  (ClientProxy: GsecAccountDataAccess)
//   room state    eu.geopot.gsec.no_forward                             (JoinedRoomProxy: GsecRoomStateAccess)
//   room state    eu.geopot.gsec.channel (read only, for the "Channels" folder rule)
//
// The SDK has no observer for custom global account data, so the account data is re-read from the local store
// (filled by the sync) every 30 s while the room list is shown, on returning to the foreground and before
// every write; saved-room creation additionally reads the server copy first.
//

import Combine
import Foundation
import MatrixRustSDK
import GsecOrganize
import UIKit

// MARK: - Account data access

/// Implemented by `ClientProxy` (which owns the SDK client).
protocol GsecAccountDataAccess: AnyObject {
    var gsecUserID: String { get }
    /// Homeserver URL and access token for direct client-server API reads.
    func gsecSession() -> (homeserverURL: String, accessToken: String)?
    /// The content JSON of a global account data event in the local store (nil = not set / not synced yet).
    func gsecAccountData(eventType: String) async -> String?
    func gsecSetAccountData(eventType: String, content: String) async -> Bool
}

enum GsecAccountDataFetch {
    case content(String)
    case notSet
    case failed
}

extension GsecAccountDataAccess {
    /// `GET /_matrix/client/v3/user/{userId}/account_data/{type}` — the server copy, used before creating anything.
    func gsecFetchAccountData(eventType: String) async -> GsecAccountDataFetch {
        guard let session = gsecSession(), var components = URLComponents(string: session.homeserverURL) else { return .failed }
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))
        let user = gsecUserID.addingPercentEncoding(withAllowedCharacters: allowed) ?? gsecUserID
        let type = eventType.addingPercentEncoding(withAllowedCharacters: allowed) ?? eventType
        let basePath = components.percentEncodedPath.hasSuffix("/") ? String(components.percentEncodedPath.dropLast()) : components.percentEncodedPath
        components.percentEncodedPath = basePath + "/_matrix/client/v3/user/\(user)/account_data/\(type)"
        guard let url = components.url else { return .failed }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200: return .content(String(data: data, encoding: .utf8) ?? "{}")
            case 404: return .notSet
            default: return .failed
            }
        } catch {
            MXLog.warning("GSEC: account data fetch \(eventType) failed: \(error)")
            return .failed
        }
    }
}

// MARK: - Session (folders + saved messages)

@MainActor
final class GsecOrganizeSession {
    static let shared = GsecOrganizeSession()

    let folders = GsecFoldersModel()
    let saved = GsecSavedMessagesModel()

    private weak var clientProxy: ClientProxyProtocol?
    private var userID: String?
    private var cancellables = Set<AnyCancellable>()
    private var openRoomHandler: ((String) -> Void)?
    /// The saved-messages record kept for the account data, nil until known.
    private var savedRecord: GsecSavedMessagesRecord?
    private var resolveTask: Task<String?, Never>?

    private init() {
        saved.resolveRoom = { [weak self] create in await self?.resolveSavedRoom(create: create) }
        saved.openRoom = { [weak self] roomID in self?.openRoomHandler?(roomID) }
    }

    /// Called by the home screen; safe to call repeatedly.
    func configure(clientProxy: ClientProxyProtocol, openRoom: @escaping (String) -> Void) {
        openRoomHandler = openRoom
        guard clientProxy.userID != userID || self.clientProxy == nil else { return }
        self.clientProxy = clientProxy
        userID = clientProxy.userID
        cancellables.removeAll()
        savedRecord = nil
        folders.applyRemote(json: nil)
        folders.selectedFolderID = nil
        saved.update(GsecSavedRowState())

        let account = clientProxy as? GsecAccountDataAccess
        folders.persist = { [weak account] json in
            await account?.gsecSetAccountData(eventType: GsecOrganizeEventType.folders, content: json) ?? false
        }
        let ownUserID = clientProxy.userID
        folders.channelLookup = { roomID -> Bool? in
            switch await GsecStateFetcher.shared.fetch(userID: ownUserID, roomID: roomID, eventType: GsecOrganizeEventType.channel) {
            case .content(let json):
                return GsecOrganizeSession.isChannelContent(json)
            case .notSet:
                return false
            case .failed:
                return nil
            }
        }

        // GSEC (R-2701-IOS C): the “Channels” tab lists all channels, not only those of a channel folder.
        folders.detectsAllChannels = true

        clientProxy.staticRoomSummaryProvider.roomListPublisher
            .throttle(for: .seconds(1), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] summaries in self?.updateRooms(summaries) }
            .store(in: &cancellables)

        Timer.publish(every: 30, on: .main, in: .common)
            .autoconnect()
            .map { _ in () }
            .merge(with: NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification).map { _ in () })
            .sink { [weak self] _ in Task { await self?.refreshAccountData() } }
            .store(in: &cancellables)

        Task { await refreshAccountData() }
    }

    /// A channel's state content (any non-empty object counts; the channels feature owns its schema).
    nonisolated static func isChannelContent(_ json: String) -> Bool {
        guard let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return !object.isEmpty
    }

    // MARK: Home screen helpers

    /// The saved room is pinned (and left out of the regular list) only in the plain "All" list.
    func showsPinnedSaved(isSearching: Bool, hasSpaceFilter: Bool, isFiltering: Bool) -> Bool {
        !isSearching && !hasSpaceFilter && !isFiltering && folders.selectedFolderID == nil
    }

    var pinnedSavedRoomID: String? { saved.roomID }

    // MARK: Rooms

    private func updateRooms(_ summaries: [RoomSummary]) {
        folders.updateChats(summaries.compactMap { summary -> GsecChatInfo? in
            guard summary.isJoined, !summary.isSpace, !summary.isTombstoned else { return nil }
            return GsecChatInfo(id: summary.id,
                                name: summary.name,
                                kind: summary.isDirect ? .direct : .group,
                                isUnread: summary.hasUnreadNotifications || summary.hasUnreadMentions || summary.isMarkedUnread,
                                isMuted: summary.isMuted)
        })
        updateSavedRow(summaries)
    }

    private func updateSavedRow(_ summaries: [RoomSummary]? = nil) {
        guard let roomID = savedRecord?.roomID else {
            saved.update(GsecSavedRowState())
            return
        }
        let list = summaries ?? clientProxy?.staticRoomSummaryProvider.roomListPublisher.value ?? []
        guard let summary = list.first(where: { $0.id == roomID }), summary.isJoined else {
            saved.update(GsecSavedRowState()) // left or not synced yet → offer to (re)create
            return
        }
        saved.update(GsecSavedRowState(roomID: roomID,
                                       lastMessage: summary.lastMessage.map { String($0.characters) },
                                       lastMessageDate: summary.lastMessageDate,
                                       unreadCount: Int(summary.unreadMessagesCount)))
    }

    // MARK: Account data

    private var createdHereKey: String { "gsecSavedMessagesCreatedHere.\(userID ?? "")" }

    private var createdHere: GsecSavedMessagesRecord? {
        get { GsecSavedMessagesRecord.decode(UserDefaults.standard.string(forKey: createdHereKey)) }
        set { UserDefaults.standard.set(newValue?.encoded(), forKey: createdHereKey) }
    }

    func refreshAccountData() async {
        guard let account = clientProxy as? GsecAccountDataAccess else { return }
        folders.applyRemote(json: await account.gsecAccountData(eventType: GsecOrganizeEventType.folders))

        let local = GsecSavedMessagesRecord.decode(await account.gsecAccountData(eventType: GsecOrganizeEventType.savedMessages))
        // Only a room this device created and is still in may compete (a left room must never win back).
        let joinedIDs = Set((clientProxy?.staticRoomSummaryProvider.roomListPublisher.value ?? []).filter(\.isJoined).map(\.id))
        let mine = createdHere.flatMap { joinedIDs.contains($0.roomID) ? $0 : nil }
        guard resolveTask == nil else { return } // a creation is in progress; it applies the result itself
        await apply(GsecSavedMessagesResolution.resolve(server: local, createdHere: mine), account: account)
    }

    private func apply(_ resolution: GsecSavedMessagesResolution, account: GsecAccountDataAccess) async {
        if case .useAndWrite(let record) = resolution {
            _ = await account.gsecSetAccountData(eventType: GsecOrganizeEventType.savedMessages, content: record.encoded())
        }
        savedRecord = resolution.record
        folders.savedRoomID = savedRecord?.roomID
        updateSavedRow()
    }

    /// The saved room's ID: from the server's account data (authoritative), or — when `create` is true and there is
    /// none (or the user has left it) — a newly created encrypted room. Re-checks the server after creating so that
    /// a room created by another device at the same time is detected (oldest wins, see GsecSavedMessagesRecord).
    func resolveSavedRoom(create: Bool) async -> String? {
        if let resolveTask { return await resolveTask.value } // tap on the row and "Save" at the same time: one room
        let task = Task { await performResolveSavedRoom(create: create) }
        resolveTask = task
        let roomID = await task.value
        resolveTask = nil
        return roomID
    }

    private func performResolveSavedRoom(create: Bool) async -> String? {
        guard let clientProxy, let account = clientProxy as? GsecAccountDataAccess else { return nil }

        var server: GsecSavedMessagesRecord?
        switch await account.gsecFetchAccountData(eventType: GsecOrganizeEventType.savedMessages) {
        case .content(let json): server = GsecSavedMessagesRecord.decode(json)
        case .notSet: server = nil
        case .failed: server = GsecSavedMessagesRecord.decode(await account.gsecAccountData(eventType: GsecOrganizeEventType.savedMessages))
        }

        // A recorded room the user is no longer in can't be used (a private room without members is dead).
        if let record = server, await !isJoined(record.roomID, clientProxy: clientProxy) { server = nil }
        var mine = createdHere
        if let record = mine, await !isJoined(record.roomID, clientProxy: clientProxy) {
            mine = nil
            createdHere = nil
        }

        let resolution = GsecSavedMessagesResolution.resolve(server: server, createdHere: mine)
        if resolution != .create {
            await apply(resolution, account: account)
            return savedRecord?.roomID
        }
        guard create else { return nil }

        let parameters = CreateRoomParameters(name: GsecOrganizeL10n.tr("org_saved_room_name"),
                                              topic: GsecOrganizeL10n.tr("org_saved_room_topic"),
                                              isEncrypted: true, // m.room.encryption in the initial state
                                              isDirect: false,
                                              visibility: .private,
                                              preset: .privateChat,
                                              userIDs: [], // only the user
                                              avatarURL: nil,
                                              powerLevelContentOverride: nil,
                                              joinRuleOverride: nil,
                                              historyVisibilityOverride: nil,
                                              aliasLocalPart: nil,
                                              isSpace: false)
        guard case .success(let roomID) = await clientProxy.createRoom(parameters) else { return nil }
        let record = GsecSavedMessagesRecord(roomID: roomID, createdTimestamp: UInt64(Date.now.timeIntervalSince1970 * 1000))
        createdHere = record

        // Race check: another device may have written its room in the meantime.
        var latest: GsecSavedMessagesRecord?
        if case .content(let json) = await account.gsecFetchAccountData(eventType: GsecOrganizeEventType.savedMessages) {
            latest = GsecSavedMessagesRecord.decode(json)
        }
        await apply(GsecSavedMessagesResolution.resolve(server: latest, createdHere: record), account: account)
        return savedRecord?.roomID
    }

    private func isJoined(_ roomID: String, clientProxy: ClientProxyProtocol) async -> Bool {
        if case .joined = await clientProxy.roomForIdentifier(roomID) { return true }
        return false
    }

    // MARK: Saving a message

    /// Copies a message into the saved room: text as a quote (sender · room · time), media by re-sending the same
    /// encrypted content (Element X's forwarding path — the file stays the same encrypted upload) plus a notice.
    func save(_ item: EventBasedTimelineItemProtocol, from roomProxy: JoinedRoomProxyProtocol,
              timelineController: TimelineControllerProtocol) async -> Bool {
        guard item.isForwardable, !GsecNoForwardStore.shared.isEnabled(roomProxy.id),
              let clientProxy, let savedRoomID = await resolveSavedRoom(create: true),
              case let .joined(target) = await clientProxy.roomForIdentifier(savedRoomID),
              let rawTarget = target as? GsecRoomStateAccess else {
            return false
        }

        let source = GsecSavedMessageSource(roomID: roomProxy.id,
                                            roomName: roomProxy.infoPublisher.value.displayName ?? roomProxy.id,
                                            eventID: item.id.eventID,
                                            senderID: item.sender.id,
                                            senderName: item.sender.displayName ?? "",
                                            date: item.timestamp)

        if item is TextRoomTimelineItem || item is NoticeRoomTimelineItem || item is EmoteRoomTimelineItem {
            let content = GsecSavedMessageContent.quote(text: item.body, source: source)
            return await rawTarget.gsecSendMessageEvent(eventType: "m.room.message", contentJSON: GsecSavedMessageContent.json(content)).isSuccess
        }

        guard let content = await timelineController.messageEventContent(for: item.id),
              case .success = await target.timeline.sendMessageEventContent(content) else {
            return false
        }
        let notice = GsecSavedMessageContent.mediaAttribution(source: source)
        _ = await rawTarget.gsecSendMessageEvent(eventType: "m.room.message", contentJSON: GsecSavedMessageContent.json(notice))
        return true
    }
}

private extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}

// MARK: - No forwarding

extension TimelineItemMenuAction {
    /// Actions that are taken away in a room with `eu.geopot.gsec.no_forward` on.
    var gsecIsRestrictedByNoForward: Bool {
        switch self {
        case .forward, .copy, .copyCaption, .translate, .downloadMedia, .gsecSaveToSaved:
            true
        default:
            false
        }
    }
}

enum GsecNoForwardSync {
    /// Loads the room's value (local store, then the server) and follows its changes. Keep the handles.
    static func start(_ roomProxy: JoinedRoomProxyProtocol) -> [TaskHandle] {
        guard let room = roomProxy as? GsecRoomStateAccess else { return [] }
        let roomID = room.id
        let userID = room.ownUserID
        let eventType = GsecOrganizeEventType.noForward

        let handle = room.gsecSubscribeToStateEvents(eventType: eventType) { contentJSON, timestamp in
            GsecNoForwardStore.shared.apply(roomID: roomID, enabled: GsecNoForwardContent.isEnabled(json: contentJSON), timestamp: timestamp)
        }

        Task {
            for event in await room.gsecLocalStateEvents(eventType: eventType) {
                GsecNoForwardStore.shared.apply(roomID: roomID, enabled: GsecNoForwardContent.isEnabled(json: event.contentJSON), timestamp: event.timestamp)
            }
            switch await GsecStateFetcher.shared.fetch(userID: userID, roomID: roomID, eventType: eventType) {
            case .content(let json):
                GsecNoForwardStore.shared.apply(roomID: roomID, enabled: GsecNoForwardContent.isEnabled(json: json), timestamp: 0)
            case .notSet:
                GsecNoForwardStore.shared.apply(roomID: roomID, enabled: false, timestamp: 0)
            case .failed:
                break // offline: keep what is known
            }
        }
        return handle.map { [$0] } ?? []
    }

    /// The room details toggle, wired to the room (admins only — power level for the state event).
    static func makeSettingModel(roomProxy: JoinedRoomProxyProtocol) -> GsecNoForwardSettingModel {
        let canEdit = (roomProxy is GsecRoomStateAccess)
            && (roomProxy.infoPublisher.value.powerLevels?.canOwnUser(sendStateEvent: stateEventTypeFromString(s: GsecOrganizeEventType.noForward)) ?? false)
        let model = GsecNoForwardSettingModel(roomID: roomProxy.id, canEdit: canEdit)
        model.keepAlive = start(roomProxy)
        model.send = { enabled in
            guard let room = roomProxy as? GsecRoomStateAccess else { return false }
            if case .success = await room.gsecSendStateEvent(eventType: GsecOrganizeEventType.noForward,
                                                              contentJSON: GsecNoForwardContent.json(enabled: enabled)) {
                return true
            }
            return false
        }
        return model
    }
}
