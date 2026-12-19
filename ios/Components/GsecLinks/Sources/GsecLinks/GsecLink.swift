//
// GSEC (D111): gsec links.
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// A Matrix entity a link points to, independent of the link format (geopot.eu, old permalinks, matrix: …).
public struct GsecLink: Hashable, Sendable {
    public enum Identifier: Hashable, Sendable {
        /// `@alice:geopot.eu`
        case user(String)
        /// `!AbCd:geopot.eu` (room version 12 room IDs have no server part, `!AbCd`)
        case room(String)
        /// `#general:geopot.eu`
        case roomAlias(String)
        /// `!AbCd:geopot.eu` + `$evtId`
        case eventOnRoomID(roomID: String, eventID: String)
        /// `#general:geopot.eu` + `$evtId`
        case eventOnRoomAlias(alias: String, eventID: String)
    }

    public var id: Identifier
    /// Servers to join / look up a room through (`via` parameters).
    public var via: [String]
    /// GSEC (R-2701): a community link (`/c/…`): the room is expected to be a space and opens as a community preview.
    /// `/r/` links to a space open the same preview (the room type decides, not the link), so this is only a hint.
    public var isCommunity: Bool

    public init(id: Identifier, via: [String] = [], isCommunity: Bool = false) {
        self.id = id
        self.via = via
        self.isCommunity = isCommunity
    }

    public static func user(_ userID: String) -> GsecLink {
        .init(id: .user(userID))
    }

    public static func roomAlias(_ alias: String) -> GsecLink {
        .init(id: .roomAlias(alias))
    }

    public static func room(_ roomID: String, via: [String] = []) -> GsecLink {
        .init(id: .room(roomID), via: via)
    }

    public static func event(_ eventID: String, inRoom roomID: String, via: [String] = []) -> GsecLink {
        .init(id: .eventOnRoomID(roomID: roomID, eventID: eventID), via: via)
    }

    public static func event(_ eventID: String, inRoomAlias alias: String) -> GsecLink {
        .init(id: .eventOnRoomAlias(alias: alias, eventID: eventID))
    }

    /// GSEC (R-2701): a community (space) by room ID or alias.
    public static func community(_ spaceIDOrAlias: String, via: [String] = []) -> GsecLink {
        .init(id: spaceIDOrAlias.hasPrefix("#") ? .roomAlias(spaceIDOrAlias) : .room(spaceIDOrAlias), via: via, isCommunity: true)
    }

    /// Whether every identifier has the right sigil (and a server part where Matrix requires one).
    public var isValid: Bool {
        switch id {
        case .user(let userID):
            GsecLinkIdentifiers.isUserID(userID)
        case .room(let roomID):
            GsecLinkIdentifiers.isRoomID(roomID)
        case .roomAlias(let alias):
            GsecLinkIdentifiers.isRoomAlias(alias)
        case .eventOnRoomID(let roomID, let eventID):
            GsecLinkIdentifiers.isRoomID(roomID) && GsecLinkIdentifiers.isEventID(eventID)
        case .eventOnRoomAlias(let alias, let eventID):
            GsecLinkIdentifiers.isRoomAlias(alias) && GsecLinkIdentifiers.isEventID(eventID)
        }
    }
}

/// Sigil / shape checks, deliberately as lenient as the Matrix spec allows (historical user IDs, v12 room IDs).
enum GsecLinkIdentifiers {
    static func isUserID(_ value: String) -> Bool {
        hasSigil("@", value, requiresServer: true)
    }

    static func isRoomID(_ value: String) -> Bool {
        hasSigil("!", value, requiresServer: false)
    }

    static func isRoomAlias(_ value: String) -> Bool {
        hasSigil("#", value, requiresServer: true)
    }

    static func isEventID(_ value: String) -> Bool {
        hasSigil("$", value, requiresServer: false)
    }

    private static func hasSigil(_ sigil: Character, _ value: String, requiresServer: Bool) -> Bool {
        guard value.first == sigil, value.count > 1, value.count <= 255 else { return false }
        guard !value.contains(where: { $0.isWhitespace || $0.isNewline }) else { return false } // "/" is allowed (historical user IDs, v3 base64 event IDs)
        guard requiresServer else { return true }
        guard let colon = value.firstIndex(of: ":") else { return false }
        let localpart = value[value.index(after: value.startIndex)..<colon]
        let server = value[value.index(after: colon)...]
        return !localpart.isEmpty && !server.isEmpty
    }
}
