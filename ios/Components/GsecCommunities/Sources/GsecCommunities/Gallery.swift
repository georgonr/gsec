// GSEC (R-2701): simulator gallery — every new screen with mock data (no network), and the in-memory backend used by
// the gallery, previews and tests.
import Foundation
import GsecRooms
import SwiftUI

public enum GsecCommunitiesGallery {
    /// Kept alive: the view models hold their backend weakly.
    @MainActor private static let sharedMock = GsecCommunitiesMock()

    @MainActor
    public static var screens: [(id: String, title: String, view: AnyView)] {
        let mock = sharedMock
        return [
            ("communities-create", communitiesTr("community_create_title"), AnyView(GsecCommunityCreateView(model: GsecCommunityCreateViewModel(backend: mock, ownUserID: mock.ownUserID)) { })),
            ("communities-screen", communitiesTr("gallery_community_screen"), AnyView(mock.communityScreen())),
            ("communities-list", communitiesTr("gallery_communities_list"), AnyView(ScrollView { GsecCommunitiesListView(model: mock.listModel()) })),
            ("communities-members", communitiesTr("community_members_manage"), AnyView(GsecCommunityMembersView(model: mock.membersModel()) { })),
            ("communities-new-group", communitiesTr("community_group_title"), AnyView(GsecCommunityGroupCreateView(model: GsecCommunityGroupCreateViewModel(backend: mock, spaceID: "!space:geopot.eu")) { })),
            ("communities-welcome-settings", communitiesTr("welcome_title"), AnyView(GsecWelcomeSettingsView(model: mock.welcomeModel()) { })),
            ("communities-welcome-card", communitiesTr("gallery_welcome_card"), AnyView(mock.welcomeCard())),
            ("communities-forwarded", communitiesTr("gallery_forwarded"), AnyView(mock.forwarded()))
        ]
    }
}

/// In-memory Matrix stand-in.
@MainActor
public final class GsecCommunitiesMock: GsecCommunityBackend, GsecCommunityModerationBackend, GsecWelcomeBackend {
    public let ownUserID = "@jana:geopot.eu"
    public let registry = GsecCommunitiesRegistry(defaults: UserDefaults(suiteName: "gsec.communities.gallery") ?? .standard)
    public let roomsRegistry = GsecRoomsRegistry(defaults: UserDefaults(suiteName: "gsec.communities.gallery.rooms") ?? .standard)

    public private(set) var createdSpaces: [GsecSpaceCreationSpec] = []
    public private(set) var createdRooms: [GsecRoomCreationSpec] = []
    /// Every state event sent: (room, type, state key, content).
    public private(set) var sentStates: [(roomID: String, type: String, stateKey: String, json: String)] = []
    public private(set) var kicks: [(userID: String, roomID: String, reason: String)] = []
    public private(set) var levelChanges: [(userID: String, level: Int, roomID: String)] = []
    public private(set) var welcomeEvents: [String] = []
    public private(set) var uploads = 0

    public var failSpace = false
    public var failRoomCreation = false
    public var deniedStateRooms: Set<String> = []
    public var joinRules: [String: String] = [:]
    public var snapshots: [String: GsecPowerSnapshot] = [:]
    public var memberships: [String: [String: String]] = [:]
    private var counter = 0

    public init() { }

    // MARK: GsecCommunityBackend

    public func createSpace(_ spec: GsecSpaceCreationSpec) async -> String? {
        guard !failSpace else { return nil }
        createdSpaces.append(spec)
        counter += 1
        return "!space\(counter):geopot.eu"
    }

    public func createRoom(_ spec: GsecRoomCreationSpec) async -> String? {
        guard !failRoomCreation else { return nil }
        createdRooms.append(spec)
        counter += 1
        return "!room\(counter):geopot.eu"
    }

    public func sendState(roomID: String, eventType: String, contentJSON: String) async -> Bool {
        await sendState(roomID: roomID, eventType: eventType, stateKey: "", contentJSON: contentJSON)
    }

    public func sendState(roomID: String, eventType: String, stateKey: String, contentJSON: String) async -> Bool {
        guard !deniedStateRooms.contains(roomID) else { return false }
        sentStates.append((roomID, eventType, stateKey, contentJSON))
        return true
    }

    public func canSendState(roomID: String, eventType: String) async -> Bool { !deniedStateRooms.contains(roomID) }

    public func joinRule(of roomID: String) async -> String? { joinRules[roomID] }

    public func uploadImage(_ data: Data, mimeType: String) async -> String? {
        uploads += 1
        return "mxc://geopot.eu/icon\(uploads)"
    }

    // MARK: GsecCommunityModerationBackend

    public func powerSnapshot(roomID: String) async -> GsecPowerSnapshot? { snapshots[roomID] }

    public func membership(of userID: String, in roomID: String) async -> String? { memberships[roomID]?[userID] }

    public func kick(_ userID: String, from roomID: String, reason: String) async -> Bool {
        kicks.append((userID, roomID, reason))
        memberships[roomID]?[userID] = "leave"
        return true
    }

    public func setPowerLevel(_ level: Int, for userID: String, in roomID: String) async -> Bool {
        levelChanges.append((userID, level, roomID))
        snapshots[roomID]?.users[userID] = level
        return true
    }

    // MARK: GsecWelcomeBackend

    public func sendWelcomeEvent(contentJSON: String) async -> String? {
        welcomeEvents.append(contentJSON)
        return "$welcome\(welcomeEvents.count)"
    }

    public func sendWelcomeState(contentJSON: String) async -> Bool {
        await sendState(roomID: "!room:geopot.eu", eventType: GsecWelcomeEventType.welcome, stateKey: "", contentJSON: contentJSON)
    }

    // MARK: Gallery screens

    static let children = [
        GsecCommunityChild(id: "!ann", name: "Announcements", memberCount: 128, joinRule: .restricted, membership: .joined, isChannel: true),
        GsecCommunityChild(id: "!g1", name: "Parents 3B", memberCount: 24, joinRule: .restricted, membership: .joined),
        GsecCommunityChild(id: "!g2", name: "Football club", memberCount: 12, joinRule: .restricted, membership: .none),
        GsecCommunityChild(id: "!g3", name: "School board", memberCount: 7, joinRule: .knock, membership: .none),
        GsecCommunityChild(id: "!g4", name: "School canteen", memberCount: 3, joinRule: .knock, membership: .knocked, isChannel: true)
    ]

    func communityScreen() -> some View {
        let layout = GsecCommunityLayout(children: Self.children, announcementsRoomID: "!ann")
        return ScrollView {
            VStack(spacing: 0) {
                if let announcements = layout.announcements {
                    GsecCommunitySectionHeader(.announcements)
                    GsecCommunityChildRow(child: announcements) { _ in }.padding(.horizontal, 16)
                }
                GsecCommunitySectionHeader(.joined)
                ForEach(layout.joined) { GsecCommunityChildRow(child: $0) { _ in }.padding(.horizontal, 16).padding(.vertical, 6) }
                GsecCommunitySectionHeader(.others)
                ForEach(layout.others) { GsecCommunityChildRow(child: $0) { _ in }.padding(.horizontal, 16).padding(.vertical, 6) }
            }
        }
    }

    func listModel() -> GsecCommunitiesListModel {
        let model = GsecCommunitiesListModel()
        model.update([GsecCommunityListItem(id: "!s1", name: "Main Street School", unreadCount: 5),
                      GsecCommunityListItem(id: "!s2", name: "Long Street 12 residents", unreadCount: 0),
                      GsecCommunityListItem(id: "!s3", name: "Fire brigade", unreadCount: 2, hasMentions: true)])
        model.create = { }
        return model
    }

    func membersModel() -> GsecCommunityMembersModel {
        let model = GsecCommunityMembersModel(space: GsecCommunityRoomRef(id: "!space", name: "Main Street School"),
                                              members: [GsecCommunityMember(userID: ownUserID, displayName: "Jana", powerLevel: 100, isSelf: true),
                                                        GsecCommunityMember(userID: "@peter:geopot.eu", displayName: "Peter", powerLevel: 100, isSelf: false),
                                                        GsecCommunityMember(userID: "@eva:geopot.eu", displayName: "Eva", powerLevel: 0, isSelf: false),
                                                        GsecCommunityMember(userID: "@milan:geopot.eu", displayName: nil, powerLevel: 0, isSelf: false)],
                                              canManage: true)
        model.backend = self
        return model
    }

    func welcomeModel() -> GsecWelcomeSettingsModel {
        let model = GsecWelcomeSettingsModel(text: "Welcome to the Main Street School community! You can find the rules in Announcements.",
                                             state: GsecWelcomeState(enabled: true, eventID: "$w"), isCommunity: true)
        model.backend = self
        return model
    }

    func welcomeCard() -> some View {
        VStack {
            GsecWelcomeCard(body: "Welcome to the Main Street School community! You can find the rules in Announcements.") { }
            Spacer()
        }
    }

    func forwarded() -> some View {
        VStack(alignment: .leading, spacing: 4) {
            GsecForwardedFromLabel(channelName: "Town hall") { }
            Text(verbatim: "Water will be off on Main Street tomorrow from 8:00 to 12:00.")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.12)))
        .padding()
    }
}
