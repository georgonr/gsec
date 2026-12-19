// GSEC (L2-A): channel codecs, power levels, creation flow, anchors and comments.
import Foundation
@testable import GsecRooms
import Testing

@Suite struct ChannelCodecTests {
    @Test func channelStateRoundTrip() throws {
        let state = GsecChannelState(discussionRoomID: "!d:geopot.eu", via: ["geopot.eu"])
        #expect(state.json == #"{"discussion_room":"!d:geopot.eu","version":1,"via":["geopot.eu"]}"#)
        #expect(GsecChannelState(json: state.json) == state)
        // Removed state ({}), foreign junk and a bad room ID
        #expect(GsecChannelState(json: "{}") == nil)
        #expect(GsecChannelState(json: "not json") == nil)
        #expect(GsecChannelState(json: ##"{"version":1,"discussion_room":"#alias:x"}"##)?.discussionRoomID == nil)
        // Newer versions stay readable
        #expect(GsecChannelState(json: #"{"version":2,"discussion_room":"!d","extra":true}"#)?.discussionRoomID == "!d")
    }

    @Test func discussionStateRoundTrip() {
        let state = GsecChannelDiscussionState(channelRoomID: "!c:geopot.eu", via: ["geopot.eu"])
        #expect(GsecChannelDiscussionState(json: state.json) == state)
        #expect(GsecChannelDiscussionState(json: #"{"version":1}"#) == nil)
    }

    @Test func channelRoomOnlyLetsAdminsPost() {
        let request = GsecChannelCreationRequest(name: "  News ", access: .publicLink, aliasLocalPart: "News", creatorUserID: "@a:geopot.eu")
        let spec = GsecChannelSpecs.channelRoom(request)
        #expect(spec.isEncrypted)
        #expect(spec.name == "News")
        #expect(spec.aliasLocalPart == "news")
        #expect(spec.joinRule == .publicJoin)
        let members = spec.powerLevels.usersDefault ?? 0
        // In an E2EE room every message, reaction and thread reply is m.room.encrypted.
        for type in ["m.room.encrypted", "m.room.message", "m.reaction", "anything.else"] {
            #expect(spec.powerLevels.levelToSend(type) > members, "\(type) must need more than a member has")
            #expect(spec.powerLevels.levelToSend(type) <= 50, "\(type) moderators must still post")
        }
        let invite = GsecChannelSpecs.channelRoom(GsecChannelCreationRequest(name: "X", access: .inviteOnly, aliasLocalPart: "x", creatorUserID: "@a:geopot.eu"))
        #expect(invite.joinRule == .invite)
        #expect(invite.preset == .privateChat)
        #expect(invite.powerLevels.invite == 50)
    }

    @Test func discussionRoomLetsMembersCommentAndIsRestrictedToTheChannel() {
        let request = GsecChannelCreationRequest(name: "News", creatorUserID: "@a:geopot.eu")
        let spec = GsecChannelSpecs.discussionRoom(request, channelRoomID: "!c:geopot.eu")
        #expect(spec.isEncrypted)
        #expect(spec.joinRule == .restricted(roomID: "!c:geopot.eu"))
        #expect(spec.powerLevels.levelToSend("m.room.encrypted") == 0)
        #expect(spec.aliasLocalPart == nil)
        #expect(spec.name.contains("News"))
    }

    @Test func aliasRules() {
        #expect(GsecChannelSpecs.isValidAliasLocalPart("news-springfield_2"))
        #expect(!GsecChannelSpecs.isValidAliasLocalPart(""))
        #expect(!GsecChannelSpecs.isValidAliasLocalPart("News"))
        #expect(!GsecChannelSpecs.isValidAliasLocalPart("news:x"))
        #expect(!GsecChannelSpecs.isValidAliasLocalPart("naïve"))
        #expect(GsecChannelSpecs.suggestedAlias(for: "News from Springfield!") == "news-from-springfield")
        #expect(GsecChannelSpecs.suggestedAlias(for: "Zoë's Crème Fête") == "zoe-s-creme-fete")
        #expect(GsecChannelSpecs.validate(GsecChannelCreationRequest(name: " ", aliasLocalPart: "Bad Alias", creatorUserID: "@a:x")) == [.missingName, .invalidAlias])
        #expect(GsecChannelSpecs.validate(GsecChannelCreationRequest(name: "Ok", creatorUserID: "@a:x")).isEmpty)
    }

    @Test func inviteLinkUsesGsecLinks() {
        #expect(GsecChannelSpecs.inviteLink(roomID: "!c:geopot.eu", canonicalAlias: "#news:geopot.eu", serverName: "geopot.eu")
            == "https://geopot.eu/r/%23news:geopot.eu")
        #expect(GsecChannelSpecs.inviteLink(roomID: "!c:geopot.eu", canonicalAlias: nil, serverName: "geopot.eu")
            == "https://geopot.eu/r/!c:geopot.eu?via=geopot.eu")
    }

    @Test func anchorHasAReadableBodyAndTheReference() throws {
        let post = GsecChannelPost(eventID: "$p1", senderName: "Town Hall", body: "No water tomorrow\non Main Street.", timestamp: .now)
        let content = GsecChannelEvents.anchorContent(post: post, channelRoomID: "!c:geopot.eu", channelName: "Springfield", via: ["geopot.eu"])
        #expect(content["msgtype"] as? String == "m.text")
        let body = try #require(content["body"] as? String)
        #expect(body.contains("Springfield"))
        #expect(body.contains("No water tomorrow on Main Street."))
        #expect(body.contains("https://geopot.eu/r/!c:geopot.eu/$p1?via=geopot.eu"))
        // Round trip through JSON, as the discussion timeline delivers it
        let eventJSON = GsecJSON.string(["type": "m.room.message", "event_id": "$a", "content": content])
        let anchor = try #require(GsecChannelAnchor.parse(eventID: "$a", eventJSON: eventJSON, timestamp: .now, replyCount: 2))
        #expect(anchor.post == GsecChannelPostRef(roomID: "!c:geopot.eu", eventID: "$p1"))
        #expect(anchor.replyCount == 2)
        // A normal message is no anchor
        #expect(GsecChannelAnchor.parse(eventID: "$x", eventJSON: #"{"content":{"msgtype":"m.text","body":"hi"}}"#, timestamp: .now) == nil)
    }

    @Test func commentIsAStandardThreadReply() throws {
        let content = GsecChannelEvents.commentContent(body: "Great", anchorEventID: "$a", latestThreadEventID: "$c1")
        #expect(content["body"] as? String == "Great")
        #expect(content["msgtype"] as? String == "m.text")
        let relation = try #require(content["m.relates_to"] as? [String: Any])
        #expect(relation["rel_type"] as? String == "m.thread")
        #expect(relation["event_id"] as? String == "$a")
        #expect(relation["is_falling_back"] as? Bool == true)
        #expect((relation["m.in_reply_to"] as? [String: Any])?["event_id"] as? String == "$c1")
        let first = GsecChannelEvents.commentContent(body: "1st", anchorEventID: "$a", latestThreadEventID: nil)
        #expect(((first["m.relates_to"] as? [String: Any])?["m.in_reply_to"] as? [String: Any])?["event_id"] as? String == "$a")
        let reaction = GsecChannelEvents.reactionContent(key: "👍", anchorEventID: "$a")
        #expect(GsecJSON.string(reaction) == #"{"m.relates_to":{"event_id":"$a","key":"👍","rel_type":"m.annotation"}}"#)
    }

    @Test func excerpt() {
        #expect(GsecRoomsText.excerpt("a\nb") == "a b")
        #expect(GsecRoomsText.excerpt(String(repeating: "x", count: 200), limit: 10) == "xxxxxxxxxx…")
        #expect(GsecRoomsText.serverName(ofUserID: "@a:geopot.eu") == "geopot.eu")
        #expect(GsecRoomsText.serverName(ofUserID: "@a") == nil)
    }
}

@MainActor
@Suite struct ChannelFlowTests {
    func registry() -> GsecRoomsRegistry {
        let name = "gsec.rooms.tests.\(UUID().uuidString)"
        return GsecRoomsRegistry(defaults: UserDefaults(suiteName: name)!)
    }

    @Test func creationCreatesTwoLinkedRooms() async throws {
        let mock = GsecRoomsMock()
        let registry = registry()
        let request = GsecChannelCreationRequest(name: "News", aliasLocalPart: "news", creatorUserID: mock.ownUserID)
        let created = try await GsecChannelCreationFlow.create(request, creator: mock, registry: registry).get()
        #expect(mock.createdSpecs.count == 2)
        #expect(mock.createdSpecs.allSatisfy { $0.isEncrypted })
        #expect(mock.createdSpecs[1].joinRule == .restricted(roomID: created.channelRoomID))
        #expect(mock.sentStates.count == 2)
        #expect(mock.sentStates[0].roomID == created.channelRoomID)
        #expect(mock.sentStates[0].type == "eu.geopot.gsec.channel")
        #expect(GsecChannelState(json: mock.sentStates[0].json)?.discussionRoomID == created.discussionRoomID)
        #expect(mock.sentStates[1].type == "eu.geopot.gsec.channel_discussion")
        #expect(GsecChannelDiscussionState(json: mock.sentStates[1].json)?.channelRoomID == created.channelRoomID)
        #expect(created.link == "https://geopot.eu/r/%23news:geopot.eu")
        #expect(registry.kind(of: created.channelRoomID) == .channel)
        #expect(registry.kind(of: created.discussionRoomID) == .discussion)
        #expect(registry.channel(forDiscussion: created.discussionRoomID) == created.channelRoomID)
        // persisted
        #expect(registry.channelState(created.channelRoomID)?.discussionRoomID == created.discussionRoomID)
    }

    @Test func creationFailures() async {
        let mock = GsecRoomsMock()
        let invalid = await GsecChannelCreationFlow.create(GsecChannelCreationRequest(name: "", creatorUserID: "@a:x"), creator: mock, registry: registry())
        #expect(invalid == .failure(.invalid([.missingName])))
        mock.failSends = true
        let failed = await GsecChannelCreationFlow.create(GsecChannelCreationRequest(name: "X", creatorUserID: "@a:x"), creator: mock, registry: registry())
        #expect(failed == .failure(.channelRoomFailed))
    }

    @Test func createViewModelSuggestsAliasAndCreates() async {
        let mock = GsecRoomsMock()
        let model = GsecChannelCreateViewModel(creator: mock, ownUserID: mock.ownUserID)
        #expect(!model.canCreate)
        model.name = "Springfield City"
        #expect(model.aliasLocalPart == "springfield-city")
        #expect(model.linkPreview == "https://geopot.eu/r/%23springfield-city:geopot.eu")
        model.aliasEditedByUser("springfield")
        model.name = "Springfield City Official"
        #expect(model.aliasLocalPart == "springfield") // no longer overwritten
        model.access = .inviteOnly
        #expect(model.request.normalizedAlias == nil) // invite-only channels get no address
        var createdID: String?
        model.onCreated = { createdID = $0.channelRoomID }
        await model.create()
        #expect(createdID != nil)
        #expect(model.errorMessage == nil)
    }

    @Test func earliestAnchorWins() {
        let ref = GsecChannelPostRef(roomID: "!c", eventID: "$p")
        let t = Date(timeIntervalSince1970: 1000)
        let late = GsecChannelAnchor(eventID: "$late", post: ref, timestamp: t.addingTimeInterval(5), replyCount: 1)
        let early = GsecChannelAnchor(eventID: "$early", post: ref, timestamp: t, replyCount: 4,
                                      reactions: [GsecReactionCount(key: "👍", count: 1, includesMe: false),
                                                  GsecReactionCount(key: "❤️", count: 3, includesMe: true),
                                                  GsecReactionCount(key: "x", count: 0, includesMe: false)])
        let foreign = GsecChannelAnchor(eventID: "$f", post: GsecChannelPostRef(roomID: "!other", eventID: "$p2"), timestamp: t)
        let summaries = GsecChannelMerge.summaries(anchors: [late, early, foreign], channelRoomID: "!c")
        #expect(summaries.count == 1)
        #expect(summaries["$p"]?.anchorEventID == "$early")
        #expect(summaries["$p"]?.commentCount == 4)
        #expect(summaries["$p"]?.reactions.map(\.key) == ["❤️", "👍"])
    }

    @Test func firstCommentCreatesTheAnchorThenReplies() async throws {
        let mock = GsecRoomsMock()
        let feed = GsecChannelFeed(channelRoomID: "!c:geopot.eu", channelName: "Springfield",
                                   state: GsecChannelState(discussionRoomID: "!d:geopot.eu", via: ["geopot.eu"]))
        feed.backend = mock
        let post = GsecChannelPost(eventID: "$p", senderName: "Town Hall", body: "Notice", timestamp: .now)
        feed.openComments(for: post)
        #expect(feed.openedPost == post)
        let model = GsecChannelCommentsViewModel(post: post, feed: feed)
        await model.start() // no anchor yet: nothing observed
        #expect(mock.sentDiscussion.isEmpty)
        model.draft = "  Thanks  "
        #expect(model.canSend)
        await model.send()
        #expect(mock.sentDiscussion.count == 2)
        let anchor = try #require(GsecJSON.object(mock.sentDiscussion[0]))
        #expect(GsecChannelPostRef(messageContent: anchor) == GsecChannelPostRef(roomID: "!c:geopot.eu", eventID: "$p"))
        let comment = try #require(GsecJSON.object(mock.sentDiscussion[1]))
        #expect(comment["body"] as? String == "Thanks")
        #expect((comment["m.relates_to"] as? [String: Any])?["event_id"] as? String == "$mock1")
        #expect(model.draft.isEmpty)
        #expect(feed.summary(for: "$p").anchorEventID == "$mock1")

        // second comment reuses the anchor
        model.draft = "One more"
        await model.send()
        #expect(mock.sentDiscussion.count == 3)
    }

    @Test func reactionsAreOptimisticAndRolledBack() async {
        let mock = GsecRoomsMock()
        let feed = GsecChannelFeed(channelRoomID: "!c", channelName: "C", state: GsecChannelState(discussionRoomID: "!d"))
        feed.backend = mock
        feed.update(anchors: [GsecChannelAnchor(eventID: "$a", post: GsecChannelPostRef(roomID: "!c", eventID: "$p"), timestamp: .now,
                                                reactions: [GsecReactionCount(key: "👍", count: 2, includesMe: false)])])
        let model = GsecChannelCommentsViewModel(post: GsecChannelPost(eventID: "$p", senderName: "A", body: "B", timestamp: .now), feed: feed)
        mock.thread = GsecChannelThread(comments: [], reactions: [GsecReactionCount(key: "👍", count: 2, includesMe: false)])
        await model.start()
        await model.toggleReaction("👍")
        #expect(model.reactions.first == GsecReactionCount(key: "👍", count: 3, includesMe: true))
        #expect(mock.toggled.first?.0 == "$a")
        mock.failSends = true
        await model.toggleReaction("🙏")
        #expect(!model.reactions.contains { $0.key == "🙏" })
        #expect(model.errorMessage != nil)
    }

    @Test func noDiscussionNoComments() {
        let feed = GsecChannelFeed(channelRoomID: "!c", channelName: "C", state: nil)
        feed.openComments(for: GsecChannelPost(eventID: "$p", senderName: "A", body: "B", timestamp: .now))
        #expect(feed.openedPost == nil)
        #expect(feed.summary(for: "$p") == .empty)
    }

    @Test func runtimeKeepsTheNewerFeed() {
        let runtime = GsecRoomsRuntime()
        let a = GsecChannelFeed(channelRoomID: "!c", channelName: "C", state: nil)
        let b = GsecChannelFeed(channelRoomID: "!c", channelName: "C", state: nil)
        runtime.register(a)
        runtime.register(b)
        runtime.unregister(feed: a)
        #expect(runtime.feed(for: "!c") === b)
        runtime.unregister(feed: b)
        #expect(runtime.feed(for: "!c") == nil)
    }
}
