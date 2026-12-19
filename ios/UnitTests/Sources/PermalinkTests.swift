//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import MatrixRustSDK
import Testing

/// Just for API sanity checking, they're already properly tested in the SDK/Ruma
struct PermalinkTests {
    @Test
    func userIdentifierPermalink() throws {
        let invalidUserId = "This1sN0tV4lid!@#$%^&*()"
        #expect(throws: (any Error).self) { try matrixToUserPermalink(userId: invalidUserId) }
        
        let validUserId = "@abcdefghijklmnopqrstuvwxyz1234567890._-=/:matrix.org"
        #expect(try matrixToUserPermalink(userId: validUserId) == "https://matrix.to/#/@abcdefghijklmnopqrstuvwxyz1234567890._-=%2F:matrix.org")
    }
    
    @Test
    func permalinkDetection() {
        var url: URL = "https://www.matrix.org"
        #expect(parseMatrixEntityFrom(uri: url.absoluteString) == nil)
        
        url = "https://matrix.to/#/@bob:matrix.org?via=matrix.org"
        #expect(parseMatrixEntityFrom(uri: url.absoluteString) ==
            MatrixEntity(id: .user(id: "@bob:matrix.org"),
                         via: ["matrix.org"]))
        
        url = "https://matrix.to/#/!roomidentifier:matrix.org?via=matrix.org"
        #expect(parseMatrixEntityFrom(uri: url.absoluteString) ==
            MatrixEntity(id: .room(id: "!roomidentifier:matrix.org"),
                         via: ["matrix.org"]))
        
        url = "https://matrix.to/#/%23roomalias:matrix.org?via=matrix.org"
        #expect(parseMatrixEntityFrom(uri: url.absoluteString) ==
            MatrixEntity(id: .roomAlias(alias: "#roomalias:matrix.org"),
                         via: ["matrix.org"]))
        
        url = "https://matrix.to/#/!roomidentifier:matrix.org/$eventidentifier?via=matrix.org"
        #expect(parseMatrixEntityFrom(uri: url.absoluteString) ==
            MatrixEntity(id: .eventOnRoomId(roomId: "!roomidentifier:matrix.org", eventId: "$eventidentifier"),
                         via: ["matrix.org"]))
        
        url = "https://matrix.to/#/#roomalias:matrix.org/$eventidentifier?via=matrix.org"
        #expect(parseMatrixEntityFrom(uri: url.absoluteString) ==
            MatrixEntity(id: .eventOnRoomAlias(alias: "#roomalias:matrix.org", eventId: "$eventidentifier"),
                         via: ["matrix.org"]))
    }
    
    // MARK: - GSEC (D111): gsec links
    
    @Test
    func gsecPermalinksAreBuiltForGsecPro() {
        #expect(GsecPermalinks.userURL("@alice:geopot.eu")?.absoluteString == "https://geopot.eu/u/@alice:geopot.eu")
        #expect(GsecPermalinks.roomAliasURL("#general:geopot.eu")?.absoluteString == "https://geopot.eu/r/%23general:geopot.eu")
        #expect(GsecPermalinks.userURL("This1sN0tV4lid!@#$%^&*()") == nil)
    }
    
    @Test
    func sdkPermalinksAreConvertedToGsecPro() throws {
        let roomPermalink = try matrixToRoomAliasPermalink(roomAlias: "#general:geopot.eu")
        #expect(GsecPermalinks.gsecURL(convertingSDKPermalink: roomPermalink)?.absoluteString == "https://geopot.eu/r/%23general:geopot.eu")
        
        let userPermalink = try matrixToUserPermalink(userId: "@alice:geopot.eu")
        #expect(GsecPermalinks.gsecURL(convertingSDKPermalink: userPermalink)?.absoluteString == "https://geopot.eu/u/@alice:geopot.eu")
    }
    
    @Test
    func gsecPermalinkDetection() {
        #expect(GsecPermalinks.matrixEntity(from: "https://geopot.eu/u/@bob:geopot.eu") == MatrixEntity(id: .user(id: "@bob:geopot.eu"), via: []))
        #expect(GsecPermalinks.matrixEntity(from: "https://geopot.eu/r/!room:geopot.eu/$event?via=geopot.eu")
            == MatrixEntity(id: .eventOnRoomId(roomId: "!room:geopot.eu", eventId: "$event"), via: ["geopot.eu"]))
        #expect(GsecPermalinks.matrixEntity(from: "https://geopot.eu/r/#room:geopot.eu")
            == MatrixEntity(id: .roomAlias(alias: "#room:geopot.eu"), via: []))
        // Old links keep working through the SDK parser.
        #expect(GsecPermalinks.matrixEntity(from: "matrix:u/bob:geopot.eu") == MatrixEntity(id: .user(id: "@bob:geopot.eu"), via: []))
        #expect(GsecPermalinks.matrixEntity(from: "https://geopot.eu/support") == nil)
    }
}
