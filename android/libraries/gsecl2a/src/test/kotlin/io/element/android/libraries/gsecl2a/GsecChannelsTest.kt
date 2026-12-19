/*
 * GSEC (R-2612, L2-02, L2-03): channel codecs, power levels, anchors and comments — same cases and JSON as
 * gsec-ios GsecRooms Tests/ChannelTests.swift.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gsecl2a

import com.google.common.truth.Truth.assertThat
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Test

class GsecChannelsTest {
    private fun JsonObject.str(key: String) = (this[key] as? JsonPrimitive)?.content
    private fun JsonObject.obj(key: String) = this[key] as JsonObject

    @Test
    fun `channel state round trip`() {
        val state = GsecChannelState(discussionRoomID = "!d:geopot.eu", via = listOf("geopot.eu"))
        assertThat(state.json).isEqualTo("""{"discussion_room":"!d:geopot.eu","version":1,"via":["geopot.eu"]}""")
        assertThat(GsecChannelState.fromJson(state.json)).isEqualTo(state)
        // Removed state ({}), foreign junk and a bad room ID
        assertThat(GsecChannelState.fromJson("{}")).isNull()
        assertThat(GsecChannelState.fromJson("not json")).isNull()
        assertThat(GsecChannelState.fromJson(null)).isNull()
        assertThat(GsecChannelState.fromJson("""{"version":1,"discussion_room":"#alias:x"}""")!!.discussionRoomID).isNull()
        // Newer versions stay readable
        assertThat(GsecChannelState.fromJson("""{"version":2,"discussion_room":"!d","extra":true}""")!!.discussionRoomID).isEqualTo("!d")
        assertThat(GsecChannelState.fromJson("""{"version":"1"}""")).isNull()
        assertThat(GsecChannelState.fromJson("""{"version":1,"via":["a",3]}""")!!.via).isEmpty()
    }

    @Test
    fun `discussion state round trip`() {
        val state = GsecChannelDiscussionState(channelRoomID = "!c:geopot.eu", via = listOf("geopot.eu"))
        assertThat(state.json).isEqualTo("""{"channel_room":"!c:geopot.eu","version":1,"via":["geopot.eu"]}""")
        assertThat(GsecChannelDiscussionState.fromJson(state.json)).isEqualTo(state)
        assertThat(GsecChannelDiscussionState.fromJson("""{"version":1}""")).isNull()
        assertThat(GsecChannelDiscussionState.fromJson("""[1]""")).isNull()
    }

    @Test
    fun `channel room only lets admins post`() {
        val request =
            GsecChannelCreationRequest(name = "  Novinky ", access = GsecChannelAccess.PUBLIC_LINK, aliasLocalPart = "Novinky", creatorUserID = "@a:geopot.eu")
        val spec = GsecChannelSpecs.channelRoom(request)
        assertThat(spec.isEncrypted).isTrue()
        assertThat(spec.name).isEqualTo("Novinky")
        assertThat(spec.aliasLocalPart).isEqualTo("novinky")
        assertThat(spec.joinRule).isEqualTo(GsecRoomCreationSpec.JoinRule.PublicJoin)
        assertThat(spec.historyVisibility).isEqualTo("shared")
        val members = spec.powerLevels.usersDefault ?: 0
        for (type in listOf("m.room.encrypted", "m.room.message", "m.reaction", "anything.else")) {
            assertThat(spec.powerLevels.levelToSend(type)).isGreaterThan(members)
            assertThat(spec.powerLevels.levelToSend(type)).isAtMost(50)
        }
        assertThat(spec.powerLevels).isEqualTo(
            GsecPowerLevelsSpec(
                usersDefault = 0,
                eventsDefault = 50,
                stateDefault = 50,
                ban = 50,
                kick = 50,
                redact = 50,
                invite = 0,
                events = mapOf(
                    "m.room.encrypted" to 50,
                    "m.room.message" to 50,
                    "m.reaction" to 50,
                    "m.call.member" to 100,
                    "org.matrix.msc3401.call.member" to 100,
                ),
            )
        )
        val invite = GsecChannelSpecs.channelRoom(
            GsecChannelCreationRequest(name = "X", access = GsecChannelAccess.INVITE_ONLY, aliasLocalPart = "x", creatorUserID = "@a:geopot.eu")
        )
        assertThat(invite.joinRule).isEqualTo(GsecRoomCreationSpec.JoinRule.Invite)
        assertThat(invite.preset).isEqualTo(GsecRoomCreationSpec.Preset.PRIVATE_CHAT)
        assertThat(invite.powerLevels.invite).isEqualTo(50)
        assertThat(spec.preset).isEqualTo(GsecRoomCreationSpec.Preset.PUBLIC_CHAT)
        assertThat(GsecChannelSpecs.channelRoom(request.copy(topic = "  ")).topic).isNull()
    }

    @Test
    fun `discussion room lets members comment and is restricted to the channel`() {
        val request = GsecChannelCreationRequest(name = "Novinky", creatorUserID = "@a:geopot.eu")
        val spec = GsecChannelSpecs.discussionRoom(request, "!c:geopot.eu", name = "News – discussion", topic = "Comments")
        assertThat(spec.isEncrypted).isTrue()
        assertThat(spec.joinRule).isEqualTo(GsecRoomCreationSpec.JoinRule.Restricted("!c:geopot.eu"))
        assertThat(spec.powerLevels.levelToSend("m.room.encrypted")).isEqualTo(0)
        assertThat(spec.powerLevels.stateDefault).isEqualTo(50)
        assertThat(spec.powerLevels.invite).isEqualTo(50)
        assertThat(spec.aliasLocalPart).isNull()
        assertThat(spec.name).contains("News")
        assertThat(spec.historyVisibility).isEqualTo("shared")
    }

    @Test
    fun `alias rules`() {
        assertThat(GsecChannelSpecs.isValidAliasLocalPart("novinky-ilava_2")).isTrue()
        assertThat(GsecChannelSpecs.isValidAliasLocalPart("")).isFalse()
        assertThat(GsecChannelSpecs.isValidAliasLocalPart("Novinky")).isFalse()
        assertThat(GsecChannelSpecs.isValidAliasLocalPart("noviny:x")).isFalse()
        assertThat(GsecChannelSpecs.isValidAliasLocalPart("čaj")).isFalse()
        assertThat(GsecChannelSpecs.isValidAliasLocalPart("a".repeat(65))).isFalse()
        assertThat(GsecChannelSpecs.suggestedAlias("Novinky z Ilavy!")).isEqualTo("novinky-z-ilavy")
        assertThat(GsecChannelSpecs.suggestedAlias("Ďaleké Šťastie")).isEqualTo("daleke-stastie")
        assertThat(GsecChannelSpecs.suggestedAlias("  Mesto Ilava  ")).isEqualTo("mesto-ilava")
        assertThat(GsecChannelSpecs.validate(GsecChannelCreationRequest(name = " ", aliasLocalPart = "Bad Alias", creatorUserID = "@a:x")))
            .containsExactly(GsecChannelValidationError.MISSING_NAME, GsecChannelValidationError.INVALID_ALIAS)
            .inOrder()
        assertThat(GsecChannelSpecs.validate(GsecChannelCreationRequest(name = "Ok", creatorUserID = "@a:x"))).isEmpty()
        assertThat(GsecChannelCreationRequest(name = "x", creatorUserID = "@a:x").serverName).isEqualTo("x")
        assertThat(GsecChannelCreationRequest(name = "x", creatorUserID = "@a").serverName).isEqualTo("geopot.eu")
    }

    @Test
    fun `anchor has a readable body and the reference`() {
        val body = "💬 Comments on a post in Ilava: “" + GsecRoomsText.excerpt("No water tomorrow\non Main Street.") +
            "”\nhttps://geopot.eu/r/!c:geopot.eu/\$p1?via=geopot.eu"
        val content = GsecChannelEvents.anchorContent(postEventID = "\$p1", channelRoomID = "!c:geopot.eu", body = body)
        assertThat(content.str("msgtype")).isEqualTo("m.text")
        assertThat(content.str("body")).contains("No water tomorrow on Main Street.")
        assertThat(GsecJson.string(content.obj("eu.geopot.gsec.channel_post"))).isEqualTo("""{"event_id":"${'$'}p1","room_id":"!c:geopot.eu"}""")
        // Round trip through JSON, as the discussion timeline delivers it
        val eventJson = GsecJson.string(
            buildJsonObject {
                put("type", "m.room.message")
                put("event_id", "\$a")
                put("content", content)
            }
        )
        val anchor = GsecChannelAnchor.parse(eventID = "\$a", eventJSON = eventJson, timestamp = 0, replyCount = 2)!!
        assertThat(anchor.post).isEqualTo(GsecChannelPostRef("!c:geopot.eu", "\$p1"))
        assertThat(anchor.replyCount).isEqualTo(2)
        // A normal message is no anchor; neither is a broken reference
        assertThat(GsecChannelAnchor.parse("\$x", """{"content":{"msgtype":"m.text","body":"hi"}}""", 0)).isNull()
        assertThat(GsecChannelAnchor.parse("\$x", """{"content":{"eu.geopot.gsec.channel_post":{"room_id":"!c","event_id":"p"}}}""", 0)).isNull()
        assertThat(GsecChannelAnchor.parse("\$x", "garbage", 0)).isNull()
    }

    @Test
    fun `comment is a standard thread reply`() {
        val content = GsecChannelEvents.commentContent(body = "Super", anchorEventID = "\$a", latestThreadEventID = "\$c1")
        assertThat(GsecJson.string(content)).isEqualTo(
            """{"body":"Super","m.relates_to":{"event_id":"${'$'}a","is_falling_back":true,""" +
                """"m.in_reply_to":{"event_id":"${'$'}c1"},"rel_type":"m.thread"},"msgtype":"m.text"}"""
        )
        val first = GsecChannelEvents.commentContent(body = "1st", anchorEventID = "\$a", latestThreadEventID = null)
        assertThat(first.obj("m.relates_to").obj("m.in_reply_to").str("event_id")).isEqualTo("\$a")
        val reaction = GsecChannelEvents.reactionContent(key = "👍", anchorEventID = "\$a")
        assertThat(GsecJson.string(reaction)).isEqualTo("""{"m.relates_to":{"event_id":"${'$'}a","key":"👍","rel_type":"m.annotation"}}""")
    }

    @Test
    fun excerpt() {
        assertThat(GsecRoomsText.excerpt("a\nb")).isEqualTo("a b")
        assertThat(GsecRoomsText.excerpt("x".repeat(200), limit = 10)).isEqualTo("xxxxxxxxxx…")
        assertThat(GsecRoomsText.excerpt("😀".repeat(5), limit = 3)).isEqualTo("😀😀😀…")
        assertThat(GsecRoomsText.serverName("@a:geopot.eu")).isEqualTo("geopot.eu")
        assertThat(GsecRoomsText.serverName("@a")).isNull()
    }

    @Test
    fun `earliest anchor wins`() {
        val ref = GsecChannelPostRef("!c", "\$p")
        val t = 1_000_000L
        val late = GsecChannelAnchor("\$late", ref, t + 5000, replyCount = 1)
        val early = GsecChannelAnchor(
            "\$early",
            ref,
            t,
            replyCount = 4,
            reactions = listOf(GsecReactionCount("👍", 1, false), GsecReactionCount("❤️", 3, true), GsecReactionCount("x", 0, false)),
        )
        val foreign = GsecChannelAnchor("\$f", GsecChannelPostRef("!other", "\$p2"), t)
        val summaries = GsecChannelMerge.summaries(listOf(late, early, foreign), "!c")
        assertThat(summaries).hasSize(1)
        assertThat(summaries["\$p"]!!.anchorEventID).isEqualTo("\$early")
        assertThat(summaries["\$p"]!!.commentCount).isEqualTo(4)
        assertThat(summaries["\$p"]!!.reactions.map { it.key }).containsExactly("❤️", "👍").inOrder()
        // same time: smaller event ID
        val tie = GsecChannelMerge.summaries(listOf(GsecChannelAnchor("\$b", ref, t), GsecChannelAnchor("\$a", ref, t)), "!c")
        assertThat(tie["\$p"]!!.anchorEventID).isEqualTo("\$a")
        assertThat(GsecChannelPostSummary.empty.anchorEventID).isNull()
    }

    @Test
    fun `reaction toggles are optimistic`() {
        val start = listOf(GsecReactionCount("👍", 2, false))
        val added = GsecChannelMerge.toggled(start, "👍")
        assertThat(added).containsExactly(GsecReactionCount("👍", 3, true))
        assertThat(GsecChannelMerge.toggled(added, "👍")).containsExactly(GsecReactionCount("👍", 2, false))
        assertThat(GsecChannelMerge.toggled(start, "🙏")).containsExactly(GsecReactionCount("👍", 2, false), GsecReactionCount("🙏", 1, true)).inOrder()
        assertThat(GsecChannelMerge.toggled(listOf(GsecReactionCount("🙏", 1, true)), "🙏")).isEmpty()
    }
}
