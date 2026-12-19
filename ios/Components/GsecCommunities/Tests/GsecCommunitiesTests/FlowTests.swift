// GSEC (R-2701): community creation, children, admins and removal against the in-memory backend.
import Foundation
@testable import GsecCommunities
import GsecRooms
import Testing

@MainActor
@Suite struct CommunityFlowTests {
    func freshMock() -> GsecCommunitiesMock { GsecCommunitiesMock() }

    func registry() -> GsecCommunitiesRegistry {
        let suite = "gsec.communities.tests.\(UUID().uuidString)"
        return GsecCommunitiesRegistry(defaults: UserDefaults(suiteName: suite)!)
    }

    func roomsRegistry() -> GsecRoomsRegistry {
        GsecRoomsRegistry(defaults: UserDefaults(suiteName: "gsec.communities.tests.rooms.\(UUID().uuidString)")!)
    }

    @Test func createsSpaceAnnouncementsAndLinks() async throws {
        let mock = freshMock()
        let registry = registry()
        let request = GsecCommunityCreationRequest(name: "Main Street School", description: "", creatorUserID: mock.ownUserID,
                                                   avatarURL: "mxc://geopot.eu/i", announcementsName: "Announcements")
        let result = await GsecCommunityCreationFlow.create(request, backend: mock, registry: registry, roomsRegistry: roomsRegistry())
        let community = try result.get()
        #expect(mock.createdSpaces.count == 1)
        #expect(mock.createdSpaces[0].avatarURL == "mxc://geopot.eu/i")
        // channel + discussion room
        #expect(mock.createdRooms.count == 2)
        #expect(mock.createdRooms[0].name == "Announcements")
        #expect(mock.createdRooms[0].joinRule == .restricted(roomID: community.spaceID))
        #expect(mock.createdRooms[1].joinRule == .restricted(roomID: community.announcementsRoomID))

        let child = try #require(mock.sentStates.first { $0.type == "m.space.child" })
        #expect(child.roomID == community.spaceID)
        #expect(child.stateKey == community.announcementsRoomID)
        #expect(child.json == #"{"order":"0","suggested":true,"via":["geopot.eu"]}"#)
        let parent = try #require(mock.sentStates.first { $0.type == "m.space.parent" })
        #expect(parent.roomID == community.announcementsRoomID)
        #expect(parent.stateKey == community.spaceID)
        #expect(parent.json == #"{"canonical":true,"via":["geopot.eu"]}"#)
        let marker = try #require(mock.sentStates.first { $0.type == "eu.geopot.gsec.community" })
        #expect(marker.roomID == community.spaceID)
        #expect(marker.stateKey == "")
        #expect(marker.json == "{\"announcements\":\"\(community.announcementsRoomID)\",\"version\":1}")
        // the channel links of GsecRooms are unchanged
        #expect(mock.sentStates.contains { $0.type == "eu.geopot.gsec.channel" && $0.roomID == community.announcementsRoomID })
        #expect(registry.announcementsRoomID(of: community.spaceID) == community.announcementsRoomID)
        #expect(community.link == "https://geopot.eu/c/\(community.spaceID)?via=geopot.eu")
    }

    @Test func creationFailures() async {
        let mock = freshMock()
        #expect(await GsecCommunityCreationFlow.create(GsecCommunityCreationRequest(name: "  ", creatorUserID: mock.ownUserID), backend: mock, registry: registry()) == .failure(.invalid))
        mock.failSpace = true
        #expect(await GsecCommunityCreationFlow.create(GsecCommunityCreationRequest(name: "A", creatorUserID: mock.ownUserID), backend: mock, registry: registry()) == .failure(.spaceFailed))
        mock.failSpace = false
        mock.failRoomCreation = true
        let result = await GsecCommunityCreationFlow.create(GsecCommunityCreationRequest(name: "A", creatorUserID: mock.ownUserID), backend: mock,
                                                            registry: registry(), roomsRegistry: roomsRegistry())
        guard case .failure(.announcementsFailed(let space)) = result else { Issue.record("expected announcementsFailed"); return }
        #expect(space.hasPrefix("!space"))
    }

    @Test func addExistingInviteRoomOpensItToMembers() async {
        let mock = freshMock()
        mock.joinRules["!g:geopot.eu"] = "invite"
        let result = await GsecCommunityChildren.addExisting(roomID: "!g:geopot.eu", spaceID: "!s:geopot.eu", openToMembers: true, backend: mock)
        #expect(result == GsecAddChildResult(added: true, parentSet: true, openedToMembers: true))
        #expect(mock.sentStates.map(\.type) == ["m.space.child", "m.space.parent", "m.room.join_rules"])
        #expect(mock.sentStates[0].json == #"{"via":["geopot.eu"]}"#)
        #expect(mock.sentStates[2].json == #"{"allow":[{"room_id":"!s:geopot.eu","type":"m.room_membership"}],"join_rule":"restricted"}"#)
    }

    @Test func addExistingWithoutPowerInTheRoomStillListsIt() async {
        let mock = freshMock()
        mock.joinRules["!g:geopot.eu"] = "invite"
        mock.deniedStateRooms = ["!g:geopot.eu"]
        let result = await GsecCommunityChildren.addExisting(roomID: "!g:geopot.eu", spaceID: "!s:geopot.eu", openToMembers: true, backend: mock)
        #expect(result == GsecAddChildResult(added: true, parentSet: false, openedToMembers: false))
        #expect(mock.sentStates.map(\.type) == ["m.space.child"])
    }

    @Test func addExistingPublicRoomKeepsItsJoinRule() async {
        let mock = freshMock()
        mock.joinRules["!g:geopot.eu"] = "public"
        let result = await GsecCommunityChildren.addExisting(roomID: "!g:geopot.eu", spaceID: "!s:geopot.eu", openToMembers: true, backend: mock)
        #expect(result.openedToMembers == false)
        #expect(await GsecCommunityChildren.canOpenToMembers(roomID: "!g:geopot.eu", backend: mock) == false)
        let notOpened = await GsecCommunityChildren.addExisting(roomID: "!h:geopot.eu", spaceID: "!s:geopot.eu", openToMembers: false, backend: mock)
        #expect(notOpened.openedToMembers == false)
    }

    @Test func newGroupAndChannelAreChildren() async throws {
        let mock = freshMock()
        let group = await GsecCommunityChildren.createGroup(name: "Board", topic: nil, visibility: .onApproval, spaceID: "!s:geopot.eu", backend: mock)
        #expect(group != nil)
        #expect(mock.createdRooms.last?.joinRule == .knock)
        #expect(mock.sentStates.contains { $0.type == "m.space.child" && $0.stateKey == group })

        let request = GsecChannelCreationRequest(name: "Cafeteria", access: .inviteOnly, creatorUserID: mock.ownUserID)
        let channel = try await GsecCommunityChildren.createChannel(request, spaceID: "!s:geopot.eu", backend: mock, roomsRegistry: roomsRegistry()).get()
        #expect(mock.createdRooms.first { $0.name == "Cafeteria" }?.joinRule == .restricted(roomID: "!s:geopot.eu"))
        #expect(mock.sentStates.contains { $0.type == "m.space.child" && $0.stateKey == channel.channelRoomID && $0.roomID == "!s:geopot.eu" })
        #expect(mock.sentStates.contains { $0.type == "m.space.parent" && $0.roomID == channel.channelRoomID })
    }

    @Test func removingAChildSendsEmptyContents() async {
        let mock = freshMock()
        #expect(await GsecCommunityChildren.remove(roomID: "!g:geopot.eu", spaceID: "!s:geopot.eu", backend: mock))
        #expect(mock.sentStates.map { "\($0.roomID) \($0.type) \($0.stateKey) \($0.json)" }
            == ["!s:geopot.eu m.space.child !g:geopot.eu {}", "!g:geopot.eu m.space.parent !s:geopot.eu {}"])
    }

    // MARK: Admins and removal

    static let space = GsecCommunityRoomRef(id: "!s", name: "School")
    static let announcements = GsecCommunityRoomRef(id: "!a", name: "Announcements")
    static let discussion = GsecCommunityRoomRef(id: "!d", name: "Announcements – discussion")
    static let group = GsecCommunityRoomRef(id: "!g", name: "Parents")

    func moderationMock() -> GsecCommunitiesMock {
        let mock = freshMock()
        let me = mock.ownUserID
        mock.snapshots = [
            "!s": GsecPowerSnapshot(ownUserID: me, users: [me: 100, "@eva:geopot.eu": 0], kick: 100),
            "!a": GsecPowerSnapshot(ownUserID: me, users: [me: 100], kick: 50),
            "!d": GsecPowerSnapshot(ownUserID: me, users: [me: 100], kick: 50),
            // a group where Jana is only a member
            "!g": GsecPowerSnapshot(ownUserID: me, users: [me: 0, "@peter:geopot.eu": 100], kick: 50)
        ]
        mock.memberships = ["!s": ["@eva:geopot.eu": "join"], "!a": ["@eva:geopot.eu": "join"], "!d": ["@eva:geopot.eu": "invite"],
                            "!g": ["@eva:geopot.eu": "knock"]]
        return mock
    }

    @Test func makeAdminSetsLevel100WhereAllowed() async {
        let mock = moderationMock()
        let result = await GsecCommunityModeration.setAdmin("@eva:geopot.eu", isAdmin: true, space: Self.space,
                                                            children: [Self.announcements, Self.discussion, Self.group], backend: mock)
        #expect(result.succeeded.map(\.id) == ["!s", "!a", "!d"])
        #expect(result.failed.map(\.id) == ["!g"])
        #expect(mock.levelChanges.allSatisfy { $0.level == 100 && $0.userID == "@eva:geopot.eu" })
    }

    @Test func removeAdminSetsLevel0AndSkipsRoomsWhereNotRaised() async {
        let mock = moderationMock()
        _ = await GsecCommunityModeration.setAdmin("@eva:geopot.eu", isAdmin: true, space: Self.space, children: [Self.announcements], backend: mock)
        // Jana (100) cannot demote another 100 under the Matrix rules unless she is a v12 creator.
        let blocked = await GsecCommunityModeration.setAdmin("@eva:geopot.eu", isAdmin: false, space: Self.space, children: [Self.announcements], backend: mock)
        #expect(blocked.failed.map(\.id) == ["!s"])
        mock.snapshots["!s"]?.creators = [mock.ownUserID]
        mock.snapshots["!a"]?.creators = [mock.ownUserID]
        let removed = await GsecCommunityModeration.setAdmin("@eva:geopot.eu", isAdmin: false, space: Self.space,
                                                             children: [Self.announcements, Self.discussion], backend: mock)
        #expect(removed.succeeded.map(\.id) == ["!s", "!a"]) // !d: Eva was never raised there
        #expect(removed.isComplete)
    }

    @Test func spaceFailureStopsTheAdminChange() async {
        let mock = moderationMock()
        mock.snapshots["!s"] = GsecPowerSnapshot(ownUserID: mock.ownUserID, users: [mock.ownUserID: 50])
        let result = await GsecCommunityModeration.setAdmin("@eva:geopot.eu", isAdmin: true, space: Self.space, children: [Self.announcements], backend: mock)
        #expect(result.failed.map(\.id) == ["!s"])
        #expect(mock.levelChanges.isEmpty)
    }

    @Test func removeFromCommunityKicksEverywhereAndReportsFailures() async {
        let mock = moderationMock()
        let result = await GsecCommunityModeration.removeFromCommunity("@eva:geopot.eu", space: Self.space,
                                                                       children: [Self.announcements, Self.discussion, Self.group],
                                                                       reason: "Removed from the community", backend: mock)
        #expect(mock.kicks.map(\.roomID) == ["!a", "!d", "!s"]) // space last
        #expect(mock.kicks.allSatisfy { $0.reason == "Removed from the community" })
        #expect(result.failed.map(\.name) == ["Parents"])
        #expect(GsecCommunityMembersModel.message(for: result).contains("Parents"))
    }

    @Test func removeSkipsRoomsTheMemberIsNotIn() async {
        let mock = moderationMock()
        mock.memberships["!g"] = ["@eva:geopot.eu": "leave"]
        let result = await GsecCommunityModeration.removeFromCommunity("@eva:geopot.eu", space: Self.space, children: [Self.group], backend: mock)
        #expect(result.isComplete)
        #expect(mock.kicks.map(\.roomID) == ["!s"])
    }

    @Test func powerRules() {
        let snapshot = GsecPowerSnapshot(ownUserID: "@me", users: ["@me": 100, "@peer": 100, "@mod": 50], kick: 50)
        #expect(snapshot.canKick("@mod"))
        #expect(!snapshot.canKick("@peer"))
        #expect(!snapshot.canKick("@me"))
        #expect(snapshot.canSetLevel(100, for: "@mod"))
        #expect(!snapshot.canSetLevel(0, for: "@peer"))
        #expect(snapshot.canSetLevel(0, for: "@me"))
        let moderator = GsecPowerSnapshot(ownUserID: "@mod", users: ["@mod": 50], kick: 50)
        #expect(!moderator.canSetLevel(100, for: "@x"))
        #expect(moderator.canKick("@x"))
    }

    @Test func createViewModelUploadsIconAndReportsPartialFailure() async {
        let mock = freshMock()
        let model = GsecCommunityCreateViewModel(backend: mock, ownUserID: mock.ownUserID)
        #expect(!model.canCreate)
        model.name = "Fire Brigade"
        model.iconData = Data([0x89, 0x50, 0x4E, 0x47, 0, 0])
        var opened: String?
        model.onCreated = { opened = $0.spaceID }
        mock.failRoomCreation = true
        await model.create()
        #expect(mock.uploads == 1)
        #expect(model.errorMessage == communitiesTr("community_create_failed_announcements"))
        model.acknowledgeError()
        #expect(opened?.hasPrefix("!space") == true)
        #expect(GsecCommunityCreateViewModel.mimeType(of: Data([0xFF, 0xD8, 0xFF])) == "image/jpeg")
    }
}
