/*
 * GSEC (R-2701, A): community service against the spec JSON (with fakes of the Matrix layer).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gseccommunity.impl

import com.google.common.truth.Truth.assertThat
import io.element.android.features.gsecl2a.api.GsecChannelCreator
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.test.FakeMatrixClient
import io.element.android.libraries.matrix.test.room.gsec.community.FakeGsecCommunityMatrixService
import io.element.android.libraries.gseccommunity.GsecCommunityCreationRequest
import kotlinx.coroutines.test.runTest
import org.junit.Test

class DefaultGsecCommunityServiceTest {
    private class InMemoryStore : GsecCommunityStore {
        val announcements = mutableMapOf<RoomId, String?>()
        val joined = mutableSetOf<RoomId>()
        override fun announcements(spaceId: RoomId) = announcements[spaceId]
        override fun setAnnouncements(spaceId: RoomId, roomId: String?) {
            announcements[spaceId] = roomId
        }
        override fun isAutoJoined(spaceId: RoomId) = spaceId in joined
        override fun setAutoJoined(spaceId: RoomId) {
            joined += spaceId
        }
    }

    private class RecordingChannelCreator : GsecChannelCreator {
        val calls = mutableListOf<Pair<String, RoomId?>>()
        override suspend fun createChannel(name: String, topic: String, isPublic: Boolean, aliasLocalPart: String, communitySpaceId: RoomId?): Result<RoomId> {
            calls += name to communitySpaceId
            return Result.success(ANNOUNCEMENTS)
        }
    }

    private val matrix = FakeGsecCommunityMatrixService(ownUserId = "@me:geopot.eu")
    private val creator = RecordingChannelCreator()
    private val store = InMemoryStore()
    private val client = FakeMatrixClient()
    private val service = DefaultGsecCommunityService(client, matrix, creator, store)

    @Test
    fun `create community sends the spec events in order`() = runTest {
        val spaceId = service.createCommunity(
            GsecCommunityCreationRequest(name = "Klub", creatorUserID = "@me:geopot.eu"),
            announcementsName = "Announcements",
        ).getOrThrow()
        assertThat(spaceId).isEqualTo(SPACE)
        assertThat(matrix.createdRooms.single()).contains(""""creation_content":{"type":"m.space"}""")
        assertThat(creator.calls).containsExactly("Announcements" to SPACE)
        assertThat(matrix.sentStates).containsExactly(
            SPACE to Triple("m.space.child", ANNOUNCEMENTS.value, """{"order":"0","suggested":true,"via":["geopot.eu"]}"""),
            ANNOUNCEMENTS to Triple("m.space.parent", SPACE.value, """{"canonical":true,"via":["geopot.eu"]}"""),
            SPACE to Triple("eu.geopot.gsec.community", "", """{"announcements":"${ANNOUNCEMENTS.value}","version":1}"""),
        ).inOrder()
        assertThat(store.announcements[SPACE]).isEqualTo(ANNOUNCEMENTS.value)
        assertThat(store.isAutoJoined(SPACE)).isTrue()
    }

    @Test
    fun `create community needs a name`() = runTest {
        val result = service.createCommunity(GsecCommunityCreationRequest(name = " ", creatorUserID = "@me:geopot.eu"), "A")
        assertThat(result.isFailure).isTrue()
        assertThat(matrix.createdRooms).isEmpty()
    }

    @Test
    fun `add child opens an invite-only room to the members, remove child empties the links`() = runTest {
        matrix.state[Triple(GROUP, "m.room.join_rules", "")] = """{"join_rule":"invite"}"""
        service.addChild(SPACE, GROUP, openToMembers = true).getOrThrow()
        assertThat(matrix.state[Triple(SPACE, "m.space.child", GROUP.value)]).isEqualTo("""{"via":["geopot.eu"]}""")
        assertThat(matrix.state[Triple(GROUP, "m.space.parent", SPACE.value)]).isEqualTo("""{"canonical":true,"via":["geopot.eu"]}""")
        assertThat(matrix.state[Triple(GROUP, "m.room.join_rules", "")])
            .isEqualTo("""{"allow":[{"room_id":"${SPACE.value}","type":"m.room_membership"}],"join_rule":"restricted"}""")

        service.removeChild(SPACE, GROUP).getOrThrow()
        assertThat(matrix.state[Triple(SPACE, "m.space.child", GROUP.value)]).isEqualTo("{}")
        assertThat(matrix.state[Triple(GROUP, "m.space.parent", SPACE.value)]).isEqualTo("{}")
    }

    @Test
    fun `add child without power in the child still lists it`() = runTest {
        matrix.failingRooms = setOf(GROUP)
        service.addChild(SPACE, GROUP, openToMembers = true).getOrThrow()
        assertThat(matrix.state[Triple(SPACE, "m.space.child", GROUP.value)]).isEqualTo("""{"via":["geopot.eu"]}""")
    }

    @Test
    fun `set admin in the space and in the children, reporting rooms without permission`() = runTest {
        val levels = """{"users":{"@me:geopot.eu":100},"users_default":0,"state_default":100,"kick":100}"""
        matrix.state[Triple(SPACE, "m.room.power_levels", "")] = levels
        matrix.state[Triple(SPACE, "m.space.child", GROUP.value)] = """{"via":["geopot.eu"]}"""
        matrix.state[Triple(SPACE, "m.space.child", OTHER.value)] = """{"via":["geopot.eu"]}"""
        matrix.state[Triple(SPACE, "m.space.child", "!removed:geopot.eu")] = "{}"
        matrix.state[Triple(GROUP, "m.room.power_levels", "")] = levels
        matrix.state[Triple(OTHER, "m.room.power_levels", "")] = """{"users":{"@me:geopot.eu":50},"state_default":100}"""

        val result = service.setAdmin(SPACE, "@bob:geopot.eu", isAdmin = true).getOrThrow()
        assertThat(result.failedRooms).containsExactly(OTHER)
        assertThat(matrix.state[Triple(SPACE, "m.room.power_levels", "")]).contains(""""@bob:geopot.eu":100""")
        assertThat(matrix.state[Triple(GROUP, "m.room.power_levels", "")]).contains(""""@bob:geopot.eu":100""")
        assertThat(service.admins(SPACE).getOrThrow()).containsExactly("@bob:geopot.eu", "@me:geopot.eu").inOrder()
    }

    @Test
    fun `remove from community kicks from the children, then the space`() = runTest {
        val levels = """{"users":{"@me:geopot.eu":100},"kick":50}"""
        matrix.state[Triple(SPACE, "m.room.power_levels", "")] = levels
        matrix.state[Triple(SPACE, "m.room.member", "@bob:geopot.eu")] = """{"membership":"join"}"""
        matrix.state[Triple(SPACE, "m.space.child", GROUP.value)] = """{"via":["geopot.eu"]}"""
        matrix.state[Triple(SPACE, "m.space.child", OTHER.value)] = """{"via":["geopot.eu"]}"""
        matrix.state[Triple(GROUP, "m.room.power_levels", "")] = levels
        matrix.state[Triple(GROUP, "m.room.member", "@bob:geopot.eu")] = """{"membership":"knock"}"""
        matrix.state[Triple(OTHER, "m.room.power_levels", "")] = """{"users":{"@bob:geopot.eu":100}}"""
        matrix.state[Triple(OTHER, "m.room.member", "@bob:geopot.eu")] = """{"membership":"join"}"""

        val result = service.removeFromCommunity(SPACE, "@bob:geopot.eu", "Removed").getOrThrow()
        assertThat(matrix.kicks.map { it.first }).containsExactly(GROUP, SPACE).inOrder()
        assertThat(matrix.kicks.first().third).isEqualTo("Removed")
        assertThat(result.failedRooms).containsExactly(OTHER)
    }

    @Test
    fun `auto-join the announcements channel once`() = runTest {
        matrix.state[Triple(SPACE, "eu.geopot.gsec.community", "")] = """{"announcements":"${ANNOUNCEMENTS.value}","version":1}"""
        val joins = mutableListOf<String>()
        client.joinRoomByIdOrAliasLambda = { id, via ->
            joins += id.identifier + via
            Result.success(null)
        }
        service.autoJoinAnnouncements(SPACE)
        assertThat(joins).containsExactly(ANNOUNCEMENTS.value + listOf("geopot.eu"))
        assertThat(store.isAutoJoined(SPACE)).isTrue()

        // Not a gsec community: nothing to join
        service.autoJoinAnnouncements(OTHER)
        assertThat(joins).hasSize(1)
        assertThat(store.isAutoJoined(OTHER)).isTrue()
    }

    private companion object {
        val SPACE = RoomId("!space1:geopot.eu")
        val ANNOUNCEMENTS = RoomId("!ann:geopot.eu")
        val GROUP = RoomId("!group:geopot.eu")
        val OTHER = RoomId("!other:geopot.eu")
    }
}
