// GSEC (R-2701): community screen order, one-tap join buttons, chat list items, registry, welcome logic.
import Foundation
@testable import GsecCommunities
import Testing

@MainActor
@Suite struct CommunityModelTests {
    @Test func childActions() {
        #expect(GsecCommunityChildAction.for(joinRule: .restricted, membership: .none) == .join)
        #expect(GsecCommunityChildAction.for(joinRule: .publicJoin, membership: .none) == .join)
        #expect(GsecCommunityChildAction.for(joinRule: .knockRestricted, membership: .none) == .join)
        #expect(GsecCommunityChildAction.for(joinRule: .knock, membership: .none) == .requestToJoin)
        #expect(GsecCommunityChildAction.for(joinRule: .knock, membership: .knocked) == .pending)
        #expect(GsecCommunityChildAction.for(joinRule: .invite, membership: .none) == .unavailable)
        #expect(GsecCommunityChildAction.for(joinRule: .invite, membership: .invited) == .join)
        #expect(GsecCommunityChildAction.for(joinRule: .knock, membership: .joined) == .open)
        #expect(GsecCommunityChildAction.for(joinRule: .publicJoin, membership: .banned) == .unavailable)
        #expect(GsecCommunityChildAction.requestToJoin.title == communitiesTr("community_child_request"))
        #expect(GsecCommunityChildAction.unavailable.title == nil)
    }

    @Test func layoutPutsAnnouncementsFirstThenJoinedThenOthers() {
        let children = [
            GsecCommunityChild(id: "!g2", name: "B", memberCount: 1, joinRule: .restricted, membership: .none),
            GsecCommunityChild(id: "!g1", name: "A", memberCount: 1, joinRule: .restricted, membership: .joined),
            GsecCommunityChild(id: "!ann", name: "Announcements", memberCount: 9, joinRule: .restricted, membership: .none, isChannel: true),
            GsecCommunityChild(id: "!sub", name: "Sub", memberCount: 1, joinRule: .restricted, membership: .none, isSpace: true),
            GsecCommunityChild(id: "!g1", name: "A", memberCount: 1, joinRule: .restricted, membership: .joined)
        ]
        let layout = GsecCommunityLayout(children: children, announcementsRoomID: "!ann")
        #expect(layout.announcements?.id == "!ann")
        #expect(layout.joined.map(\.id) == ["!g1"])
        #expect(layout.others.map(\.id) == ["!g2"])
        #expect(layout.ordered.map(\.id) == ["!ann", "!g1", "!g2"])
        let generic = GsecCommunityLayout.order(["x", "ann", "j"], id: { $0 }, isJoined: { $0 == "j" }, announcementsRoomID: "ann")
        #expect(generic == ["ann", "j", "x"])
    }

    @Test func listItemsSortAndSumUnread() {
        #expect(GsecCommunityListItem.unreadSum(of: ["!a", "!b", "!c"]) { ["!a": 2, "!b": 3][$0] ?? 0 } == 5)
        let model = GsecCommunitiesListModel()
        model.update([GsecCommunityListItem(id: "2", name: "Zurich"), GsecCommunityListItem(id: "1", name: "Bratislava")])
        #expect(model.items.map(\.id) == ["1", "2"])
    }

    @Test func registryRemembersCommunitiesAndAutoJoinsOnce() {
        let defaults = UserDefaults(suiteName: "gsec.communities.registry.\(UUID().uuidString)")!
        let registry = GsecCommunitiesRegistry(defaults: defaults)
        registry.markCommunity("!s", announcementsRoomID: "!a")
        #expect(registry.isCommunity("!s"))
        #expect(registry.community(ofAnnouncements: "!a") == "!s")
        #expect(registry.shouldAutoJoinAnnouncements(of: "!s"))
        #expect(!registry.shouldAutoJoinAnnouncements(of: "!s"))
        let reloaded = GsecCommunitiesRegistry(defaults: defaults)
        #expect(reloaded.announcementsRoomID(of: "!s") == "!a")
        #expect(!reloaded.shouldAutoJoinAnnouncements(of: "!s"))
    }
}

@MainActor
@Suite struct WelcomeLogicTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let on = GsecWelcomeState(enabled: true, eventID: "$orig")

    func event(_ id: String, at offset: TimeInterval, body: String = "Welcome", repostOf: String? = nil) -> GsecWelcomeEvent {
        GsecWelcomeEvent(eventID: id, senderID: "@admin", timestamp: t0.addingTimeInterval(offset), content: GsecWelcomeContent(body: body, repostOf: repostOf))
    }

    @Test func repostIsDueAfterAJoinNewerThanTheLatestWelcome() {
        let joins = [GsecMemberJoin(userID: "@new", timestamp: t0.addingTimeInterval(100))]
        #expect(GsecWelcomeRepost.isDue(state: on, ownLevel: 50, ownUserID: "@admin", joins: joins, latestWelcomeAt: t0, lastRepostAt: nil, now: t0.addingTimeInterval(200)))
        // the latest welcome is newer than the join
        #expect(!GsecWelcomeRepost.isDue(state: on, ownLevel: 100, ownUserID: "@admin", joins: joins, latestWelcomeAt: t0.addingTimeInterval(150), lastRepostAt: nil, now: t0.addingTimeInterval(200)))
        // own joins don't count
        #expect(!GsecWelcomeRepost.isDue(state: on, ownLevel: 100, ownUserID: "@new", joins: joins, latestWelcomeAt: t0, lastRepostAt: nil, now: t0.addingTimeInterval(200)))
        // below PL 50
        #expect(!GsecWelcomeRepost.isDue(state: on, ownLevel: 0, ownUserID: "@admin", joins: joins, latestWelcomeAt: t0, lastRepostAt: nil, now: t0.addingTimeInterval(200)))
        // switched off / no state
        #expect(!GsecWelcomeRepost.isDue(state: .off, ownLevel: 100, ownUserID: "@admin", joins: joins, latestWelcomeAt: t0, lastRepostAt: nil, now: t0.addingTimeInterval(200)))
        #expect(!GsecWelcomeRepost.isDue(state: nil, ownLevel: 100, ownUserID: "@admin", joins: joins, latestWelcomeAt: t0, lastRepostAt: nil, now: t0.addingTimeInterval(200)))
    }

    @Test func atMostOneRepostPerTenMinutes() {
        let joins = [GsecMemberJoin(userID: "@new", timestamp: t0.addingTimeInterval(1000))]
        let now = t0.addingTimeInterval(1100)
        #expect(!GsecWelcomeRepost.isDue(state: on, ownLevel: 100, ownUserID: "@admin", joins: joins, latestWelcomeAt: t0, lastRepostAt: now.addingTimeInterval(-599), now: now))
        #expect(GsecWelcomeRepost.isDue(state: on, ownLevel: 100, ownUserID: "@admin", joins: joins, latestWelcomeAt: t0, lastRepostAt: now.addingTimeInterval(-600), now: now))
    }

    @Test func repostRepeatsTheNewestBodyAndPointsAtTheOriginal() {
        let events = [event("$orig", at: 0, body: "First"), event("$r1", at: 50, body: "First", repostOf: "$orig")]
        #expect(GsecWelcomeRepost.repostContent(state: on, events: events)?.json == #"{"body":"First","repost_of":"$orig","version":1}"#)
        #expect(GsecWelcomeRepost.repostContent(state: on, events: []) == nil)
        #expect(GsecWelcomeRepost.repostContent(state: .off, events: events) == nil)
    }

    @Test func randomDelayIsBetween5And60Seconds() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let delay = GsecWelcomeRepost.randomDelay(using: &generator)
            #expect(delay >= 5 && delay <= 60)
        }
    }

    @Test func cardShowsTheNewestWelcomeAfterTheOwnJoin() {
        let events = [event("$orig", at: 0, body: "old"), event("$r1", at: 500, body: "new", repostOf: "$orig"), event("$r0", at: 300, body: "mid", repostOf: "$orig")]
        #expect(GsecWelcomeDisplay.card(events: events, ownJoinedAt: t0.addingTimeInterval(200), state: on, isDismissed: false)?.eventID == "$r1")
        #expect(GsecWelcomeDisplay.card(events: events, ownJoinedAt: t0.addingTimeInterval(600), state: on, isDismissed: false) == nil)
        #expect(GsecWelcomeDisplay.card(events: events, ownJoinedAt: t0, state: on, isDismissed: true) == nil)
        #expect(GsecWelcomeDisplay.card(events: events, ownJoinedAt: t0, state: .off, isDismissed: false) == nil)
        #expect(GsecWelcomeDisplay.card(events: events, ownJoinedAt: nil, state: on, isDismissed: false) == nil)
        // QA BUG5: a member who was already there when the welcome ($orig at 0) was set never gets the card;
        // one who joined later (and cannot read $orig) gets the newest re-post
        let stateWithOriginal = GsecWelcomeState(enabled: true, eventID: "$orig")
        #expect(GsecWelcomeDisplay.card(events: events, ownJoinedAt: t0.addingTimeInterval(-10), state: stateWithOriginal, isDismissed: false) == nil)
        #expect(GsecWelcomeDisplay.card(events: Array(events.dropFirst()), ownJoinedAt: t0.addingTimeInterval(200), state: stateWithOriginal,
                                        isDismissed: false)?.eventID == "$r1")
    }

    @Test func storeRemembersDismissalAndReposts() {
        let store = GsecWelcomeStore(defaults: UserDefaults(suiteName: "gsec.welcome.\(UUID().uuidString)")!)
        #expect(!store.isDismissed("!r"))
        store.dismiss("!r")
        #expect(store.isDismissed("!r"))
        #expect(store.lastRepost(in: "!r") == nil)
        store.recordRepost(in: "!r", at: t0)
        #expect(store.lastRepost(in: "!r") == t0)
    }

    @Test func settingsSendEventThenState() async {
        let mock = GsecCommunitiesMock()
        let model = GsecWelcomeSettingsModel(state: nil)
        model.backend = mock
        #expect(!model.canSave)
        model.isEnabled = true
        model.text = "  Welcome!  "
        #expect(model.canSave)
        await model.save()
        #expect(mock.welcomeEvents == [#"{"body":"Welcome!","version":1}"#])
        #expect(mock.sentStates.last?.json == #"{"enabled":true,"event_id":"$welcome1","version":1}"#)
        model.isEnabled = false
        #expect(model.canSave)
        await model.save()
        #expect(mock.sentStates.last?.json == #"{"enabled":false,"version":1}"#)
        model.text = String(repeating: "x", count: 1001)
        model.isEnabled = true
        #expect(!model.canSave)
    }
}
