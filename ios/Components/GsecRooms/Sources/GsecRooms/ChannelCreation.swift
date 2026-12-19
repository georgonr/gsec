// GSEC (L2-A): creating a channel = channel room + discussion room + the two linking state events.
import Foundation

/// Room creation on top of the Matrix SDK (implemented in the app).
@MainActor
public protocol GsecChannelCreator: AnyObject {
    var ownUserID: String { get }
    /// Creates the room and returns its ID.
    func createRoom(_ spec: GsecRoomCreationSpec) async -> String?
    func sendState(roomID: String, eventType: String, contentJSON: String) async -> Bool
}

public enum GsecChannelCreationError: Error, Equatable {
    case invalid([GsecChannelValidationError])
    case channelRoomFailed
    case discussionRoomFailed
    case linkingFailed
}

public struct GsecCreatedChannel: Equatable, Sendable {
    public var channelRoomID: String
    public var discussionRoomID: String
    public var link: String?
}

public enum GsecChannelCreationFlow {
    /// 1. channel room, 2. discussion room restricted to channel members, 3. `eu.geopot.gsec.channel` in the channel,
    /// 4. `eu.geopot.gsec.channel_discussion` in the discussion room, 5. remembered in the registry.
    @MainActor
    public static func create(_ request: GsecChannelCreationRequest, creator: GsecChannelCreator,
                              registry: GsecRoomsRegistry? = nil) async -> Result<GsecCreatedChannel, GsecChannelCreationError> {
        let errors = GsecChannelSpecs.validate(request)
        guard errors.isEmpty else { return .failure(.invalid(errors)) }

        guard let channelID = await creator.createRoom(GsecChannelSpecs.channelRoom(request)) else {
            return .failure(.channelRoomFailed)
        }
        guard let discussionID = await creator.createRoom(GsecChannelSpecs.discussionRoom(request, channelRoomID: channelID)) else {
            return .failure(.discussionRoomFailed)
        }
        let via = [request.serverName]
        let channelState = GsecChannelState(discussionRoomID: discussionID, via: via)
        let discussionState = GsecChannelDiscussionState(channelRoomID: channelID, via: via)
        let linked1 = await creator.sendState(roomID: channelID, eventType: GsecRoomsEventType.channel, contentJSON: channelState.json)
        let linked2 = await creator.sendState(roomID: discussionID, eventType: GsecRoomsEventType.channelDiscussion,
                                              contentJSON: discussionState.json)
        guard linked1, linked2 else { return .failure(.linkingFailed) }

        (registry ?? .shared).markChannel(channelID, state: channelState)
        (registry ?? .shared).markDiscussion(discussionID, channelRoomID: channelID)
        let alias = request.normalizedAlias.map { "#\($0):\(request.serverName)" }
        return .success(GsecCreatedChannel(channelRoomID: channelID, discussionRoomID: discussionID,
                                           link: GsecChannelSpecs.inviteLink(roomID: channelID, canonicalAlias: alias,
                                                                             serverName: request.serverName)))
    }
}

@MainActor
public final class GsecChannelCreateViewModel: ObservableObject {
    @Published public var name = "" {
        didSet {
            if !aliasEdited { aliasLocalPart = GsecChannelSpecs.suggestedAlias(for: name) }
        }
    }
    @Published public var topic = ""
    @Published public var access: GsecChannelAccess = .publicLink
    @Published public var aliasLocalPart = ""
    @Published public private(set) var isCreating = false
    @Published public var errorMessage: String?
    @Published public private(set) var created: GsecCreatedChannel?
    /// GSEC (R-2701): creating a channel of this community (a private channel is restricted to the space).
    public var communitySpaceID: String?

    private var aliasEdited = false
    private weak var creator: GsecChannelCreator?
    private let ownUserID: String
    /// Called with the channel room ID after a successful creation.
    public var onCreated: ((GsecCreatedChannel) -> Void)?

    public init(creator: GsecChannelCreator?, ownUserID: String) {
        self.creator = creator
        self.ownUserID = ownUserID
    }

    public func aliasEditedByUser(_ value: String) {
        aliasEdited = true
        aliasLocalPart = value
    }

    public var request: GsecChannelCreationRequest {
        GsecChannelCreationRequest(name: name, topic: topic, access: access,
                                   aliasLocalPart: access == .publicLink ? aliasLocalPart : "",
                                   creatorUserID: ownUserID, communitySpaceID: communitySpaceID)
    }

    public var validationErrors: [GsecChannelValidationError] { GsecChannelSpecs.validate(request) }

    public var canCreate: Bool { !isCreating && validationErrors.isEmpty }

    /// The link shown before creating (by address, or a note that it is generated when there's no address).
    public var linkPreview: String {
        let request = request
        if let alias = request.normalizedAlias, GsecChannelSpecs.isValidAliasLocalPart(alias) {
            return GsecChannelSpecs.inviteLink(roomID: "!", canonicalAlias: "#\(alias):\(request.serverName)",
                                               serverName: request.serverName) ?? ""
        }
        return roomsTr("channel_create_link_by_id")
    }

    public func create() async {
        guard canCreate, let creator else { return }
        isCreating = true
        defer { isCreating = false }
        switch await GsecChannelCreationFlow.create(request, creator: creator) {
        case .success(let channel):
            created = channel
            onCreated?(channel)
        case .failure(let error):
            errorMessage = switch error {
            case .invalid: roomsTr("channel_create_invalid")
            case .channelRoomFailed: roomsTr("channel_create_failed_alias")
            case .discussionRoomFailed, .linkingFailed: roomsTr("channel_create_failed_link")
            }
        }
    }
}
