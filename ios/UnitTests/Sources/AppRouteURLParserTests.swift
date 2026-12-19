//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

@MainActor
struct AppRouteURLParserTests {
    var appSettings: AppSettings
    var appRouteURLParser: AppRouteURLParser
    
    init() {
        appSettings = AppSettings.volatile()
        appRouteURLParser = AppRouteURLParser(appSettings: appSettings)
    }
    
    @Test
    func oAuthCallbackRoute() {
        // Given an OAuth callback for this app.
        let callbackURL = appSettings.oAuthRedirectURL.appending(queryItems: [URLQueryItem(name: "state", value: "12345"),
                                                                              URLQueryItem(name: "code", value: "67890")])
        
        // When parsing that route.
        let route = appRouteURLParser.route(from: callbackURL)
        
        // Then it should be considered a valid OAuth callback.
        #expect(route == .oAuthCallback(url: callbackURL))
    }
    
    @Test
    func oAuthCallbackAppVariantRoute() {
        // Given an OAuth callback for a different app variant.
        let callbackURL = appSettings.oAuthRedirectURL
            .deletingLastPathComponent()
            .appending(component: "io.element.elementz")
            .appending(queryItems: [URLQueryItem(name: "state", value: "12345"),
                                    URLQueryItem(name: "code", value: "67890")])
        
        // When parsing that route in this app.
        let route = appRouteURLParser.route(from: callbackURL)
        
        // Then the route shouldn't be considered valid and should be ignored.
        #expect(route == nil)
    }
    
    @Test
    func matrixUserURL() throws {
        let userID = "@test:matrix.org"
        let url = try #require(URL(string: "https://matrix.to/#/\(userID)"))
        
        let route = appRouteURLParser.route(from: url)
        
        #expect(route == .userProfile(userID: userID))
    }
    
    @Test
    func matrixRoomIdentifierURL() throws {
        let id = "!abcdefghijklmnopqrstuvwxyz1234567890:matrix.org"
        let url = try #require(URL(string: "https://matrix.to/#/\(id)"))
        
        let route = appRouteURLParser.route(from: url)
        
        #expect(route == .room(roomID: id, via: []))
    }
    
    @Test
    func webRoomIDURL() throws {
        let id = "!abcdefghijklmnopqrstuvwxyz1234567890:matrix.org"
        let url = try #require(URL(string: "https://app.element.io/#/room/\(id)"))
        
        let route = appRouteURLParser.route(from: url)
        
        #expect(route == .room(roomID: id, via: []))
    }
    
    @Test
    func webUserIDURL() throws {
        let id = "@alice:matrix.org"
        let url = try #require(URL(string: "https://develop.element.io/#/user/\(id)"))
        
        let route = appRouteURLParser.route(from: url)
        
        #expect(route == .userProfile(userID: id))
    }
    
    // MARK: - GSEC (D111): gsec links
    
    @Test
    func gsecUserURL() throws {
        let url = try #require(URL(string: "https://geopot.eu/u/@alice:geopot.eu"))
        #expect(appRouteURLParser.route(from: url) == .userProfile(userID: "@alice:geopot.eu"))
    }
    
    @Test
    func gsecRoomAliasURL() throws {
        let url = try #require(URL(string: "https://geopot.eu/r/%23general:geopot.eu"))
        #expect(appRouteURLParser.route(from: url) == .roomAlias("#general:geopot.eu"))
    }
    
    @Test
    func gsecRoomAliasFragmentFormURL() throws {
        let url = try #require(URL(string: "https://www.geopot.eu/r/#general:geopot.eu"))
        #expect(appRouteURLParser.route(from: url) == .roomAlias("#general:geopot.eu"))
    }
    
    @Test
    func gsecRoomIDURL() throws {
        let url = try #require(URL(string: "https://geopot.eu/r/!AbCd:geopot.eu?via=geopot.eu"))
        #expect(appRouteURLParser.route(from: url) == .room(roomID: "!AbCd:geopot.eu", via: ["geopot.eu"]))
    }
    
    @Test
    func gsecEventURL() throws {
        let url = try #require(URL(string: "https://geopot.eu/r/!AbCd:geopot.eu/$evtId?via=geopot.eu"))
        #expect(appRouteURLParser.route(from: url) == .event(eventID: "$evtId", roomID: "!AbCd:geopot.eu", via: ["geopot.eu"]))
    }
    
    @Test
    func gsecWebClientRoomURL() throws {
        let url = try #require(URL(string: "https://app.geopot.eu/#/room/!AbCd:geopot.eu"))
        #expect(appRouteURLParser.route(from: url) == .room(roomID: "!AbCd:geopot.eu", via: []))
    }
    
    @Test
    func gsecOtherPagesAreNotRoutes() throws {
        let url = try #require(URL(string: "https://geopot.eu/support"))
        #expect(appRouteURLParser.route(from: url) == nil)
    }
}
