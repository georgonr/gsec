//
// GSEC (L2-D): gsec lab tools glue — scheduled / repeating messages, GIFs, local message search.
// All logic, models and screens live in Components/GsecTools (tested with `swift test`); this file only connects
// them to the session (send path, access token, room encryption state), the navigation (sheets on the chats split
// coordinator, like Element's room directory search) and the timeline (search indexing). See DECISIONS.md L2-D…, LAB-TELEGRAM.md.
//

import Combine
import Foundation
import MatrixRustSDK
import GsecTools
import SwiftUI

/// Hosts a GsecTools SwiftUI screen as a coordinator.
final class GsecToolsHostCoordinator: CoordinatorProtocol {
    private let view: AnyView

    init(_ view: AnyView) {
        self.view = view
    }

    func toPresentable() -> AnyView {
        view
    }
}

@MainActor
final class GsecToolsBridge {
    static let shared = GsecToolsBridge()

    private weak var navigationSplitCoordinator: NavigationSplitCoordinator?
    private var openEvent: ((_ roomID: String, _ eventID: String) -> Void)?
    private var clientProxy: ClientProxyProtocol?
    private(set) var accountID: String?
    /// Scheduled messages of the registered account (nil before a session registered).
    private(set) var engine: ScheduledMessagesEngine?
    private var gifProvider: CommonsGifProvider?
    private var backfillTask: Task<Void, Never>?

    // MARK: - Setup

    /// Called by ChatsTabFlowCoordinator, which owns the split coordinator of the chats tab.
    func register(_ coordinator: NavigationSplitCoordinator, userSession: UserSessionProtocol,
                  openEvent: @escaping (_ roomID: String, _ eventID: String) -> Void) {
        navigationSplitCoordinator = coordinator
        self.openEvent = openEvent
        let clientProxy = userSession.clientProxy
        let userID = clientProxy.userID
        guard userID != accountID || engine == nil else { return }
        self.clientProxy = clientProxy
        accountID = userID

        let delayedEvents = DelayedEventsClient(session: { Self.serverSession(userID: userID) })
        let engine = ScheduledMessagesEngine(accountID: userID,
                                             store: .appStore(),
                                             notifier: UserNotificationScheduleNotifier(),
                                             delayedEvents: delayedEvents,
                                             sendNow: { roomID, body in
            // The normal send path: end-to-end encrypted in encrypted rooms, like a typed message.
            guard case .joined(let room) = await clientProxy.roomForIdentifier(roomID) else { return false }
            switch await room.timeline.sendMessage(body, html: nil, inReplyToEventID: nil, intentionalMentions: .empty) {
            case .success: return true
            case .failure: return false
            }
        })
        engine.startForegroundTimer()
        self.engine = engine
        gifProvider = CommonsGifProvider(accessToken: { Self.serverSession(userID: userID)?.accessToken })
    }

    nonisolated static func serverSession(userID: String) -> GsecServerSession? {
        guard let session = GsecStateFetcher.shared.session(userID: userID),
              let url = URL(string: session.homeserverURL) else { return nil }
        return GsecServerSession(homeserverURL: url, accessToken: session.accessToken)
    }

    // MARK: - Background

    /// Called from the existing background app refresh: sends what is due and syncs the server side.
    func backgroundRefresh() async {
        guard let engine else { return }
        // Background refresh time is short: give up after 15 s (URLSession requests are cancelled with the task).
        let work = Task { await engine.tick(forceServerSync: true) }
        let timeout = Task {
            try? await Task.sleep(for: .seconds(15))
            work.cancel()
        }
        await work.value
        timeout.cancel()
    }

    // MARK: - Presentation

    private func present(_ view: some View) {
        guard let navigationSplitCoordinator else {
            MXLog.error("GSEC tools: presentation requested before the chats tab registered its split coordinator")
            return
        }
        navigationSplitCoordinator.setSheetCoordinator(GsecToolsHostCoordinator(AnyView(view)))
    }

    private func dismiss() {
        navigationSplitCoordinator?.setSheetCoordinator(nil)
    }

    /// Runs `action` once the sheet is gone (presenting another sheet while one is dismissing fails silently).
    private func dismiss(then action: @escaping () -> Void) {
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            action()
        }
    }

    // MARK: - Scheduled messages

    /// "Schedule message" from the composer's + menu.
    func presentScheduleSheet(roomProxy: JoinedRoomProxyProtocol) {
        guard let engine else { return }
        let roomID = roomProxy.id
        let roomName = roomProxy.infoPublisher.value.displayName ?? roomID
        Task {
            // Unknown counts as encrypted: the server only gets the text when the room is known to be unencrypted.
            let encryption = await (roomProxy as? GsecToolsRoomEncryption)?.gsecToolsEncryption() ?? .unknown
            let supported = encryption == .notEncrypted ? await engine.serverSupportsDelayedEvents() : false
            let mode = ScheduleModeResolver.mode(encryption: encryption, serverSupportsDelayedEvents: supported)
            present(ScheduleMessageSheet(roomName: roomName, mode: mode,
                                         onSave: { [weak self] body, date, rule in
                                             switch await engine.schedule(roomID: roomID, roomName: roomName, body: body,
                                                                          date: date, repeat: rule, mode: mode) {
                                             case .success:
                                                 self?.dismiss()
                                                 return nil
                                             case .failure(let problem):
                                                 return problem
                                             }
                                         },
                                         onCancel: { [weak self] in self?.dismiss() }))
        }
    }

    /// The scheduled messages of a room (room details) or of the account (roomID nil).
    func presentScheduledList(roomID: String?) {
        guard let engine else { return }
        present(ScheduledMessagesList(engine: engine, roomID: roomID, onClose: { [weak self] in self?.dismiss() }))
    }

    // MARK: - GIFs

    /// "GIF" from the composer's + menu. The chosen GIF is handed to the normal media upload preview, which uploads
    /// it as an encrypted file and sends an `m.image` (image/gif, w/h/size, body = file name).
    func presentGIFPicker(onPicked: @escaping (URL) -> Void) {
        guard let gifProvider else { return }
        let model = GifPickerModel(provider: gifProvider)
        present(GifPickerView(model: model,
                              onSend: { [weak self] item, data in
                                  guard let url = Self.writeTemporaryGIF(data, fileName: item.fileName) else { return }
                                  self?.dismiss { onPicked(url) }
                              },
                              onCancel: { [weak self] in self?.dismiss() }))
    }

    nonisolated static func writeTemporaryGIF(_ data: Data, fileName: String) -> URL? {
        let directory = URL.temporaryDirectory.appendingPathComponent("gsec-gif-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(fileName)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return url
        } catch {
            MXLog.error("GSEC tools: could not write the GIF: \(error)")
            return nil
        }
    }

    // MARK: - Search

    /// The local search screen, presented by the bridge (room details: fixed to that room).
    func presentSearch(roomID: String?, query: String = "") {
        present(makeSearchView(roomID: roomID, query: query,
                               onOpen: { [weak self] roomID, eventID in
                                   self?.dismiss { self?.openEvent?(roomID, eventID) }
                               },
                               onClose: { [weak self] in self?.dismiss() }))
    }

    /// The search screen for a caller that presents it itself (the Search tab).
    func makeSearchView(roomID: String?, query: String,
                        onOpen: @escaping @MainActor (String, String) -> Void,
                        onClose: @escaping () -> Void) -> some View {
        let accountID = accountID ?? ""
        // The model is built once by the view (@StateObject + autoclosure), not on every re-render of the caller.
        return GsecSearchView(model: GsecSearchModel(index: accountID.isEmpty ? nil : SearchIndexFeeder.shared.index(accountID: accountID),
                                                     query: query, roomID: roomID,
                                                     isBackfillEnabled: GsecSearchSettings.isBackfillEnabled,
                                                     onBackfillChanged: { [weak self] isOn in
                                                         GsecSearchSettings.isBackfillEnabled = isOn
                                                         if isOn { self?.startBackfill() } else { self?.stopBackfill() }
                                                     },
                                                     onWipe: { SearchIndexFeeder.shared.wipe(accountID: accountID) }),
                              onOpen: onOpen, onClose: onClose)
    }

    /// Indexes the recent history of every joined room (only when the user enabled it): loads up to
    /// `pages` × 50 older events per room through the normal timeline (which decrypts them) and feeds the index.
    func startBackfill(maxRooms: Int = 50, pages: Int = 2) {
        guard GsecSearchSettings.isBackfillEnabled, backfillTask == nil, let clientProxy, let accountID else { return }
        backfillTask = Task { [weak self] in
            defer { self?.backfillTask = nil }
            let summaries = clientProxy.staticRoomSummaryProvider.roomListPublisher.value.filter(\.isJoined).prefix(maxRooms)
            for summary in summaries {
                guard !Task.isCancelled else { return }
                guard case .joined(let room) = await clientProxy.roomForIdentifier(summary.id) else { continue }
                await room.subscribeForUpdates()
                for _ in 0..<pages {
                    guard !Task.isCancelled else { return }
                    if case .failure = await room.timeline.paginateBackwards(requestSize: 50) { break }
                }
                try? await Task.sleep(for: .milliseconds(500)) // let the item provider apply the diffs
                GsecToolsSearchIndexing.feed(room.timeline.timelineItemProvider.itemProxies, roomID: summary.id,
                                             roomName: summary.name, accountID: accountID)
            }
        }
    }

    func stopBackfill() {
        backfillTask?.cancel()
        backfillTask = nil
    }

    /// Called from the existing search backfill background task (charging + network).
    func runBackgroundBackfill() async {
        startBackfill()
        await backfillTask?.value
    }
}

/// Timeline hook: turns the items the app decrypted into index rows. Called off the main actor for every timeline
/// update; the feeder dedupes, so repeated items cost only a hash.
nonisolated enum GsecToolsSearchIndexing {
    static func feed(_ itemProxies: [TimelineItemProxy], roomID: String, roomName: String, accountID: String) {
        guard GsecSearchSettings.isEnabled, !accountID.isEmpty else { return }
        // Disappearing messages (D95) are never kept in the index: they must not outlive their lifetime here.
        if GsecRoomSettingsStore.shared.settings(for: roomID).maxLifetime != nil {
            SearchIndexFeeder.shared.removeRoom(accountID: accountID, roomID: roomID)
            return
        }
        let items = itemProxies.compactMap { proxy -> SearchFeedItem? in
            guard case .event(let event) = proxy else { return nil }
            // GSEC (L2-E): history cleared in this chat ("Clear history") is never indexed again.
            if GsecHistoryTimeline.isCleared(roomID: roomID, timestamp: event.timestamp) { return nil }
            return item(for: event, roomID: roomID, roomName: roomName)
        }
        SearchIndexFeeder.shared.feed(accountID: accountID, items: items)
    }

    static func item(for event: EventTimelineItemProxy, roomID: String, roomName: String) -> SearchFeedItem? {
        // Local echoes have no event ID yet; they are indexed once the server confirmed them.
        guard case .eventId(let eventID) = event.item.eventOrTransactionId else { return nil }
        guard case .msgLike(let content) = event.content else { return nil }
        let kind: IndexedMessageKind
        var text: String
        switch content.kind {
        case .message(let message):
            text = message.body
            switch message.msgType {
            case .text: kind = .text
            case .notice: kind = .notice
            case .emote: kind = .emote
            case .image(let image):
                kind = .image
                text = join(image.caption, image.filename)
            case .video(let video):
                kind = .video
                text = join(video.caption, video.filename)
            case .audio(let audio):
                kind = .audio
                text = join(audio.caption, audio.filename)
            case .file(let file):
                kind = .file
                text = join(file.caption, file.filename)
            case .location: kind = .location
            case .gallery: kind = .image
            case .other: kind = .text
            }
        case .sticker(let body, _, _):
            kind = .sticker
            text = body
        case .poll(let question, _, _, let answers, _, _, _):
            kind = .poll
            text = ([question] + answers.map(\.text)).joined(separator: "\n")
        case .redacted:
            return .removed(eventID: eventID)
        case .unableToDecrypt, .liveLocation, .other:
            return nil
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let sender = event.sender
        return .message(IndexedMessage(eventID: eventID, roomID: roomID, roomName: roomName,
                                       senderID: sender.id, senderName: sender.displayName ?? sender.id,
                                       timestamp: event.timestamp, kind: kind, body: text))
    }

    private static func join(_ caption: String?, _ fileName: String) -> String {
        guard let caption, !caption.isEmpty, caption != fileName else { return fileName }
        return caption + "\n" + fileName
    }
}

/// The room's encryption state as the server last reported it (JoinedRoomProxy conforms, see JoinedRoomProxy.swift).
protocol GsecToolsRoomEncryption {
    func gsecToolsEncryption() async -> RoomEncryption
}
