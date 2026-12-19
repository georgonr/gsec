//
// GSEC (L2-A): gsec lab — channels and topics as tabs: the Matrix SDK side.
//
// All logic, codecs, view models and views live in Components/GsecRooms (tested with `swift test`). This file only
// adapts the app's room / timeline proxies to the package protocols:
//   GsecRoomsScreenSession   one per open room screen: reads the gsec state of the room, sets up the channel feed
//                            (anchors from the discussion room timeline) and the topic tabs (topic roots from the room
//                            timeline), registers them in GsecRoomsRuntime for the timeline cells
//   GsecChannelSDKBackend    discussion room: join, send, reactions, comment threads
//   GsecTopicsSDKBackend     group: send topic roots / edits, topics state, open a thread
//   GsecChannelSDKCreator    room creation for the "New channel" flow
//   GsecRoomsDetailsModel    room details sections (channel info, topics toggle)
//   GsecRoomsRouter          "New channel" sheet from the home screen
// See DECISIONS.md L2-A*, LAB-TELEGRAM.md.
//

import Combine
import Foundation
import MatrixRustSDK
import GsecRooms
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Raw events with the event ID returned (implemented by `JoinedRoomProxy`, which owns the SDK room).
protocol GsecRoomRawEventSending: AnyObject {
    func gsecSendRawReturningEventID(eventType: String, contentJSON: String) async -> String?
}

// MARK: - Reading gsec room state

@MainActor
enum GsecRoomsState {
    /// The current content JSON of a state event type (state key ""): the server's answer when there is one, else
    /// the newest local one. nil = not set (or unknown while offline with nothing local).
    static func read(_ eventType: String, room: GsecRoomStateAccess) async -> String? {
        switch await GsecStateFetcher.shared.fetch(userID: room.ownUserID, roomID: room.id, eventType: eventType) {
        case .content(let json):
            return json
        case .notSet:
            return nil
        case .failed:
            let local = await room.gsecLocalStateEvents(eventType: eventType)
            return local.max { $0.timestamp < $1.timestamp }?.contentJSON
        }
    }
}

// MARK: - Timeline mapping

nonisolated enum GsecRoomsTimelineMapping {
    static func messageBody(_ content: TimelineItemContent) -> String? {
        guard case .msgLike(content: let msgLike) = content,
              case .message(content: let message) = msgLike.kind else {
            return nil
        }
        return message.body
    }

    static func threadInfo(_ content: TimelineItemContent) -> (replies: Int, latestAt: Date?, latestSender: String?, latestBody: String?) {
        guard case .msgLike(content: let msgLike) = content, let summary = msgLike.threadSummary else {
            return (0, nil, nil, nil)
        }
        let replies = Int(summary.numReplies())
        switch summary.latestEvent() {
        case .ready(content: let latestContent, sender: let sender, senderProfile: let profile, timestamp: let timestamp, eventOrTransactionId: _):
            var name = sender
            if case .ready(displayName: let displayName, displayNameAmbiguous: _, avatarUrl: _, status: _, call: _) = profile,
               let displayName, !displayName.isEmpty {
                name = displayName
            }
            return (replies, Date(timeIntervalSince1970: TimeInterval(timestamp / 1000)), name, messageBody(latestContent))
        default:
            return (replies, nil, nil, nil)
        }
    }

    static func reactions(_ proxy: EventTimelineItemProxy, ownUserID: String) -> [GsecReactionCount] {
        proxy.reactions.map { reaction in
            GsecReactionCount(key: reaction.key,
                              count: reaction.senders.count,
                              includesMe: reaction.senders.contains { $0.senderId == ownUserID })
        }
    }

    static func eventItems(_ items: [TimelineItemProxy]) -> [EventTimelineItemProxy] {
        items.compactMap { item -> EventTimelineItemProxy? in
            if case .event(let event) = item { return event }
            return nil
        }
    }

    /// Anchors in a discussion room timeline. Only messages whose body starts like an anchor are parsed (cheap
    /// pre-check: the factory runs for every timeline update).
    static func anchors(_ items: [TimelineItemProxy], ownUserID: String) -> [GsecChannelAnchor] {
        eventItems(items).compactMap { proxy -> GsecChannelAnchor? in
            guard let eventID = proxy.id.eventID,
                  let body = messageBody(proxy.content), body.hasPrefix("💬") else { return nil }
            let thread = threadInfo(proxy.content)
            guard var anchor = GsecChannelAnchor.parse(eventID: eventID, eventJSON: proxy.debugInfo.originalJSON,
                                                       timestamp: proxy.timestamp, replyCount: thread.replies,
                                                       reactions: reactions(proxy, ownUserID: ownUserID)) else {
                return nil
            }
            anchor.latestCommentSender = thread.latestSender
            anchor.latestCommentBody = thread.latestBody
            return anchor
        }
    }

    /// Topic roots in a group timeline (body "📌 …" or "🔒 …", confirmed by the `eu.geopot.gsec.topic` content).
    static func topics(_ items: [TimelineItemProxy]) -> [GsecTopicObservation] {
        eventItems(items).compactMap { proxy -> GsecTopicObservation? in
            guard let eventID = proxy.id.eventID,
                  let body = messageBody(proxy.content),
                  body.hasPrefix(GsecTopicCodec.openPrefix) || body.hasPrefix(GsecTopicCodec.closedPrefix) else { return nil }
            let thread = threadInfo(proxy.content)
            let debugInfo = proxy.debugInfo
            return GsecTopicObservation.parse(rootEventID: eventID, senderID: proxy.sender.id, timestamp: proxy.timestamp,
                                              originalEventJSON: debugInfo.originalJSON, latestEditEventJSON: debugInfo.latestEditJSON,
                                              replyCount: thread.replies, latestReplyAt: thread.latestAt)
        }
    }

    /// Comments of a thread timeline (everything except the root).
    static func thread(_ items: [TimelineItemProxy], rootEventID: String, ownUserID: String) -> GsecChannelThread {
        var comments: [GsecChannelComment] = []
        var reactions: [GsecReactionCount] = []
        for proxy in eventItems(items) {
            if proxy.id.eventID == rootEventID {
                reactions = Self.reactions(proxy, ownUserID: ownUserID)
                continue
            }
            guard let body = messageBody(proxy.content) else { continue }
            let sender = proxy.sender
            comments.append(GsecChannelComment(id: proxy.id.eventID ?? proxy.id.uniqueID.value,
                                               senderID: sender.id,
                                               senderName: sender.displayName ?? sender.id,
                                               body: body,
                                               timestamp: proxy.timestamp,
                                               isOwn: proxy.isOwn,
                                               isPending: proxy.id.eventID == nil))
        }
        return GsecChannelThread(comments: comments, reactions: reactions)
    }
}

// MARK: - Room screen session

@MainActor
final class GsecRoomsScreenSession: ObservableObject {
    @Published private(set) var channelFeed: GsecChannelFeed?
    @Published private(set) var canPostInChannel = false
    @Published private(set) var discussionOfChannel: String?
    @Published private(set) var topics: GsecTopicsViewModel?
    /// GSEC (R-2701 B1): the welcome card for new members, and the re-post by admins after joins.
    @Published private(set) var welcome: GsecWelcomeRoomController?

    /// Set by RoomScreenCoordinator.
    var openThread: ((String) -> Void)?
    var openRoom: ((String, [String]) -> Void)?

    private let roomProxy: JoinedRoomProxyProtocol
    private let userSession: UserSessionProtocol
    private var channelBackend: GsecChannelSDKBackend?
    private var topicsBackend: GsecTopicsSDKBackend?
    private var cancellables = Set<AnyCancellable>()
    // periphery:ignore - kept alive for the SDK state subscription
    private var stateSubscription: TaskHandle?
    private var isStopped = false

    init(roomProxy: JoinedRoomProxyProtocol, userSession: UserSessionProtocol) {
        self.roomProxy = roomProxy
        self.userSession = userSession

        let info = roomProxy.infoPublisher.value
        guard !info.isDirect, !info.isSpace else { return }
        welcome = GsecWelcomeRoomController(roomProxy: roomProxy) // GSEC (R-2701 B1)

        // Instant UI from what this device already knows, then the real state.
        let registry = GsecRoomsRegistry.shared
        if registry.kind(of: roomProxy.id) == .channel, let state = registry.channelState(roomProxy.id) {
            setUpChannel(state)
        } else if registry.kind(of: roomProxy.id) == .topics {
            setUpTopics(GsecTopicsState(enabled: true))
        }
        Task { await load() }
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        cancellables.removeAll()
        stateSubscription = nil
        if let channelFeed { GsecRoomsRuntime.shared.unregister(feed: channelFeed) }
        if let topics { GsecRoomsRuntime.shared.unregister(topics: topics) }
        channelBackend?.stop()
        welcome?.stop() // GSEC (R-2701 B1)
    }

    private func load() async {
        guard let room = roomProxy as? GsecRoomStateAccess else { return }
        let registry = GsecRoomsRegistry.shared

        if let state = GsecChannelState(json: await GsecRoomsState.read(GsecRoomsEventType.channel, room: room)) {
            registry.markChannel(roomProxy.id, state: state)
            setUpChannel(state)
            return
        }
        if let discussion = GsecChannelDiscussionState(json: await GsecRoomsState.read(GsecRoomsEventType.channelDiscussion, room: room)) {
            registry.markDiscussion(roomProxy.id, channelRoomID: discussion.channelRoomID)
            discussionOfChannel = discussion.channelRoomID
            return
        }
        if registry.kind(of: roomProxy.id) == .channel || registry.kind(of: roomProxy.id) == .discussion {
            registry.clearKind(roomProxy.id)
        }
        let topicsState = GsecTopicsState(json: await GsecRoomsState.read(GsecRoomsEventType.topics, room: room))
        registry.setTopicsEnabled(topicsState.enabled, in: roomProxy.id)
        setUpTopics(topicsState)
        let roomID = roomProxy.id
        stateSubscription = room.gsecSubscribeToStateEvents(eventType: GsecRoomsEventType.topics) { contentJSON, _ in
            Task { @MainActor in
                GsecRoomsRuntime.shared.topicModels[roomID]?.update(state: GsecTopicsState(json: contentJSON))
            }
        }
    }

    // MARK: Channel

    private func setUpChannel(_ state: GsecChannelState) {
        let info = roomProxy.infoPublisher.value
        canPostInChannel = info.powerLevels?.canOwnUserSendMessage(isEncrypted: info.isEncrypted) ?? false

        if let channelFeed {
            channelFeed.update(state: state)
        } else {
            let feed = GsecChannelFeed(channelRoomID: roomProxy.id, channelName: info.displayName ?? "",
                                       state: state, memberCount: info.joinedMembersCount)
            feed.openDiscussionRoom = { [weak self] roomID in
                self?.openRoom?(roomID, state.via)
            }
            channelFeed = feed
            GsecRoomsRuntime.shared.register(feed)

            roomProxy.infoPublisher
                .receive(on: DispatchQueue.main)
                .sink { [weak self, weak feed] info in
                    feed?.update(channelName: info.displayName ?? "", memberCount: info.joinedMembersCount)
                    self?.canPostInChannel = info.powerLevels?.canOwnUserSendMessage(isEncrypted: info.isEncrypted) ?? false
                }
                .store(in: &cancellables)
        }

        guard let feed = channelFeed, let discussionRoomID = state.discussionRoomID, channelBackend?.discussionRoomID != discussionRoomID else {
            return
        }
        channelBackend?.stop()
        let backend = GsecChannelSDKBackend(clientProxy: userSession.clientProxy, discussionRoomID: discussionRoomID,
                                            via: state.via, ownUserID: roomProxy.ownUserID, feed: feed)
        channelBackend = backend
        feed.backend = backend
        Task { await backend.start() }
    }

    // MARK: Topics

    private func setUpTopics(_ state: GsecTopicsState) {
        if let topics {
            topics.update(state: state)
            return
        }
        let model = GsecTopicsViewModel(roomID: roomProxy.id, state: state)
        let backend = GsecTopicsSDKBackend(roomProxy: roomProxy) { [weak self] rootEventID in
            self?.openThread?(rootEventID)
        }
        topicsBackend = backend
        model.backend = backend
        topics = model
        GsecRoomsRuntime.shared.register(model)

        // Topic roots in the loaded room timeline (the room screen subscribed the timeline before creating us).
        let ownTimeline = roomProxy.timeline
        ownTimeline.timelineItemProvider.updatePublisher
            // On the main queue (pagination states may arrive on any thread), at most every 0.2 s.
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .map { items, _ in GsecRoomsTimelineMapping.topics(items) }
            .sink { [weak model] observed in model?.update(observed: observed) }
            .store(in: &cancellables)
        model.update(observed: GsecRoomsTimelineMapping.topics(ownTimeline.timelineItemProvider.itemProxies))
    }
}

// MARK: - Channel backend (discussion room)

@MainActor
final class GsecChannelSDKBackend: GsecChannelBackend {
    let discussionRoomID: String
    let ownUserID: String
    private let via: [String]
    private let clientProxy: ClientProxyProtocol
    private weak var feed: GsecChannelFeed?
    private var discussion: JoinedRoomProxyProtocol?
    private var cancellables = Set<AnyCancellable>()
    private var openThreads: [String: TimelineProxyProtocol] = [:]
    private var joinTask: Task<Bool, Never>?

    init(clientProxy: ClientProxyProtocol, discussionRoomID: String, via: [String], ownUserID: String, feed: GsecChannelFeed) {
        self.clientProxy = clientProxy
        self.discussionRoomID = discussionRoomID
        self.via = via
        self.ownUserID = ownUserID
        self.feed = feed
    }

    /// Joins the discussion room (gsec lab joins it automatically for channel members, see DECISIONS) and follows
    /// the anchors in its timeline.
    func start() async {
        guard await ensureDiscussionJoined(), let discussion else { return }
        let timeline = discussion.timeline
        timeline.timelineItemProvider.updatePublisher
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .map { [ownUserID] items, _ in GsecRoomsTimelineMapping.anchors(items, ownUserID: ownUserID) }
            .sink { [weak self] anchors in self?.feed?.update(anchors: anchors) }
            .store(in: &cancellables)
        feed?.update(anchors: GsecRoomsTimelineMapping.anchors(timeline.timelineItemProvider.itemProxies, ownUserID: ownUserID))
        // Load some history so that older posts show their comments too.
        _ = await timeline.paginateBackwards(requestSize: 100)
    }

    func stop() {
        cancellables.removeAll()
        openThreads.removeAll()
    }

    func ensureDiscussionJoined() async -> Bool {
        if discussion != nil { return true }
        // start() and the comments sheet may ask at the same time: join / subscribe only once.
        if let joinTask { return await joinTask.value }
        let task = Task { await self.joinDiscussion() }
        joinTask = task
        let joined = await task.value
        joinTask = nil
        return joined
    }

    private func joinDiscussion() async -> Bool {
        if case .joined(let proxy) = await clientProxy.roomForIdentifier(discussionRoomID) {
            await proxy.subscribeForUpdates()
            discussion = proxy
            return true
        }
        guard case .success = await clientProxy.joinRoom(discussionRoomID, via: via) else {
            MXLog.warning("GSEC lab: could not join the discussion room of a channel")
            return false
        }
        guard case .joined(let proxy) = await clientProxy.roomForIdentifier(discussionRoomID) else { return false }
        await proxy.subscribeForUpdates()
        discussion = proxy
        return true
    }

    func sendDiscussionMessage(contentJSON: String) async -> String? {
        guard await ensureDiscussionJoined(), let sender = discussion as? GsecRoomRawEventSending else { return nil }
        return await sender.gsecSendRawReturningEventID(eventType: GsecRoomsEventType.roomMessage, contentJSON: contentJSON)
    }

    func toggleReaction(anchorEventID: String, key: String) async -> Bool {
        guard await ensureDiscussionJoined(), let discussion else { return false }
        // The thread timeline contains the anchor (its root) even when the live timeline hasn't loaded it.
        if let threadTimeline = openThreads[anchorEventID],
           case .success = await threadTimeline.toggleReaction(key, to: .eventID(anchorEventID)) {
            return true
        }
        if case .success = await discussion.timeline.toggleReaction(key, to: .eventID(anchorEventID)) {
            return true
        }
        return false
    }

    func observeThread(anchorEventID: String, onUpdate: @escaping @MainActor (GsecChannelThread) -> Void) async -> GsecCancellable? {
        guard await ensureDiscussionJoined(), let discussion,
              case .success(let timeline) = await discussion.threadTimeline(eventID: anchorEventID) else {
            return nil
        }
        openThreads[anchorEventID] = timeline
        let ownUserID = ownUserID
        let observation = GsecCombineCancellable()
        timeline.timelineItemProvider.updatePublisher
            .receive(on: DispatchQueue.main)
            .map { items, _ in GsecRoomsTimelineMapping.thread(items, rootEventID: anchorEventID, ownUserID: ownUserID) }
            .sink { thread in onUpdate(thread) }
            .store(in: &observation.cancellables)
        onUpdate(GsecRoomsTimelineMapping.thread(timeline.timelineItemProvider.itemProxies, rootEventID: anchorEventID, ownUserID: ownUserID))
        observation.onCancel = { [weak self] in self?.openThreads[anchorEventID] = nil }
        return observation
    }
}

@MainActor
final class GsecCombineCancellable: GsecCancellable {
    var cancellables = Set<AnyCancellable>()
    var onCancel: (() -> Void)?

    func cancel() {
        cancellables.removeAll()
        onCancel?()
        onCancel = nil
    }
}

// MARK: - Topics backend

@MainActor
final class GsecTopicsSDKBackend: GsecTopicsBackend {
    private let roomProxy: JoinedRoomProxyProtocol
    private let onOpenThread: (String) -> Void

    init(roomProxy: JoinedRoomProxyProtocol, onOpenThread: @escaping (String) -> Void) {
        self.roomProxy = roomProxy
        self.onOpenThread = onOpenThread
    }

    var ownUserID: String { roomProxy.ownUserID }

    var canManageTopics: Bool {
        roomProxy.infoPublisher.value.powerLevels?.canOwnUser(sendStateEvent: stateEventTypeFromString(s: GsecRoomsEventType.topics)) ?? false
    }

    func sendMessage(contentJSON: String) async -> String? {
        guard let sender = roomProxy as? GsecRoomRawEventSending else { return nil }
        return await sender.gsecSendRawReturningEventID(eventType: GsecRoomsEventType.roomMessage, contentJSON: contentJSON)
    }

    func sendTopicsState(contentJSON: String) async -> Bool {
        guard let room = roomProxy as? GsecRoomStateAccess else { return false }
        if case .success = await room.gsecSendStateEvent(eventType: GsecRoomsEventType.topics, contentJSON: contentJSON) {
            return true
        }
        return false
    }

    func openThread(rootEventID: String) {
        onOpenThread(rootEventID)
    }
}

// MARK: - Channel creation

@MainActor
final class GsecChannelSDKCreator: GsecChannelCreator {
    private let clientProxy: ClientProxyProtocol

    init(clientProxy: ClientProxyProtocol) {
        self.clientProxy = clientProxy
    }

    var ownUserID: String { clientProxy.userID }

    func createRoom(_ spec: GsecRoomCreationSpec) async -> String? {
        let joinRule: JoinRule = switch spec.joinRule {
        case .publicJoin: .public
        case .invite: .invite
        case .restricted(let roomID): .restricted(rules: [.roomMembership(roomID: roomID)])
        case .knock: .knock // GSEC (R-2701): "private — on approval" groups of a community
        }
        let levels = spec.powerLevels
        let parameters = CreateRoomParameters(name: spec.name,
                                              topic: spec.topic,
                                              isEncrypted: spec.isEncrypted,
                                              isDirect: false,
                                              visibility: .private, // never listed in the room directory
                                              preset: spec.preset == .publicChat ? .publicChat : .privateChat,
                                              userIDs: [],
                                              avatarURL: nil,
                                              powerLevelContentOverride: PowerLevels(usersDefault: levels.usersDefault,
                                                                                     eventsDefault: levels.eventsDefault,
                                                                                     stateDefault: levels.stateDefault,
                                                                                     ban: levels.ban,
                                                                                     kick: levels.kick,
                                                                                     redact: levels.redact,
                                                                                     invite: levels.invite,
                                                                                     notifications: nil,
                                                                                     users: [:],
                                                                                     events: levels.events),
                                              joinRuleOverride: joinRule,
                                              historyVisibilityOverride: .shared,
                                              aliasLocalPart: spec.aliasLocalPart,
                                              isSpace: false)
        switch await clientProxy.createRoom(parameters) {
        case .success(let roomID):
            return roomID
        case .failure(let error):
            MXLog.error("GSEC lab: channel room creation failed: \(error)")
            return nil
        }
    }

    func sendState(roomID: String, eventType: String, contentJSON: String) async -> Bool {
        guard case .joined(let proxy) = await clientProxy.roomForIdentifier(roomID),
              let room = proxy as? GsecRoomStateAccess else {
            return false
        }
        if case .success = await room.gsecSendStateEvent(eventType: eventType, contentJSON: contentJSON) {
            return true
        }
        return false
    }
}

// MARK: - Room details

@MainActor
final class GsecRoomsDetailsModel: ObservableObject {
    @Published private(set) var channelInfo: GsecChannelInfoModel?
    @Published private(set) var topics: GsecTopicsViewModel?
    /// GSEC (R-2701 B1): "Welcome message" for admins (groups and channels; not DMs).
    let welcome: GsecWelcomeDetailsModel?

    private let roomProxy: JoinedRoomProxyProtocol
    private let notificationSettings: NotificationSettingsProxyProtocol
    private var topicsBackend: GsecTopicsSDKBackend?

    init(roomProxy: JoinedRoomProxyProtocol, notificationSettings: NotificationSettingsProxyProtocol) {
        self.roomProxy = roomProxy
        self.notificationSettings = notificationSettings
        let info = roomProxy.infoPublisher.value
        welcome = info.isDirect || info.isSpace ? nil : GsecWelcomeDetailsModel(roomProxy: roomProxy)
        Task { await load() }
    }

    private func load() async {
        guard let room = roomProxy as? GsecRoomStateAccess else { return }
        let info = roomProxy.infoPublisher.value
        if let state = GsecChannelState(json: await GsecRoomsState.read(GsecRoomsEventType.channel, room: room)) {
            let server = GsecRoomsText.serverName(ofUserID: roomProxy.ownUserID) ?? "geopot.eu"
            let model = GsecChannelInfoModel(memberCount: info.joinedMembersCount,
                                             link: GsecChannelSpecs.inviteLink(roomID: roomProxy.id, canonicalAlias: info.canonicalAlias,
                                                                               serverName: server),
                                             isMuted: await isMuted(roomProxy.id, isEncrypted: info.isEncrypted),
                                             discussionRoomID: state.discussionRoomID)
            let channelID = roomProxy.id
            let discussionID = state.discussionRoomID
            let settings = notificationSettings
            model.setMuted = { muted in
                await GsecRoomsDetailsModel.setMuted(muted, roomIDs: [channelID] + (discussionID.map { [$0] } ?? []), settings: settings)
            }
            #if canImport(UIKit)
            model.copyToPasteboard = { UIPasteboard.general.string = $0 }
            #endif
            channelInfo = model
            return
        }
        if GsecChannelDiscussionState(json: await GsecRoomsState.read(GsecRoomsEventType.channelDiscussion, room: room)) != nil {
            return
        }
        guard !info.isDirect else { return }
        let topicsState = GsecTopicsState(json: await GsecRoomsState.read(GsecRoomsEventType.topics, room: room))
        let model = GsecTopicsViewModel(roomID: roomProxy.id, state: topicsState)
        let backend = GsecTopicsSDKBackend(roomProxy: roomProxy) { _ in }
        topicsBackend = backend
        model.backend = backend
        topics = model
    }

    private func isMuted(_ roomID: String, isEncrypted: Bool) async -> Bool {
        guard let settings = try? await notificationSettings.getNotificationSettings(roomId: roomID, isEncrypted: isEncrypted, isOneToOne: false) else {
            return false
        }
        return settings.mode == .mute
    }

    private static func setMuted(_ muted: Bool, roomIDs: [String], settings: NotificationSettingsProxyProtocol) async -> Bool {
        do {
            // The channel must follow; the discussion room is best effort (the user may not have joined it yet).
            for (index, roomID) in roomIDs.enumerated() {
                do {
                    if muted {
                        try await settings.setNotificationMode(roomId: roomID, mode: .mute)
                    } else {
                        try await settings.restoreDefaultNotificationMode(roomId: roomID)
                    }
                } catch where index > 0 {
                    MXLog.warning("GSEC lab: changing the discussion notification mode failed: \(error)")
                }
            }
            return true
        } catch {
            MXLog.error("GSEC lab: changing the channel notification mode failed: \(error)")
            return false
        }
    }
}

struct GsecRoomsDetailsSections: View {
    @ObservedObject var model: GsecRoomsDetailsModel

    var body: some View {
        if let channelInfo = model.channelInfo {
            GsecChannelInfoSection(model: channelInfo)
        }
        if let topics = model.topics {
            GsecTopicsSettingsSection(model: topics)
        }
        if let welcome = model.welcome {
            GsecWelcomeDetailsSection(model: welcome) // GSEC (R-2701 B1)
        }
    }
}

// MARK: - Room screen

extension View {
    /// GSEC (L2-A): channel / discussion banner and topic tabs above the timeline, the comments sheet.
    func gsecRooms(_ session: GsecRoomsScreenSession?) -> some View {
        modifier(GsecRoomsScreenModifier(session: session))
    }
}

private struct GsecRoomsScreenModifier: ViewModifier {
    let session: GsecRoomsScreenSession?

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if let session {
                    GsecRoomsTopBarHost(session: session)
                }
            }
            .background {
                if let session {
                    GsecRoomsCommentsHost(session: session)
                }
            }
    }
}

private struct GsecRoomsTopBarHost: View {
    @ObservedObject var session: GsecRoomsScreenSession

    var body: some View {
        VStack(spacing: 0) {
            GsecRoomTopBar(feed: session.channelFeed,
                           canPostInChannel: session.canPostInChannel,
                           discussionOfChannel: session.discussionOfChannel,
                           topics: session.topics) { [weak session] roomID in
                session?.openRoom?(roomID, [])
            }
            if let welcome = session.welcome {
                GsecWelcomeCardHost(controller: welcome) // GSEC (R-2701 B1)
            }
        }
    }
}

private struct GsecRoomsCommentsHost: View {
    @ObservedObject var session: GsecRoomsScreenSession

    var body: some View {
        if let feed = session.channelFeed {
            GsecChannelCommentsHost(feed: feed)
        }
    }
}

// MARK: - "New channel" from the home screen

@MainActor
final class GsecRoomsRouter {
    static let shared = GsecRoomsRouter()

    private weak var navigationSplitCoordinator: NavigationSplitCoordinator?
    private var clientProxy: ClientProxyProtocol?
    private var openRoom: ((String) -> Void)?

    /// Called by ChatsTabFlowCoordinator, which owns the split coordinator of the chats tab.
    func register(_ coordinator: NavigationSplitCoordinator, clientProxy: ClientProxyProtocol, openRoom: @escaping (String) -> Void) {
        navigationSplitCoordinator = coordinator
        self.clientProxy = clientProxy
        self.openRoom = openRoom
    }

    /// GSEC (R-2701-IOS C): `presenter` shows the sheet in another tab (the “Channels” tab); `onCreated` replaces opening the
    /// new channel in the chats tab.
    func openCreateChannel(on presenter: NavigationSplitCoordinator? = nil, onCreated: ((String) -> Void)? = nil) {
        guard let presenter = presenter ?? navigationSplitCoordinator, let clientProxy else {
            MXLog.error("GSEC lab: new channel requested before the chats tab registered")
            return
        }
        let creator = GsecChannelSDKCreator(clientProxy: clientProxy)
        let coordinator = GsecChannelCreateCoordinator(creator: creator, ownUserID: clientProxy.userID) { [weak self, weak presenter] roomID in
            presenter?.setSheetCoordinator(nil)
            guard let roomID else { return }
            if let onCreated {
                onCreated(roomID)
            } else {
                self?.openRoom?(roomID)
            }
        }
        presenter.setSheetCoordinator(coordinator)
    }
}

final class GsecChannelCreateCoordinator: CoordinatorProtocol {
    private let creator: GsecChannelSDKCreator
    private let model: GsecChannelCreateViewModel
    private let onFinish: (String?) -> Void

    init(creator: GsecChannelSDKCreator, ownUserID: String, onFinish: @escaping (String?) -> Void) {
        self.creator = creator
        self.onFinish = onFinish
        model = GsecChannelCreateViewModel(creator: creator, ownUserID: ownUserID)
        model.onCreated = { channel in onFinish(channel.channelRoomID) }
    }

    func toPresentable() -> AnyView {
        AnyView(GsecChannelCreateView(model: model) { [onFinish] in onFinish(nil) })
    }
}

// MARK: - Room list

/// The channel / discussion / topics icon after the room name (HomeScreenRoomCell).
struct GsecRoomsListIcon: View {
    let roomID: String?

    var body: some View {
        GsecRoomKindIcon(roomID: roomID)
    }
}

/// The "New channel" toolbar button of the home screen.
struct GsecRoomsNewChannelButton: View {
    var body: some View {
        Button {
            GsecRoomsRouter.shared.openCreateChannel()
        } label: {
            Image(systemName: "megaphone")
        }
        .accessibilityLabel(roomsTr("home_new_channel"))
    }
}
