//
// GSEC (D111): gsec links — builder and parser tests (every row of the D111 spec table and every accepted form).
//

import Foundation
@testable import GsecLinks
import Testing

struct GsecLinksBuilderTests {
    // MARK: Spec table

    @Test
    func userLink() {
        #expect(GsecLinks.userPermalink("@alice:geopot.eu") == "https://geopot.eu/u/@alice:geopot.eu")
    }

    @Test
    func roomAliasLinkEncodesHash() {
        #expect(GsecLinks.roomAliasPermalink("#general:geopot.eu") == "https://geopot.eu/r/%23general:geopot.eu")
        #expect(GsecLinks.roomAliasPermalink("#general:geopot.eu")?.contains("#") == false)
    }

    @Test
    func roomIDLinkWithVia() {
        #expect(GsecLinks.roomPermalink("!AbCd:geopot.eu", via: ["geopot.eu"]) == "https://geopot.eu/r/!AbCd:geopot.eu?via=geopot.eu")
    }

    @Test
    func roomIDLinkWithoutVia() {
        #expect(GsecLinks.roomPermalink("!AbCd:geopot.eu") == "https://geopot.eu/r/!AbCd:geopot.eu")
    }

    @Test
    func roomIDLinkWithSeveralVias() {
        #expect(GsecLinks.roomPermalink("!AbCd:geopot.eu", via: ["geopot.eu", "matrix.org", "example.com:8448"])
            == "https://geopot.eu/r/!AbCd:geopot.eu?via=geopot.eu&via=matrix.org&via=example.com:8448")
    }

    @Test
    func eventInRoomIDLink() {
        #expect(GsecLinks.eventPermalink("$evtId", roomID: "!AbCd:geopot.eu", via: ["geopot.eu"])
            == "https://geopot.eu/r/!AbCd:geopot.eu/$evtId?via=geopot.eu")
    }

    @Test
    func eventInRoomAliasLink() {
        #expect(GsecLinks.eventPermalink("$evtId", roomAlias: "#general:geopot.eu") == "https://geopot.eu/r/%23general:geopot.eu/$evtId")
    }

    @Test
    func viaIsOnlyForRoomIDLinks() {
        #expect(GsecLinks.permalink(for: .init(id: .roomAlias("#general:geopot.eu"), via: ["geopot.eu"])) == "https://geopot.eu/r/%23general:geopot.eu")
        #expect(GsecLinks.permalink(for: .init(id: .user("@alice:geopot.eu"), via: ["geopot.eu"])) == "https://geopot.eu/u/@alice:geopot.eu")
        #expect(GsecLinks.permalink(for: .init(id: .eventOnRoomAlias(alias: "#g:geopot.eu", eventID: "$e"), via: ["geopot.eu"]))
            == "https://geopot.eu/r/%23g:geopot.eu/$e")
    }

    // MARK: Encoding

    @Test
    func segmentEncodingIsEncodeURIComponentKeepingSigils() {
        #expect(GsecLinks.encodeSegment("@a:b") == "@a:b")
        #expect(GsecLinks.encodeSegment("!x:y") == "!x:y")
        #expect(GsecLinks.encodeSegment("$e") == "$e")
        #expect(GsecLinks.encodeSegment("#r:s") == "%23r:s")
        #expect(GsecLinks.encodeSegment("a/b") == "a%2Fb")
        #expect(GsecLinks.encodeSegment("a?b&c=d") == "a%3Fb%26c%3Dd")
        #expect(GsecLinks.encodeSegment("a b+c%") == "a%20b%2Bc%25")
        #expect(GsecLinks.encodeSegment("-_.!~*'()") == "-_.!~*'()")
        #expect(GsecLinks.encodeSegment("ü") == "%C3%BC")
    }

    @Test
    func historicalUserIDWithSlashStaysOneSegment() throws {
        let userID = "@abc.def_-=/x:geopot.eu"
        let link = try #require(GsecLinks.userPermalink(userID))
        #expect(link == "https://geopot.eu/u/@abc.def_-%3D%2Fx:geopot.eu")
        #expect(GsecLinks.parse(link) == .user(userID))
    }

    @Test
    func eventIDWithSlashAndPlusIsEncoded() throws {
        let link = try #require(GsecLinks.eventPermalink("$a/b+c", roomID: "!r:geopot.eu"))
        #expect(link == "https://geopot.eu/r/!r:geopot.eu/$a%2Fb%2Bc")
        #expect(GsecLinks.parse(link) == .event("$a/b+c", inRoom: "!r:geopot.eu"))
    }

    @Test
    func roomVersion12RoomIDWithoutServer() {
        #expect(GsecLinks.roomPermalink("!AbCdEf", via: ["geopot.eu"]) == "https://geopot.eu/r/!AbCdEf?via=geopot.eu")
    }

    @Test
    func everyBuiltLinkIsAValidURL() {
        let links: [GsecLink] = [.user("@alice:geopot.eu"), .roomAlias("#general:geopot.eu"), .room("!AbCd:geopot.eu", via: ["geopot.eu"]),
                                 .event("$evtId", inRoom: "!AbCd:geopot.eu", via: ["geopot.eu"]), .event("$evtId", inRoomAlias: "#general:geopot.eu")]
        for link in links {
            let url = GsecLinks.permalinkURL(for: link)
            #expect(url?.host == "geopot.eu")
            #expect(url?.fragment == nil)
            #expect(url?.absoluteString.hasPrefix("https://geopot.eu/") == true)
        }
    }

    // MARK: Invalid input

    @Test
    func malformedIdentifiersBuildNothing() {
        #expect(GsecLinks.userPermalink("alice") == nil)
        #expect(GsecLinks.userPermalink("@alice") == nil)
        #expect(GsecLinks.userPermalink("This1sN0tV4lid!@#$%^&*()") == nil)
        #expect(GsecLinks.userPermalink("") == nil)
        #expect(GsecLinks.roomAliasPermalink("general:geopot.eu") == nil)
        #expect(GsecLinks.roomAliasPermalink("#general") == nil)
        #expect(GsecLinks.roomPermalink("AbCd:geopot.eu") == nil)
        #expect(GsecLinks.eventPermalink("evt", roomID: "!AbCd:geopot.eu") == nil)
        #expect(GsecLinks.userPermalink("@al ice:geopot.eu") == nil)
    }
}

struct GsecLinksParserTests {
    // MARK: Generated form (spec table)

    @Test
    func parsesGeneratedForms() {
        #expect(GsecLinks.parse("https://geopot.eu/u/@alice:geopot.eu") == .user("@alice:geopot.eu"))
        #expect(GsecLinks.parse("https://geopot.eu/r/%23general:geopot.eu") == .roomAlias("#general:geopot.eu"))
        #expect(GsecLinks.parse("https://geopot.eu/r/!AbCd:geopot.eu?via=geopot.eu") == .room("!AbCd:geopot.eu", via: ["geopot.eu"]))
        #expect(GsecLinks.parse("https://geopot.eu/r/!AbCd:geopot.eu/$evtId?via=geopot.eu") == .event("$evtId", inRoom: "!AbCd:geopot.eu", via: ["geopot.eu"]))
        #expect(GsecLinks.parse("https://geopot.eu/r/%23general:geopot.eu/$evtId") == .event("$evtId", inRoomAlias: "#general:geopot.eu"))
    }

    @Test
    func parsesSeveralVias() {
        #expect(GsecLinks.parse("https://geopot.eu/r/!AbCd:geopot.eu?via=geopot.eu&via=matrix.org")
            == .room("!AbCd:geopot.eu", via: ["geopot.eu", "matrix.org"]))
        #expect(GsecLinks.parse("https://geopot.eu/r/!AbCd:geopot.eu?foo=bar&via=a.org&via=")
            == .room("!AbCd:geopot.eu", via: ["a.org"]))
    }

    @Test
    func parsesTrailingSlashAndPercentEncodedSigils() {
        #expect(GsecLinks.parse("https://geopot.eu/u/@alice:geopot.eu/") == .user("@alice:geopot.eu"))
        #expect(GsecLinks.parse("https://geopot.eu/u/%40alice%3Ageopot.eu") == .user("@alice:geopot.eu"))
        #expect(GsecLinks.parse("https://geopot.eu/r/%21AbCd%3Ageopot.eu/%24evt") == .event("$evt", inRoom: "!AbCd:geopot.eu"))
    }

    // MARK: Fragment form

    @Test
    func parsesFragmentForm() {
        #expect(GsecLinks.parse("https://geopot.eu/r/#general:geopot.eu") == .roomAlias("#general:geopot.eu"))
        #expect(GsecLinks.parse("https://geopot.eu/r/#general:geopot.eu/$evt") == .event("$evt", inRoomAlias: "#general:geopot.eu"))
        #expect(GsecLinks.parse("https://geopot.eu/r#general:geopot.eu") == .roomAlias("#general:geopot.eu"))
    }

    @Test
    func fragmentFormFromURLObject() throws {
        let url = try #require(URL(string: "https://geopot.eu/r/#general:geopot.eu"))
        #expect(GsecLinks.parse(url.absoluteString) == .roomAlias("#general:geopot.eu"))
    }

    // MARK: Hosts

    @Test
    func parsesWWWHostAndUppercaseHostAndHTTP() {
        #expect(GsecLinks.parse("https://www.geopot.eu/u/@alice:geopot.eu") == .user("@alice:geopot.eu"))
        #expect(GsecLinks.parse("https://www.geopot.eu/r/#general:geopot.eu") == .roomAlias("#general:geopot.eu"))
        #expect(GsecLinks.parse("https://example.org/u/@alice:geopot.eu") == .user("@alice:geopot.eu"))
        #expect(GsecLinks.parse("http://geopot.eu/u/@alice:geopot.eu") == .user("@alice:geopot.eu"))
        #expect(GsecLinks.parseGsecLink("https://www.geopot.eu/r/%23general:geopot.eu") == .roomAlias("#general:geopot.eu"))
    }

    @Test
    func rejectsOtherHostsAndPaths() {
        #expect(GsecLinks.parse("https://evil.pro/u/@alice:geopot.eu") == nil)
        #expect(GsecLinks.parse("https://geopot.eu.evil.com/u/@alice:geopot.eu") == nil)
        #expect(GsecLinks.parse("https://geopot.eu/") == nil)
        #expect(GsecLinks.parse("https://geopot.eu/support") == nil)
        #expect(GsecLinks.parse("https://geopot.eu/u/") == nil)
        #expect(GsecLinks.parse("https://geopot.eu/u/alice") == nil)
        #expect(GsecLinks.parse("https://geopot.eu/u/@alice:geopot.eu/$evt") == nil)
        #expect(GsecLinks.parse("https://geopot.eu/r/general:geopot.eu") == nil)
        #expect(GsecLinks.parse("https://geopot.eu/r/!a:b/$e/extra") == nil)
        #expect(GsecLinks.parse("https://geopot.eu/x/@alice:geopot.eu") == nil)
        #expect(GsecLinks.parse("ftp://geopot.eu/u/@alice:geopot.eu") == nil)
        #expect(GsecLinks.parse("not a link") == nil)
        #expect(GsecLinks.parse("") == nil)
        #expect(GsecLinks.parseGsecLink("https://matrix.to/#/@alice:geopot.eu") == nil)
    }

    // MARK: matrix.to (old links keep opening)

    @Test
    func parsesMatrixToLinks() {
        #expect(GsecLinks.parse("https://matrix.to/#/@bob:matrix.org?via=matrix.org") == .init(id: .user("@bob:matrix.org"), via: ["matrix.org"]))
        #expect(GsecLinks.parse("https://matrix.to/#/!roomidentifier:matrix.org?via=matrix.org") == .room("!roomidentifier:matrix.org", via: ["matrix.org"]))
        #expect(GsecLinks.parse("https://matrix.to/#/%23roomalias:matrix.org") == .roomAlias("#roomalias:matrix.org"))
        #expect(GsecLinks.parse("https://matrix.to/#/#roomalias:matrix.org") == .roomAlias("#roomalias:matrix.org"))
        #expect(GsecLinks.parse("https://matrix.to/#/!roomidentifier:matrix.org/$eventidentifier?via=matrix.org")
            == .event("$eventidentifier", inRoom: "!roomidentifier:matrix.org", via: ["matrix.org"]))
        #expect(GsecLinks.parse("https://matrix.to/#/#roomalias:matrix.org/$eventidentifier")
            == .event("$eventidentifier", inRoomAlias: "#roomalias:matrix.org"))
        #expect(GsecLinks.parse("https://matrix.to/#/@abc_-=%2Fx:matrix.org") == .user("@abc_-=/x:matrix.org"))
    }

    @Test
    func rejectsInvalidMatrixToLinks() {
        #expect(GsecLinks.parse("https://matrix.to/#/someroom/someevent") == nil)
        #expect(GsecLinks.parse("https://matrix.to/") == nil)
        #expect(GsecLinks.parse("https://matrix.to/#/") == nil)
        #expect(GsecLinks.parse("https://matrix.to/#/@alice:x/$e") == nil)
        #expect(GsecLinks.parse("https://www.matrix.org") == nil)
    }

    // MARK: matrix: URIs (MSC2312)

    @Test
    func parsesMatrixURIs() {
        #expect(GsecLinks.parse("matrix:u/alice:geopot.eu") == .user("@alice:geopot.eu"))
        #expect(GsecLinks.parse("matrix:u/alice:geopot.eu?action=chat") == .user("@alice:geopot.eu"))
        #expect(GsecLinks.parse("matrix:r/general:geopot.eu") == .roomAlias("#general:geopot.eu"))
        #expect(GsecLinks.parse("matrix:roomid/AbCd:geopot.eu?via=geopot.eu&via=matrix.org")
            == .room("!AbCd:geopot.eu", via: ["geopot.eu", "matrix.org"]))
        #expect(GsecLinks.parse("matrix:roomid/hello:matrix.org/e/world?via=matrix.org")
            == .event("$world", inRoom: "!hello:matrix.org", via: ["matrix.org"]))
        #expect(GsecLinks.parse("matrix:r/general:geopot.eu/e/evt") == .event("$evt", inRoomAlias: "#general:geopot.eu"))
        #expect(GsecLinks.parse("matrix://geopot.eu/u/alice:geopot.eu") == .user("@alice:geopot.eu"))
        #expect(GsecLinks.parse("matrix:user/alice:geopot.eu") == .user("@alice:geopot.eu"))
    }

    @Test
    func rejectsInvalidMatrixURIs() {
        #expect(GsecLinks.parse("matrix:") == nil)
        #expect(GsecLinks.parse("matrix:x/alice:geopot.eu") == nil)
        #expect(GsecLinks.parse("matrix:u/alice") == nil)
        #expect(GsecLinks.parse("matrix:u/alice:geopot.eu/e/evt") == nil)
        #expect(GsecLinks.parse("matrix:roomid/a:b/x/evt") == nil)
    }

    // MARK: Element-style web client links

    @Test
    func parsesElementStyleLinks() {
        #expect(GsecLinks.parse("https://app.geopot.eu/#/room/!AbCd:geopot.eu") == .room("!AbCd:geopot.eu"))
        #expect(GsecLinks.parse("https://app.geopot.eu/#/room/#general:geopot.eu") == .roomAlias("#general:geopot.eu"))
        #expect(GsecLinks.parse("https://app.geopot.eu/#/room/%23general:geopot.eu/$evt") == .event("$evt", inRoomAlias: "#general:geopot.eu"))
        #expect(GsecLinks.parse("https://app.geopot.eu/#/room/!AbCd:geopot.eu/$evt?via=geopot.eu")
            == .event("$evt", inRoom: "!AbCd:geopot.eu", via: ["geopot.eu"]))
        #expect(GsecLinks.parse("https://app.geopot.eu/#/user/@alice:geopot.eu") == .user("@alice:geopot.eu"))
        #expect(GsecLinks.parse("https://app.element.io/#/room/!a:b", elementWebHosts: ["app.element.io"]) == .room("!a:b"))
    }

    @Test
    func elementStyleLinksNeedAConfiguredHost() {
        #expect(GsecLinks.parse("https://app.element.io/#/room/!a:b") == nil)
        #expect(GsecLinks.parse("https://app.geopot.eu/#/room/!a:b", elementWebHosts: []) == nil)
        #expect(GsecLinks.parse("https://app.geopot.eu/#/home") == nil)
        #expect(GsecLinks.parse("https://app.geopot.eu/terms.html") == nil)
    }

    // MARK: Round trips

    static let roundTripLinks: [GsecLink] = [
        .user("@alice:geopot.eu"),
        .user("@abc.def_-=/x:geopot.eu"),
        .roomAlias("#general:geopot.eu"),
        .roomAlias("#ü?&=:geopot.eu"),
        .room("!AbCd:geopot.eu", via: ["geopot.eu"]),
        .room("!AbCd:geopot.eu", via: ["geopot.eu", "matrix.org", "example.com:8448"]),
        .room("!AbCdEf"),
        .event("$evtId", inRoom: "!AbCd:geopot.eu", via: ["geopot.eu"]),
        .event("$evt/Id+=", inRoom: "!AbCd:geopot.eu"),
        .event("$evtId", inRoomAlias: "#general:geopot.eu")
    ]

    @Test(arguments: roundTripLinks)
    func gsecLinkRoundTrip(_ link: GsecLink) throws {
        let string = try #require(GsecLinks.permalink(for: link))
        #expect(GsecLinks.parse(string) == link)
        #expect(GsecLinks.parseGsecLink(string) == link)
        let url = try #require(URL(string: string))
        #expect(GsecLinks.parse(url.absoluteString) == link)
    }

    @Test(arguments: roundTripLinks)
    func matrixToConvertsToGsecAndBack(_ link: GsecLink) throws {
        // matrix.to built the way Ruma builds it (fragment, `%23` for aliases, via in the fragment query).
        var ids: [String]
        switch link.id {
        case .user(let id): ids = [id]
        case .room(let id): ids = [id]
        case .roomAlias(let id): ids = [id]
        case .eventOnRoomID(let room, let event): ids = [room, event]
        case .eventOnRoomAlias(let alias, let event): ids = [alias, event]
        }
        var matrixTo = "https://matrix.to/#/" + ids.map(GsecLinks.encodeSegment).joined(separator: "/")
        if !link.via.isEmpty {
            matrixTo += "?" + link.via.map { "via=\($0)" }.joined(separator: "&")
        }
        #expect(GsecLinks.parse(matrixTo) == link)

        let gsec = try #require(GsecLinks.gsecPermalink(convertingPermalink: matrixTo))
        #expect(gsec.hasPrefix("https://geopot.eu/"))
        #expect(!gsec.contains("matrix.to"))
        #expect(GsecLinks.parse(gsec) == link)
    }

    @Test
    func sdkStylePermalinksConvertToGsec() {
        #expect(GsecLinks.gsecPermalink(convertingPermalink: "https://matrix.to/#/%23general:geopot.eu") == "https://geopot.eu/r/%23general:geopot.eu")
        #expect(GsecLinks.gsecPermalink(convertingPermalink: "https://matrix.to/#/!AbCd:geopot.eu?via=geopot.eu")
            == "https://geopot.eu/r/!AbCd:geopot.eu?via=geopot.eu")
        #expect(GsecLinks.gsecPermalink(convertingPermalink: "https://matrix.to/#/!AbCd:geopot.eu/$evtId?via=geopot.eu&via=matrix.org")
            == "https://geopot.eu/r/!AbCd:geopot.eu/$evtId?via=geopot.eu&via=matrix.org")
        #expect(GsecLinks.gsecPermalink(convertingPermalink: "https://matrix.to/#/%23general:geopot.eu/$evtId")
            == "https://geopot.eu/r/%23general:geopot.eu/$evtId")
        #expect(GsecLinks.gsecPermalink(convertingPermalink: "matrix:roomid/AbCd:geopot.eu?via=geopot.eu") == "https://geopot.eu/r/!AbCd:geopot.eu?via=geopot.eu")
        #expect(GsecLinks.gsecPermalink(convertingPermalink: "https://example.com") == nil)
    }
}

struct ComposerMentionHrefTests {
    @Test
    func mentionHrefsAreTheDocumentedException() {
        #expect(GsecLinks.composerMentionHref(userID: "@test:matrix.org") == "https://matrix.to/#/@test:matrix.org")
        #expect(GsecLinks.composerMentionHref(roomAlias: "#room-alias:matrix.org") == "https://matrix.to/#/%23room-alias:matrix.org")
        #expect(GsecLinks.composerMentionHref(userID: "alice") == nil)
        #expect(GsecLinks.composerMentionHref(for: .event("$e", inRoom: "!r:x")) == nil)
    }

    @Test
    func mentionHrefsParseBackAndConvertToGsec() throws {
        let href = try #require(GsecLinks.composerMentionHref(userID: "@alice:geopot.eu"))
        #expect(GsecLinks.parse(href) == .user("@alice:geopot.eu"))
        #expect(GsecLinks.gsecPermalink(convertingPermalink: href) == "https://geopot.eu/u/@alice:geopot.eu")
    }
}
