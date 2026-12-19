// GSEC (L2-A): the live state of one open channel (summaries under posts, the comments sheet) and the protocol the app
// implements on top of the Matrix SDK.
import Combine
import Foundation

/// Cancels an observation.
@MainActor
public protocol GsecCancellable: AnyObject {
    func cancel()
}

/// What gsec lab needs from the Matrix SDK for a channel (implemented in the app, mocked in tests and the gallery).
@MainActor
public protocol GsecChannelBackend: AnyObject {
    var ownUserID: String { get }
    /// Joins the discussion room if the user isn't a member yet. Returns whether the user is a member now.
    func ensureDiscussionJoined() async -> Bool
    /// Sends an m.room.message content (JSON) into the discussion room. Returns the event ID.
    func sendDiscussionMessage(contentJSON: String) async -> String?
    /// Adds or removes the own reaction `key` on the anchor.
    func toggleReaction(anchorEventID: String, key: String) async -> Bool
    /// Observes the comment thread of an anchor; `onUpdate` is called on the main actor with every change.
    func observeThread(anchorEventID: String, onUpdate: @escaping @MainActor (GsecChannelThread) -> Void) async -> GsecCancellable?
}

@MainActor
public final class GsecChannelFeed: ObservableObject {
    public let channelRoomID: String
    @Published public private(set) var channelName: String
    @Published public private(set) var discussionRoomID: String?
    @Published public private(set) var via: [String]
    @Published public private(set) var summaries: [String: GsecChannelPostSummary] = [:]
    @Published public private(set) var memberCount: Int
    /// The post whose comments sheet is open.
    @Published public var openedPost: GsecChannelPost?
    public weak var backend: GsecChannelBackend?
    /// Set by the app: opens the discussion room itself.
    public var openDiscussionRoom: ((String) -> Void)?

    public init(channelRoomID: String, channelName: String, state: GsecChannelState?, memberCount: Int = 0) {
        self.channelRoomID = channelRoomID
        self.channelName = channelName
        discussionRoomID = state?.discussionRoomID
        via = state?.via ?? []
        self.memberCount = memberCount
    }

    public var hasDiscussion: Bool { discussionRoomID != nil }

    /// GSEC (R-2701 B2): "N subscribers" — the joined members of the channel room.
    public var subscribersLabel: String { roomsPlural("channel_subscribers", memberCount) }

    public func update(state: GsecChannelState) {
        discussionRoomID = state.discussionRoomID
        via = state.via
    }

    public func update(channelName: String, memberCount: Int) {
        if self.channelName != channelName { self.channelName = channelName }
        if self.memberCount != memberCount { self.memberCount = memberCount }
    }

    /// Feeds the anchors found in the discussion room timeline.
    public func update(anchors: [GsecChannelAnchor]) {
        let new = GsecChannelMerge.summaries(anchors: anchors, channelRoomID: channelRoomID)
        if new != summaries { summaries = new }
    }

    public func summary(for postEventID: String) -> GsecChannelPostSummary {
        summaries[postEventID] ?? .empty
    }

    public func openComments(for post: GsecChannelPost) {
        guard hasDiscussion else { return }
        openedPost = post
    }

    /// The anchor of a post, created in the discussion room when there is none yet.
    func anchor(for post: GsecChannelPost) async -> String? {
        if let anchor = summaries[post.eventID]?.anchorEventID { return anchor }
        guard let backend, hasDiscussion, await backend.ensureDiscussionJoined() else { return nil }
        // The summary may have arrived while joining.
        if let anchor = summaries[post.eventID]?.anchorEventID { return anchor }
        let content = GsecChannelEvents.anchorContent(post: post, channelRoomID: channelRoomID, channelName: channelName,
                                                      via: via.isEmpty ? [GsecRoomsText.serverName(ofUserID: backend.ownUserID) ?? "geopot.eu"] : via)
        guard let eventID = await backend.sendDiscussionMessage(contentJSON: GsecJSON.string(content)) else { return nil }
        var summary = summaries[post.eventID] ?? .empty
        summary.anchorEventID = eventID
        summaries[post.eventID] = summary
        return eventID
    }
}

/// The comments sheet of one post.
@MainActor
public final class GsecChannelCommentsViewModel: ObservableObject {
    public let post: GsecChannelPost
    @Published public private(set) var comments: [GsecChannelComment] = []
    @Published public private(set) var reactions: [GsecReactionCount] = []
    @Published public var draft = ""
    @Published public private(set) var isSending = false
    @Published public private(set) var isLoading = false
    @Published public var errorMessage: String?

    public static let quickReactions = ["👍", "❤️", "😂", "😮", "😢", "🙏"]

    private let feed: GsecChannelFeed
    private var anchorEventID: String?
    private var observation: GsecCancellable?

    public init(post: GsecChannelPost, feed: GsecChannelFeed) {
        self.post = post
        self.feed = feed
        let summary = feed.summary(for: post.eventID)
        anchorEventID = summary.anchorEventID
        reactions = summary.reactions
    }

    /// Mock data for previews and the gallery.
    public init(post: GsecChannelPost, feed: GsecChannelFeed, comments: [GsecChannelComment], reactions: [GsecReactionCount]) {
        self.post = post
        self.feed = feed
        self.comments = comments
        self.reactions = reactions
        anchorEventID = feed.summary(for: post.eventID).anchorEventID
    }

    public var canSend: Bool {
        !isSending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func start() async {
        guard let anchorEventID, observation == nil else { return }
        await observe(anchorEventID)
    }

    public func stop() {
        observation?.cancel()
        observation = nil
    }

    public func send() async {
        let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !isSending else { return }
        isSending = true
        defer { isSending = false }
        guard let anchor = await ensureAnchor(), let backend = feed.backend else {
            errorMessage = roomsTr("channel_comment_failed")
            return
        }
        let latest = comments.last(where: { !$0.isPending })?.id
        let content = GsecChannelEvents.commentContent(body: body, anchorEventID: anchor, latestThreadEventID: latest)
        if await backend.sendDiscussionMessage(contentJSON: GsecJSON.string(content)) != nil {
            draft = ""
        } else {
            errorMessage = roomsTr("channel_comment_failed")
        }
    }

    public func toggleReaction(_ key: String) async {
        guard let anchor = await ensureAnchor(), let backend = feed.backend else {
            errorMessage = roomsTr("channel_reaction_failed")
            return
        }
        // Optimistic update; the thread observation brings the real state.
        reactions = Self.toggled(reactions, key: key)
        if !(await backend.toggleReaction(anchorEventID: anchor, key: key)) {
            reactions = Self.toggled(reactions, key: key)
            errorMessage = roomsTr("channel_reaction_failed")
        }
    }

    static func toggled(_ reactions: [GsecReactionCount], key: String) -> [GsecReactionCount] {
        var result = reactions
        if let index = result.firstIndex(where: { $0.key == key }) {
            var reaction = result[index]
            reaction.count += reaction.includesMe ? -1 : 1
            reaction.includesMe.toggle()
            result[index] = reaction
        } else {
            result.append(GsecReactionCount(key: key, count: 1, includesMe: true))
        }
        return GsecChannelMerge.sortedReactions(result)
    }

    private func ensureAnchor() async -> String? {
        if let anchorEventID { return anchorEventID }
        guard let anchor = await feed.anchor(for: post) else { return nil }
        anchorEventID = anchor
        await observe(anchor)
        return anchor
    }

    private func observe(_ anchor: String) async {
        guard let backend = feed.backend else { return }
        isLoading = true
        observation = await backend.observeThread(anchorEventID: anchor) { [weak self] thread in
            guard let self else { return }
            isLoading = false
            comments = thread.comments.sorted { $0.timestamp < $1.timestamp }
            reactions = GsecChannelMerge.sortedReactions(thread.reactions)
        }
        if observation == nil { isLoading = false }
    }
}
