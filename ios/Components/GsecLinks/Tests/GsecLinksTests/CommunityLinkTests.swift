//
// GSEC (R-2701): community links (https://geopot.eu/c/…) — builder and parser.
//

import Foundation
@testable import GsecLinks
import Testing

struct CommunityLinkTests {
    @Test
    func buildsByRoomIDWithVia() {
        #expect(GsecLinks.communityPermalink("!Space:geopot.eu", via: ["geopot.eu"]) == "https://geopot.eu/c/!Space:geopot.eu?via=geopot.eu")
    }

    @Test
    func buildsByAliasWithViaAndEncodedHash() {
        #expect(GsecLinks.communityPermalink("#club:geopot.eu", via: ["geopot.eu"]) == "https://geopot.eu/c/%23club:geopot.eu?via=geopot.eu")
    }

    @Test
    func rejectsMalformedIdentifiers() {
        #expect(GsecLinks.communityPermalink("club", via: ["geopot.eu"]) == nil)
        #expect(GsecLinks.communityPermalink("@alice:geopot.eu", via: []) == nil)
    }

    @Test
    func parsesRoomID() {
        let link = GsecLinks.parse("https://geopot.eu/c/!Space:geopot.eu?via=geopot.eu")
        #expect(link == GsecLink(id: .room("!Space:geopot.eu"), via: ["geopot.eu"], isCommunity: true))
    }

    @Test
    func parsesEncodedAliasAndKeepsVia() {
        let link = GsecLinks.parse("https://geopot.eu/c/%23club:geopot.eu?via=geopot.eu")
        #expect(link == GsecLink(id: .roomAlias("#club:geopot.eu"), via: ["geopot.eu"], isCommunity: true))
    }

    @Test
    func parsesFragmentAliasAndWWW() {
        #expect(GsecLinks.parse("https://www.geopot.eu/c/#club:geopot.eu")?.id == .roomAlias("#club:geopot.eu"))
        #expect(GsecLinks.parse("https://geopot.eu/c/#club:geopot.eu")?.isCommunity == true)
        #expect(GsecLinks.parse("https://geopot.eu/c/#%23club:geopot.eu")?.id == .roomAlias("#club:geopot.eu"))
    }

    @Test
    func rejectsEventsAndEmptyPaths() {
        #expect(GsecLinks.parse("https://geopot.eu/c/!Space:geopot.eu/$evt") == nil)
        #expect(GsecLinks.parse("https://geopot.eu/c/") == nil)
    }

    @Test
    func roomLinksStayRoomLinks() {
        // `/r/` to a space opens the community preview too, decided by the room type after the summary is loaded.
        #expect(GsecLinks.parse("https://geopot.eu/r/!Space:geopot.eu?via=geopot.eu")?.isCommunity == false)
    }

    @Test
    func roundTrips() {
        for string in ["https://geopot.eu/c/!Space:geopot.eu?via=geopot.eu", "https://geopot.eu/c/%23club:geopot.eu?via=geopot.eu"] {
            let link = GsecLinks.parse(string)
            #expect(link.flatMap(GsecLinks.permalink(for:)) == string)
        }
    }
}
