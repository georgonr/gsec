// GSEC (R-2701): the exact JSON examples of the shared spec (compact, sorted keys = GsecJSON.string).
import Foundation
@testable import GsecCommunities
import GsecRooms
import Testing

@Suite struct CommunityCodecTests {
    @Test func communityState() {
        #expect(GsecCommunityState(announcementsRoomID: "!a:geopot.eu").json == #"{"announcements":"!a:geopot.eu","version":1}"#)
        let parsed = GsecCommunityState(json: #"{"announcements":"!a:geopot.eu","version":1}"#)
        #expect(parsed?.announcementsRoomID == "!a:geopot.eu")
        #expect(GsecCommunityState(json: "{}") == nil)
        #expect(GsecCommunityState(json: #"{"version":2,"announcements":"!a:geopot.eu","future":true}"#)?.version == 2)
    }

    @Test func spaceChildren() {
        #expect(GsecSpaceChildContent(via: ["geopot.eu"]).json == #"{"via":["geopot.eu"]}"#)
        #expect(GsecSpaceChildContent.announcements(via: ["geopot.eu"]).json == #"{"order":"0","suggested":true,"via":["geopot.eu"]}"#)
        #expect(GsecSpaceChildContent(json: "{}") == nil) // removed child
        #expect(GsecSpaceChildContent(json: #"{"order":"0","suggested":true,"via":["geopot.eu"]}"#) == .announcements(via: ["geopot.eu"]))
        #expect(GsecSpaceLink.removedJSON == "{}")
    }

    @Test func spaceParent() {
        #expect(GsecSpaceParentContent(via: ["geopot.eu"]).json == #"{"canonical":true,"via":["geopot.eu"]}"#)
        #expect(GsecSpaceParentContent(json: #"{"canonical":true,"via":["geopot.eu"]}"#)?.canonical == true)
        #expect(GsecSpaceParentContent(json: "{}") == nil)
    }

    @Test func joinRules() {
        #expect(GsecJSON.string(GsecJoinRulesContent.restricted(toSpace: "!s:geopot.eu"))
            == #"{"allow":[{"room_id":"!s:geopot.eu","type":"m.room_membership"}],"join_rule":"restricted"}"#)
        #expect(GsecJSON.string(GsecJoinRulesContent.knock) == #"{"join_rule":"knock"}"#)
        #expect(GsecJoinRulesContent.joinRule(ofJSON: #"{"join_rule":"invite"}"#) == "invite")
    }

    @Test func createRoomBodyPublic() {
        let request = GsecCommunityCreationRequest(name: " Main Street School ", description: "School", creatorUserID: "@jana:geopot.eu")
        let spec = GsecCommunitySpecs.space(request)
        #expect(GsecJSON.string(spec.createRoomBody) == #"{"creation_content":{"type":"m.space"},"initial_state":[{"content":{"join_rule":"public"},"state_key":"","type":"m.room.join_rules"},{"content":{"history_visibility":"shared"},"state_key":"","type":"m.room.history_visibility"}],"name":"Main Street School","power_level_content_override":{"ban":100,"events_default":100,"invite":0,"kick":100,"redact":100,"state_default":100},"preset":"private_chat","topic":"School","visibility":"private"}"#)
        #expect(spec.isEncrypted == false)
    }

    @Test func createRoomBodyOnApproval() {
        let request = GsecCommunityCreationRequest(name: "Board", access: .onApproval, creatorUserID: "@jana:geopot.eu")
        let spec = GsecCommunitySpecs.space(request)
        #expect(spec.topic == nil)
        #expect(spec.invite == 100)
        #expect(GsecJSON.string(spec.createRoomBody).contains(#"{"content":{"join_rule":"knock"},"state_key":"","type":"m.room.join_rules"}"#))
        #expect(GsecJSON.string(spec.createRoomBody).contains(#""invite":100"#))
        #expect(GsecJSON.string(spec.createRoomBody).contains("topic") == false)
    }

    @Test func announcementsChannelIsRestrictedToTheSpace() {
        let request = GsecCommunityCreationRequest(name: "School", creatorUserID: "@jana:geopot.eu", announcementsName: "Announcements")
        let channel = GsecChannelSpecs.channelRoom(GsecCommunitySpecs.announcements(request, spaceID: "!s:geopot.eu"))
        #expect(channel.name == "Announcements")
        #expect(channel.joinRule == .restricted(roomID: "!s:geopot.eu"))
        #expect(channel.isEncrypted)
        #expect(channel.powerLevels.eventsDefault == GsecChannelSpecs.posterLevel)
        #expect(channel.aliasLocalPart == nil)
    }

    @Test func groups() {
        let members = GsecCommunitySpecs.group(name: " Parents ", topic: " ", visibility: .members, spaceID: "!s:geopot.eu")
        #expect(members.name == "Parents")
        #expect(members.topic == nil)
        #expect(members.joinRule == .restricted(roomID: "!s:geopot.eu"))
        #expect(members.isEncrypted)
        #expect(GsecCommunitySpecs.group(name: "Board", topic: nil, visibility: .onApproval, spaceID: "!s").joinRule == .knock)
    }

    @Test func publicChannelOfACommunityStaysPublic() {
        var request = GsecChannelCreationRequest(name: "News", access: .publicLink, creatorUserID: "@jana:geopot.eu")
        request.communitySpaceID = "!s:geopot.eu"
        #expect(GsecChannelSpecs.channelRoom(request).joinRule == .publicJoin)
        request.access = .inviteOnly
        #expect(GsecChannelSpecs.channelRoom(request).joinRule == .restricted(roomID: "!s:geopot.eu"))
    }

    @Test func inviteLinks() {
        #expect(GsecCommunitySpecs.inviteLink(spaceID: "!s:geopot.eu", canonicalAlias: nil, serverName: "geopot.eu") == "https://geopot.eu/c/!s:geopot.eu?via=geopot.eu")
        #expect(GsecCommunitySpecs.inviteLink(spaceID: "!s:geopot.eu", canonicalAlias: "#school:geopot.eu", serverName: "geopot.eu") == "https://geopot.eu/c/%23school:geopot.eu?via=geopot.eu")
    }
}

@Suite struct WelcomeAndForwardCodecTests {
    @Test func welcomeEvents() {
        #expect(GsecWelcomeContent(body: "Hi").json == #"{"body":"Hi","version":1}"#)
        #expect(GsecWelcomeContent(body: "Hi", repostOf: "$orig").json == #"{"body":"Hi","repost_of":"$orig","version":1}"#)
        #expect(GsecWelcomeContent(eventJSON: #"{"type":"eu.geopot.gsec.welcome","content":{"body":"Hi","repost_of":"$orig","version":1}}"#)?.repostOf == "$orig")
        #expect(GsecWelcomeContent(eventJSON: #"{"body":"","version":1}"#) == nil)
        #expect(GsecWelcomeContent.normalized(String(repeating: "a", count: 1200)).count == 1000)
    }

    @Test func welcomeState() {
        #expect(GsecWelcomeState(enabled: true, eventID: "$orig").json == #"{"enabled":true,"event_id":"$orig","version":1}"#)
        #expect(GsecWelcomeState.off.json == #"{"enabled":false,"version":1}"#)
        #expect(GsecWelcomeState(enabled: false, eventID: "$orig").json == #"{"enabled":false,"version":1}"#)
        #expect(GsecWelcomeState(json: #"{"enabled":true,"event_id":"$orig","version":1}"#)?.isEnabled == true)
        #expect(GsecWelcomeState(json: #"{"enabled":false,"version":1}"#)?.isEnabled == false)
        #expect(GsecWelcomeState(json: "{}") == nil)
    }

    @Test func forwardedFrom() {
        let source = GsecForwardedFrom(eventID: "$p", roomID: "!c:geopot.eu", via: ["geopot.eu"])
        // The spec example lists "via" before "version"; with sorted keys (GsecJSON.string) "version" comes first.
        // Same JSON object; parsers must not depend on key order.
        #expect(GsecJSON.string(source.content) == #"{"event_id":"$p","room_id":"!c:geopot.eu","version":1,"via":["geopot.eu"]}"#)
        #expect(GsecForwardedFrom(messageContent: [GsecForwardedFrom.key: GsecJSON.object(#"{"event_id":"$p","room_id":"!c:geopot.eu","via":["geopot.eu"],"version":1}"#)!]) == source)
        #expect(source.permalink == "https://geopot.eu/r/!c:geopot.eu/$p?via=geopot.eu")
    }

    @Test func forwardedTextGetsTheFooter() {
        let original: [String: Any] = ["msgtype": "m.text", "body": "Water outage.",
                                       "m.relates_to": ["m.in_reply_to": ["event_id": "$x"]]]
        let content = GsecForwarding.forwardedContent(originalContent: original, channelRoomID: "!c:geopot.eu", channelName: "City",
                                                      postEventID: "$p", via: ["geopot.eu"])
        #expect(GsecJSON.string(content) == #"{"body":"Water outage.\n\n— City: https://geopot.eu/r/!c:geopot.eu/$p?via=geopot.eu","eu.geopot.gsec.forwarded_from":{"event_id":"$p","room_id":"!c:geopot.eu","version":1,"via":["geopot.eu"]},"msgtype":"m.text"}"#)
        #expect((content["body"] as? String)?.contains("\u{2014}") == true)
        #expect(GsecForwarding.channelName(fromBody: content["body"] as? String ?? "") == "City")
        let source = GsecForwardedFrom(messageContent: content)
        #expect(source?.eventID == "$p")
        #expect(GsecForwarding.bodyWithoutFooter(content["body"] as? String ?? "", source: source!) == "Water outage.")
    }

    @Test func forwardedNoticeGetsTheFooterMediaDoesNot() {
        let notice = GsecForwarding.forwardedContent(originalContent: ["msgtype": "m.notice", "body": "Info"], channelRoomID: "!c:geopot.eu",
                                                     channelName: "K", postEventID: "$p", via: ["geopot.eu"])
        #expect((notice["body"] as? String)?.hasSuffix("— K: https://geopot.eu/r/!c:geopot.eu/$p?via=geopot.eu") == true)
        let image: [String: Any] = ["msgtype": "m.image", "body": "photo.jpg", "file": ["url": "mxc://geopot.eu/x"]]
        let forwarded = GsecForwarding.forwardedContent(originalContent: image, channelRoomID: "!c:geopot.eu", channelName: "K",
                                                        postEventID: "$p", via: ["geopot.eu"])
        #expect(forwarded["body"] as? String == "photo.jpg")
        #expect((forwarded["file"] as? [String: Any])?["url"] as? String == "mxc://geopot.eu/x")
        #expect(GsecForwardedFrom(messageContent: forwarded) != nil)
    }

    @Test func editedPostsForwardTheirLatestContent() {
        let current = GsecForwarding.currentContent(originalEventJSON: #"{"content":{"msgtype":"m.text","body":"old"}}"#,
                                                    latestEditJSON: #"{"content":{"msgtype":"m.text","body":"* new","m.new_content":{"msgtype":"m.text","body":"new"}}}"#)
        #expect(current?["body"] as? String == "new")
        #expect(GsecForwarding.currentContent(originalEventJSON: #"{"content":{"msgtype":"m.text","body":"old"}}"#, latestEditJSON: nil)?["body"] as? String == "old")
    }

    @Test func notForwardedMessagesHaveNoSource() {
        #expect(GsecForwardedFrom(eventJSON: #"{"content":{"msgtype":"m.text","body":"x"}}"#) == nil)
        #expect(GsecForwarding.channelName(fromBody: "just text") == nil)
    }
}
