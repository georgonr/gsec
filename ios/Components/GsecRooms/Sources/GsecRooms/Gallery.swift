// GSEC (L2-A): simulator gallery — every new screen with mock data (no network). The main session shows them with a
// debug launch argument and screenshots each one in CI.
import SwiftUI

public enum GsecRoomsGallery {
    @MainActor
    public static var screens: [(id: String, title: String, view: AnyView)] {
        let mock = GsecRoomsMock()
        return [
            ("rooms-channel-create", roomsTr("channel_create_title"), AnyView(mock.createView())),
            ("rooms-channel-posts", roomsTr("gallery_channel_posts"), AnyView(mock.channelPostsView())),
            ("rooms-channel-comments", roomsTr("channel_comments_title"), AnyView(mock.commentsView())),
            ("rooms-channel-info", roomsTr("channel_info_header"), AnyView(mock.infoView())),
            ("rooms-topics-tabs", roomsTr("topics_title"), AnyView(mock.topicsView())),
            ("rooms-topics-editor", roomsTr("topics_new"), AnyView(mock.topicEditorView())),
            ("rooms-room-list-icons", roomsTr("gallery_room_list"), AnyView(mock.roomListView()))
        ]
    }
}

/// In-memory backend used by the gallery, previews and tests.
@MainActor
public final class GsecRoomsMock: GsecChannelBackend, GsecChannelCreator, GsecTopicsBackend {
    public let ownUserID = "@jana:geopot.eu"
    public var canManageTopics = true
    public let registry = GsecRoomsRegistry(defaults: UserDefaults(suiteName: "gsec.rooms.gallery") ?? .standard)

    public private(set) var sentDiscussion: [String] = []
    public private(set) var sentMessages: [String] = []
    public private(set) var sentStates: [(roomID: String, type: String, json: String)] = []
    public private(set) var createdSpecs: [GsecRoomCreationSpec] = []
    public private(set) var toggled: [(String, String)] = []
    public private(set) var openedThreads: [String] = []
    public var failSends = false
    public var thread = GsecChannelThread(comments: [], reactions: [])
    private var counter = 0

    public init() { }

    static let t0 = Date(timeIntervalSince1970: 1_795_000_000)

    let posts = [
        GsecChannelPost(eventID: "$post1", senderName: "Town hall", body: "Water will be off on Main Street tomorrow from 8:00 to 12:00.", timestamp: t0),
        GsecChannelPost(eventID: "$post2", senderName: "Town hall", body: "Join us for a public meeting on the budget on Friday at 17:00.", timestamp: t0.addingTimeInterval(3600)),
        GsecChannelPost(eventID: "$post3", senderName: "Town hall", body: "The new bus timetable starts on Monday.", timestamp: t0.addingTimeInterval(7200))
    ]

    // MARK: Backends

    public func ensureDiscussionJoined() async -> Bool { !failSends }

    public func sendDiscussionMessage(contentJSON: String) async -> String? {
        guard !failSends else { return nil }
        sentDiscussion.append(contentJSON)
        counter += 1
        return "$mock\(counter)"
    }

    public func toggleReaction(anchorEventID: String, key: String) async -> Bool {
        toggled.append((anchorEventID, key))
        return !failSends
    }

    public func observeThread(anchorEventID: String, onUpdate: @escaping @MainActor (GsecChannelThread) -> Void) async -> GsecCancellable? {
        onUpdate(thread)
        return MockCancellable()
    }

    public func createRoom(_ spec: GsecRoomCreationSpec) async -> String? {
        guard !failSends else { return nil }
        createdSpecs.append(spec)
        counter += 1
        return "!room\(counter):geopot.eu"
    }

    public func sendState(roomID: String, eventType: String, contentJSON: String) async -> Bool {
        sentStates.append((roomID, eventType, contentJSON))
        return !failSends
    }

    public func sendMessage(contentJSON: String) async -> String? {
        guard !failSends else { return nil }
        sentMessages.append(contentJSON)
        counter += 1
        return "$topic\(counter)"
    }

    public func sendTopicsState(contentJSON: String) async -> Bool {
        sentStates.append(("!group:geopot.eu", GsecRoomsEventType.topics, contentJSON))
        return !failSends
    }

    public func openThread(rootEventID: String) {
        openedThreads.append(rootEventID)
    }

    final class MockCancellable: GsecCancellable {
        func cancel() { }
    }

    // MARK: Screens

    func feed() -> GsecChannelFeed {
        let feed = GsecChannelFeed(channelRoomID: "!channel:geopot.eu", channelName: "Riverside town",
                                   state: GsecChannelState(discussionRoomID: "!discussion:geopot.eu", via: ["geopot.eu"]), memberCount: 1284)
        feed.backend = self
        feed.openDiscussionRoom = { _ in }
        feed.update(anchors: [
            GsecChannelAnchor(eventID: "$a1", post: GsecChannelPostRef(roomID: "!channel:geopot.eu", eventID: "$post1"), timestamp: Self.t0,
                              replyCount: 12, reactions: [GsecReactionCount(key: "👍", count: 31, includesMe: true),
                                                         GsecReactionCount(key: "😢", count: 4, includesMe: false)],
                              latestCommentSender: "Peter", latestCommentBody: "Does this apply to Park Street too?"),
            GsecChannelAnchor(eventID: "$a2", post: GsecChannelPostRef(roomID: "!channel:geopot.eu", eventID: "$post2"), timestamp: Self.t0,
                              replyCount: 3, reactions: [GsecReactionCount(key: "❤️", count: 8, includesMe: false)])
        ])
        return feed
    }

    func createView() -> some View {
        let model = GsecChannelCreateViewModel(creator: self, ownUserID: ownUserID)
        model.name = "Riverside news"
        model.topic = "Town hall announcements"
        return GsecChannelCreateView(model: model, onCancel: { })
    }

    func channelPostsView() -> some View {
        let feed = feed()
        return VStack(spacing: 0) {
            GsecChannelBanner(feed: feed, canPost: false)
            List(posts) { post in
                VStack(alignment: .leading, spacing: 6) {
                    Text(post.senderName).font(.footnote.weight(.semibold))
                    Text(post.body)
                    GsecChannelPostFooterView(summary: feed.summary(for: post.eventID)) { }
                }
                .padding(.vertical, 4)
            }
            .listStyle(.plain)
        }
    }

    func commentsView() -> some View {
        let feed = feed()
        let comments = [
            GsecChannelComment(id: "$c1", senderID: "@peter:geopot.eu", senderName: "Peter", body: "Does this apply to Park Street too?",
                               timestamp: Self.t0.addingTimeInterval(600), isOwn: false),
            GsecChannelComment(id: "$c2", senderID: "@jana:geopot.eu", senderName: "Jana", body: "Yes, according to the map on the town website.",
                               timestamp: Self.t0.addingTimeInterval(900), isOwn: true),
            GsecChannelComment(id: "$c3", senderID: "@eva:geopot.eu", senderName: "Eva", body: "Thanks for the info 🙏",
                               timestamp: Self.t0.addingTimeInterval(1200), isOwn: false, isPending: true)
        ]
        let model = GsecChannelCommentsViewModel(post: posts[0], feed: feed, comments: comments,
                                                 reactions: feed.summary(for: "$post1").reactions)
        return GsecChannelCommentsView(model: model, onClose: { })
    }

    func infoView() -> some View {
        let model = GsecChannelInfoModel(memberCount: 1284, link: "https://geopot.eu/r/%23riverside-news:geopot.eu",
                                         isMuted: false, discussionRoomID: "!discussion:geopot.eu")
        model.setMuted = { _ in true }
        model.openDiscussion = { _ in }
        return Form { GsecChannelInfoSection(model: model) }
    }

    func topicsModel() -> GsecTopicsViewModel {
        let topics = [
            GsecTopic(rootEventID: "$t1", title: "Mountain trip", senderID: ownUserID, createdAt: Self.t0, replyCount: 24,
                      lastActivity: Self.t0.addingTimeInterval(5000)),
            GsecTopic(rootEventID: "$t2", title: "Cabin shopping", senderID: "@peter:geopot.eu", createdAt: Self.t0, replyCount: 7,
                      lastActivity: Self.t0.addingTimeInterval(4000)),
            GsecTopic(rootEventID: "$t3", title: "Photos", senderID: "@eva:geopot.eu", createdAt: Self.t0, replyCount: 0),
            GsecTopic(rootEventID: "$t4", title: "Date (done)", closedByAuthor: true, senderID: ownUserID, createdAt: Self.t0, replyCount: 15)
        ]
        let model = GsecTopicsViewModel(roomID: "!group:geopot.eu", state: GsecTopicsState(enabled: true), topics: topics, registry: registry)
        model.backend = self
        return model
    }

    func topicsView() -> some View {
        let model = topicsModel()
        return VStack(spacing: 0) {
            GsecTopicsBar(model: model)
            List {
                Text(verbatim: "Peter: Who is coming on Saturday?")
                Text(verbatim: "Eva: Me ✋")
            }
            .listStyle(.plain)
            Form { GsecTopicsSettingsSection(model: model) }
                .frame(height: 180)
        }
    }

    func topicEditorView() -> some View {
        let model = topicsModel()
        model.editorTitle = "Gift for Misha"
        return GsecTopicEditorView(model: model, editor: .create)
    }

    func roomListView() -> some View {
        List(GsecRoomKind.allCases, id: \.self) { kind in
            HStack(spacing: 6) {
                Text(GsecRoomKindIcon.label(for: kind)).font(.headline)
                Image(systemName: GsecRoomKindIcon.systemImage(for: kind)).foregroundStyle(.secondary)
            }
        }
    }
}

