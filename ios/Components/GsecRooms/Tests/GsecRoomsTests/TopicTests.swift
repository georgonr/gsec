// GSEC (L2-A): topic codecs, merge / tab order and the topics view model.
import Foundation
@testable import GsecRooms
import Testing

@Suite struct TopicCodecTests {
    @Test func rootHasReadableBody() throws {
        let content = GsecTopicCodec.rootContent(title: "  Trip\nto the Alps ")
        #expect(content["msgtype"] as? String == "m.text")
        #expect(content["body"] as? String == "📌 Trip to the Alps")
        #expect(GsecJSON.string(content) == #"{"body":"📌 Trip to the Alps","eu.geopot.gsec.topic":{"closed":false,"title":"Trip to the Alps"},"msgtype":"m.text"}"#)
        let parsed = try #require(GsecTopicCodec.parse(originalEventJSON: GsecJSON.string(["content": content]), latestEditEventJSON: nil))
        #expect(parsed.title == "Trip to the Alps")
        #expect(!parsed.closed)
    }

    @Test func editRenamesAndCloses() throws {
        let root = GsecJSON.string(["content": GsecTopicCodec.rootContent(title: "Original")])
        let edit = GsecTopicCodec.editContent(rootEventID: "$r", title: "Updated", closed: true)
        #expect(edit["body"] as? String == "* 🔒 Updated")
        let relation = try #require(edit["m.relates_to"] as? [String: Any])
        #expect(relation["rel_type"] as? String == "m.replace")
        #expect(relation["event_id"] as? String == "$r")
        #expect((edit["m.new_content"] as? [String: Any])?["body"] as? String == "🔒 Updated")
        let parsed = try #require(GsecTopicCodec.parse(originalEventJSON: root, latestEditEventJSON: GsecJSON.string(["content": edit])))
        #expect(parsed.title == "Updated")
        #expect(parsed.closed)
        // An edit of a non-topic message doesn't make it a topic
        #expect(GsecTopicCodec.parse(originalEventJSON: #"{"content":{"msgtype":"m.text","body":"hi"}}"#,
                                     latestEditEventJSON: GsecJSON.string(["content": edit])) == nil)
        // Empty titles are not topics
        #expect(GsecTopicCodec.parse(originalEventJSON: #"{"content":{"eu.geopot.gsec.topic":{"title":"  "}}}"#, latestEditEventJSON: nil) == nil)
        #expect(GsecTopicCodec.normalizedTitle(String(repeating: "a", count: 200)).count == GsecTopicCodec.maxTitleLength)
    }

    @Test func topicsStateRoundTrip() {
        let state = GsecTopicsState(enabled: true).settingClosed(true, rootEventID: "$a").settingClosed(true, rootEventID: "$b")
        #expect(state.json == #"{"closed":["$a","$b"],"enabled":true}"#)
        #expect(GsecTopicsState(json: state.json) == state)
        #expect(state.settingClosed(false, rootEventID: "$a").closed == ["$b"])
        #expect(GsecTopicsState(json: "{}") == GsecTopicsState(enabled: false))
        #expect(GsecTopicsState(json: #"{"enabled":1,"closed":["$x", 3, "nope"]}"#) == GsecTopicsState(enabled: true, closed: ["$x"]))
        #expect(GsecTopicsState(enabled: false).json == #"{"enabled":false}"#)
    }

    @Test func observationFromTimelineItem() {
        let root = GsecJSON.string(["content": GsecTopicCodec.rootContent(title: "Photos")])
        let t = Date(timeIntervalSince1970: 100)
        let obs = GsecTopicObservation.parse(rootEventID: "$r", senderID: "@a:x", timestamp: t, originalEventJSON: root,
                                             latestEditEventJSON: nil, replyCount: 3, latestReplyAt: t.addingTimeInterval(10))
        #expect(obs == GsecTopicObservation(rootEventID: "$r", senderID: "@a:x", timestamp: t, title: "Photos", closed: false,
                                            replyCount: 3, latestReplyAt: t.addingTimeInterval(10)))
    }

    @Test func mergeKeepsKnownTopicsAndOrdersTabs() {
        let t = Date(timeIntervalSince1970: 1000)
        let cached = [GsecTopic(rootEventID: "$old", title: "Old", senderID: "@a", createdAt: t.addingTimeInterval(-100)),
                      GsecTopic(rootEventID: "$r", title: "Stale title", senderID: "@a", createdAt: t)]
        let observed = [GsecTopicObservation(rootEventID: "$r", senderID: "@a", timestamp: t, title: "Fresh", closed: false,
                                             replyCount: 5, latestReplyAt: t.addingTimeInterval(50)),
                        GsecTopicObservation(rootEventID: "$closed", senderID: "@b", timestamp: t.addingTimeInterval(500), title: "Done", closed: true),
                        GsecTopicObservation(rootEventID: "$admin", senderID: "@b", timestamp: t.addingTimeInterval(400), title: "Locked", closed: false)]
        let merged = GsecTopicMerge.merge(known: cached, observed: observed, state: GsecTopicsState(enabled: true, closed: ["$admin"]))
        #expect(merged.map(\.rootEventID) == ["$r", "$old", "$closed", "$admin"])
        #expect(merged[0].title == "Fresh")
        #expect(merged[0].replyCount == 5)
        #expect(merged[3].closedByAdmin && !merged[3].closedByAuthor)
        #expect(merged[2].closedByAuthor)
    }
}

@MainActor
@Suite struct TopicsViewModelTests {
    func make(manage: Bool = true) -> (GsecTopicsViewModel, GsecRoomsMock, GsecRoomsRegistry) {
        let mock = GsecRoomsMock()
        mock.canManageTopics = manage
        let registry = GsecRoomsRegistry(defaults: UserDefaults(suiteName: "gsec.rooms.tests.\(UUID().uuidString)")!)
        let model = GsecTopicsViewModel(roomID: "!g", state: GsecTopicsState(enabled: true), registry: registry)
        model.backend = mock
        return (model, mock, registry)
    }

    @Test func createSendsRootAndOpensThread() async throws {
        let (model, mock, registry) = make()
        model.beginCreate()
        #expect(!model.canSaveEditor)
        model.editorTitle = "Gift"
        await model.saveEditor()
        let sent = try #require(GsecJSON.object(mock.sentMessages.first))
        #expect(sent["body"] as? String == "📌 Gift")
        #expect(mock.openedThreads == ["$topic1"])
        #expect(model.editor == nil)
        #expect(model.topics.map(\.title) == ["Gift"])
        #expect(registry.topics(in: "!g").count == 1) // cached for next time
    }

    @Test func observedTopicsAreCachedAcrossModels() {
        let (model, _, registry) = make()
        model.update(observed: [GsecTopicObservation(rootEventID: "$r", senderID: "@x", timestamp: .now, title: "T", closed: false)])
        #expect(model.topics.count == 1)
        let again = GsecTopicsViewModel(roomID: "!g", state: GsecTopicsState(enabled: true), registry: registry)
        #expect(again.topics.map(\.rootEventID) == ["$r"])
    }

    @Test func authorClosesWithAnEditAdminWithState() async throws {
        let (model, mock, _) = make()
        let own = GsecTopic(rootEventID: "$own", title: "Mine", senderID: mock.ownUserID, createdAt: .now)
        let other = GsecTopic(rootEventID: "$other", title: "Theirs", senderID: "@peter:geopot.eu", createdAt: .now)
        #expect(model.canRename(own) && !model.canRename(other))
        await model.setClosed(true, topic: own)
        let edit = try #require(GsecJSON.object(mock.sentMessages.last))
        #expect((edit["m.relates_to"] as? [String: Any])?["rel_type"] as? String == "m.replace")
        #expect(mock.sentStates.isEmpty)
        await model.setClosed(true, topic: other)
        #expect(GsecTopicsState(json: mock.sentStates.last?.json) == GsecTopicsState(enabled: true, closed: ["$other"]))
        #expect(model.state.closed == ["$other"])
    }

    @Test func membersCannotCloseOthersTopics() async {
        let (model, mock, _) = make(manage: false)
        let other = GsecTopic(rootEventID: "$other", title: "Theirs", senderID: "@peter:geopot.eu", createdAt: .now)
        #expect(!model.canToggleClosed(other))
        await model.setClosed(true, topic: other)
        #expect(mock.sentStates.isEmpty)
        #expect(model.errorMessage != nil)
        await model.setEnabled(false)
        #expect(mock.sentStates.isEmpty)
    }

    @Test func renameEditsTheRoot() async throws {
        let (model, mock, _) = make()
        let own = GsecTopic(rootEventID: "$own", title: "Mine", closedByAuthor: true, senderID: mock.ownUserID, createdAt: .now)
        model.beginRename(own)
        #expect(model.editorTitle == "Mine")
        model.editorTitle = "Renamed"
        await model.saveEditor()
        let edit = try #require(GsecJSON.object(mock.sentMessages.last))
        let newContent = try #require(edit["m.new_content"] as? [String: Any])
        #expect(newContent["body"] as? String == "🔒 Renamed") // stays closed
    }

    @Test func enableToggleSendsStateAndMarksRegistry() async {
        let (model, mock, registry) = make()
        await model.setEnabled(false)
        #expect(GsecTopicsState(json: mock.sentStates.last?.json).enabled == false)
        #expect(!model.isEnabled)
        await model.setEnabled(true)
        #expect(registry.kind(of: "!g") == .topics)
    }

    @Test func closedTopicsAreHiddenUntilShown() {
        let mock = GsecRoomsMock()
        let model = mock.topicsModel()
        #expect(model.closedCount == 1)
        #expect(model.visibleTopics.count == 3)
        model.showClosed = true
        #expect(model.visibleTopics.count == 4)
    }
}

@MainActor
@Suite struct RegistryAndGalleryTests {
    @Test func registryPersists() {
        let suite = "gsec.rooms.tests.\(UUID().uuidString)"
        let a = GsecRoomsRegistry(defaults: UserDefaults(suiteName: suite)!)
        a.markChannel("!c", state: GsecChannelState(discussionRoomID: "!d", via: ["geopot.eu"]))
        a.markDiscussion("!d", channelRoomID: "!c")
        a.setTopicsEnabled(true, in: "!g")
        a.setTopicsEnabled(true, in: "!c") // a channel stays a channel
        let b = GsecRoomsRegistry(defaults: UserDefaults(suiteName: suite)!)
        #expect(b.kind(of: "!c") == .channel)
        #expect(b.kind(of: "!d") == .discussion)
        #expect(b.kind(of: "!g") == .topics)
        #expect(b.channelState("!c") == GsecChannelState(discussionRoomID: "!d", via: ["geopot.eu"]))
        b.setTopicsEnabled(false, in: "!g")
        b.clearKind("!c")
        #expect(b.kind(of: "!g") == nil)
        #expect(b.kind(of: "!c") == nil)
    }

    @Test func galleryHasEveryScreenOnce() {
        let screens = GsecRoomsGallery.screens
        #expect(screens.count == 7)
        #expect(Set(screens.map(\.id)).count == screens.count)
        #expect(screens.allSatisfy { $0.id.hasPrefix("rooms-") && !$0.title.isEmpty })
    }
}
