/*
 * GSEC (R-2701): community codecs against the exact JSON of the shared spec R-2701 (section A).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccommunity

import com.google.common.truth.Truth.assertThat
import io.element.android.libraries.gsecl2a.GsecChannelAccess
import io.element.android.libraries.gsecl2a.GsecChannelCreationRequest
import io.element.android.libraries.gsecl2a.GsecChannelSpecs
import io.element.android.libraries.gsecl2a.GsecJson
import io.element.android.libraries.gsecl2a.GsecRoomCreationSpec
import kotlinx.serialization.json.JsonObject
import org.junit.Test

class GsecCommunityTest {
    @Test
    fun `community state matches the spec`() {
        val state = GsecCommunityState(announcementsRoomID = "!a:geopot.eu")
        assertThat(state.json).isEqualTo("""{"announcements":"!a:geopot.eu","version":1}""")
        assertThat(GsecCommunityState.fromJson(state.json)).isEqualTo(state)
        assertThat(GsecCommunityState.fromJson("{}")).isNull()
        assertThat(GsecCommunityState.fromJson("junk")).isNull()
        assertThat(GsecCommunityState.fromJson("""{"version":2,"announcements":"#x:y","new":1}""")).isEqualTo(GsecCommunityState(null, 2))
    }

    @Test
    fun `space child and parent match the spec`() {
        assertThat(GsecSpaceChild(via = listOf("geopot.eu")).json).isEqualTo("""{"via":["geopot.eu"]}""")
        assertThat(GsecSpaceChild.announcements(listOf("geopot.eu")).json).isEqualTo("""{"order":"0","suggested":true,"via":["geopot.eu"]}""")
        assertThat(GsecSpaceParent(via = listOf("geopot.eu")).json).isEqualTo("""{"canonical":true,"via":["geopot.eu"]}""")
        assertThat(GsecSpaceChild.fromJson("""{"order":"0","suggested":true,"via":["geopot.eu"]}""")).isEqualTo(GsecSpaceChild.announcements(listOf("geopot.eu")))
        // Removed: {} (and a child without via)
        assertThat(GsecSpaceChild.fromJson(GsecSpaceLink.REMOVED_JSON)).isNull()
        assertThat(GsecSpaceChild.fromJson("""{"via":[]}""")).isNull()
        assertThat(GsecSpaceParent.fromJson("{}")).isNull()
        assertThat(GsecSpaceParent.fromJson("""{"via":["geopot.eu"]}""")).isEqualTo(GsecSpaceParent(listOf("geopot.eu"), canonical = false))
        assertThat(gsecViaFor("@alice:geopot.eu")).containsExactly("geopot.eu")
        assertThat(gsecViaFor("nonsense")).containsExactly("geopot.eu")
    }

    @Test
    fun `join rules match the spec`() {
        assertThat(GsecJoinRule.restrictedTo("!s:geopot.eu").json)
            .isEqualTo("""{"allow":[{"room_id":"!s:geopot.eu","type":"m.room_membership"}],"join_rule":"restricted"}""")
        assertThat(GsecJoinRule.Knock.json).isEqualTo("""{"join_rule":"knock"}""")
        assertThat(GsecJoinRule.Public.json).isEqualTo("""{"join_rule":"public"}""")
        assertThat(GsecJoinRule.fromJson("""{"allow":[{"room_id":"!s","type":"m.room_membership"},{"type":"x"}],"join_rule":"restricted"}"""))
            .isEqualTo(GsecJoinRule.Restricted(listOf("!s")))
        assertThat(GsecJoinRule.fromJson("""{"join_rule":"knock"}""")!!.needsApproval).isTrue()
        assertThat(GsecJoinRule.fromJson("""{"join_rule":"private"}""")).isEqualTo(GsecJoinRule.Other("private"))
        assertThat(GsecJoinRule.fromJson("{}")).isNull()
    }

    @Test
    fun `space creation body - anyone with the link`() {
        val request = GsecCommunityCreationRequest(name = "  Klub ", description = " Náš klub ", creatorUserID = "@a:geopot.eu")
        assertThat(GsecJson.string(GsecCommunitySpecs.createSpaceBody(request))).isEqualTo(
            """{"creation_content":{"type":"m.space"},"initial_state":[""" +
                """{"content":{"join_rule":"public"},"state_key":"","type":"m.room.join_rules"},""" +
                """{"content":{"history_visibility":"shared"},"state_key":"","type":"m.room.history_visibility"}],""" +
                """"name":"Klub","power_level_content_override":{"ban":100,"events_default":100,"invite":0,"kick":100,"redact":100,""" +
                """"state_default":100},"preset":"private_chat","topic":"Náš klub","visibility":"private"}"""
        )
    }

    @Test
    fun `space creation body - on approval with an icon and no description`() {
        val request = GsecCommunityCreationRequest(
            name = "Klub",
            access = GsecCommunityAccess.ON_APPROVAL,
            creatorUserID = "@a:geopot.eu",
            avatarUrl = "mxc://geopot.eu/icon",
        )
        assertThat(GsecJson.string(GsecCommunitySpecs.createSpaceBody(request))).isEqualTo(
            """{"creation_content":{"type":"m.space"},"initial_state":[""" +
                """{"content":{"join_rule":"knock"},"state_key":"","type":"m.room.join_rules"},""" +
                """{"content":{"history_visibility":"shared"},"state_key":"","type":"m.room.history_visibility"},""" +
                """{"content":{"url":"mxc://geopot.eu/icon"},"state_key":"","type":"m.room.avatar"}],""" +
                """"name":"Klub","power_level_content_override":{"ban":100,"events_default":100,"invite":100,"kick":100,"redact":100,""" +
                """"state_default":100},"preset":"private_chat","visibility":"private"}"""
        )
        assertThat(GsecCommunitySpecs.isValid(request.copy(name = "  "))).isFalse()
    }

    // GSEC (R-2701): live test on geopot.eu (room version 12): createRoom failed with HTTP 400 "Creator user … must not
    // appear in content.users" and left a half-created space behind.
    @Test
    fun `space creation body never lists the creator in the power level users`() {
        for (access in GsecCommunityAccess.entries) {
            val body = GsecCommunitySpecs.createSpaceBody(GsecCommunityCreationRequest(name = "K", access = access, creatorUserID = "@a:geopot.eu"))
            val levels = body["power_level_content_override"] as JsonObject
            assertThat(levels.containsKey("users")).isFalse()
            assertThat(GsecJson.string(body)).doesNotContain("@a:geopot.eu")
        }
    }

    @Test
    fun `announcements and private community channels are restricted to the space`() {
        val announcements = GsecChannelCreationRequest(
            name = "Announcements",
            access = GsecChannelAccess.INVITE_ONLY,
            creatorUserID = "@a:geopot.eu",
            communitySpaceID = "!s:geopot.eu",
        )
        val spec = GsecChannelSpecs.channelRoom(announcements)
        assertThat(spec.joinRule).isEqualTo(GsecRoomCreationSpec.JoinRule.Restricted("!s:geopot.eu"))
        assertThat(spec.isEncrypted).isTrue()
        assertThat(spec.powerLevels.levelToSend("m.room.encrypted")).isEqualTo(50)
        // The discussion room stays restricted to the channel
        assertThat(GsecChannelSpecs.discussionRoom(announcements, "!c:geopot.eu", "d", "t").joinRule)
            .isEqualTo(GsecRoomCreationSpec.JoinRule.Restricted("!c:geopot.eu"))
        // A public channel in a community stays public, a channel outside a community is unchanged
        assertThat(GsecChannelSpecs.channelRoom(announcements.copy(access = GsecChannelAccess.PUBLIC_LINK)).joinRule)
            .isEqualTo(GsecRoomCreationSpec.JoinRule.PublicJoin)
        assertThat(GsecChannelSpecs.channelRoom(announcements.copy(communitySpaceID = null)).joinRule)
            .isEqualTo(GsecRoomCreationSpec.JoinRule.Invite)
    }

    @Test
    fun `power levels for admins`() {
        val levels = GsecPowerLevels.fromJson(
            """{"users":{"@a:x":100,"@b:x":50},"users_default":0,"state_default":100,"kick":100,"events":{"m.room.power_levels":100}}"""
        )!!
        assertThat(levels.usersWithLevel(100)).containsExactly("@a:x")
        assertThat(levels.canSetLevel("@a:x", "@c:x", 100)).isTrue()
        assertThat(levels.canSetLevel("@b:x", "@c:x", 50)).isFalse()
        val promoted = levels.settingLevel("@c:x", 100)
        assertThat(promoted.userLevel("@c:x")).isEqualTo(100)
        // Admins cannot demote each other (equal level), but may demote themselves
        assertThat(promoted.canSetLevel("@a:x", "@c:x", 0)).isFalse()
        assertThat(promoted.canSetLevel("@c:x", "@c:x", 0)).isTrue()
        assertThat(promoted.settingLevel("@c:x", 0).json).contains(""""@c:x":0""")
        assertThat(levels.canKick("@a:x", "@b:x")).isTrue()
        assertThat(levels.canKick("@b:x", "@a:x")).isFalse()
        assertThat(levels.canKick("@a:x", "@a:x")).isFalse()
        // Room version 12: the creator outranks admins and is not in "users"
        val v12 = levels.copy(creators = setOf("@z:x"))
        assertThat(v12.canSetLevel("@z:x", "@a:x", 0)).isTrue()
        assertThat(v12.canSetLevel("@a:x", "@z:x", 0)).isFalse()
        assertThat(v12.canKick("@z:x", "@a:x")).isTrue()
    }

    @Test
    fun `community screen order and room membership`() {
        data class Child(val id: String, val joined: Boolean)
        val children = listOf(Child("!g1", false), Child("!g2", true), Child("!a", true), Child("!g3", false), Child("!g4", true))
        val ordered = GsecCommunityOrdering.order(children, "!a", { it.id }, { it.joined })
        assertThat(ordered.map { it.id }).containsExactly("!a", "!g2", "!g4", "!g1", "!g3").inOrder()
        assertThat(GsecCommunityOrdering.order(children, null, { it.id }, { it.joined }).first().id).isEqualTo("!g2")

        val spaces = mapOf("!s2" to setOf("!r1"), "!s1" to setOf("!r1", "!r2"))
        assertThat(GsecCommunityOrdering.communityOf("!r1", spaces, null)).isEqualTo("!s1")
        assertThat(GsecCommunityOrdering.communityOf("!r3", spaces, "!s2")).isEqualTo("!s2")
        assertThat(GsecCommunityOrdering.communityOf("!r3", spaces, "!unknown")).isNull()
    }

    @Test
    fun `remove from community kicks where possible, space last`() {
        val (kick, failed) = GsecCommunityRemoval.plan(
            children = listOf(
                GsecRemovalTarget("!a", "join", canKick = true),
                GsecRemovalTarget("!g", "knock", canKick = false),
                GsecRemovalTarget("!h", "leave", canKick = true),
                GsecRemovalTarget("!i", null, canKick = true),
                GsecRemovalTarget("!j", "invite", canKick = true),
            ),
            space = GsecRemovalTarget("!s", "join", canKick = true),
        )
        assertThat(kick).containsExactly("!a", "!j", "!s").inOrder()
        assertThat(failed).containsExactly("!g")
    }
}
