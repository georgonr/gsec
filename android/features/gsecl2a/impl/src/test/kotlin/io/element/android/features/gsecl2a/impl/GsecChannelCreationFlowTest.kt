/*
 * GSEC (R-2612, L2-02)
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.impl

import com.google.common.truth.Truth.assertThat
import io.element.android.features.gsecl2a.impl.rooms.GsecChannelCreationFlow
import io.element.android.features.gsecl2a.impl.rooms.GsecChannelCreationResult
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.test.room.gsec.l2a.FakeGsecL2aMatrixService
import io.element.android.libraries.gsecl2a.GsecChannelAccess
import io.element.android.libraries.gsecl2a.GsecChannelCreationRequest
import io.element.android.libraries.gsecl2a.GsecRoomCreationSpec
import io.element.android.libraries.gsecl2a.GsecRoomsEventType
import kotlinx.coroutines.test.runTest
import org.junit.Test

class GsecChannelCreationFlowTest {
    private val request =
        GsecChannelCreationRequest(name = " Novinky ", access = GsecChannelAccess.PUBLIC_LINK, aliasLocalPart = "novinky", creatorUserID = "@me:geopot.eu")

    @Test
    fun `channel room, discussion room and both links`() = runTest {
        var n = 0
        val service = FakeGsecL2aMatrixService(createRoomResult = { Result.success(RoomId(if (n++ == 0) "!chan:geopot.eu" else "!disc:geopot.eu")) })
        val result = GsecChannelCreationFlow.create(request, service, "News – discussion", "Comments on the posts of the channel News")
        assertThat(result).isEqualTo(GsecChannelCreationResult.Created(RoomId("!chan:geopot.eu"), RoomId("!disc:geopot.eu")))
        val (channel, discussion) = service.createdRooms
        assertThat(channel.isEncrypted).isTrue()
        assertThat(channel.name).isEqualTo("Novinky")
        assertThat(channel.joinRule).isEqualTo(GsecRoomCreationSpec.JoinRule.PublicJoin)
        assertThat(channel.aliasLocalPart).isEqualTo("novinky")
        assertThat(channel.historyVisibility).isEqualTo("shared")
        assertThat(channel.powerLevels.eventsDefault).isEqualTo(50)
        assertThat(channel.powerLevels.events["m.room.encrypted"]).isEqualTo(50)
        assertThat(channel.powerLevels.events["m.reaction"]).isEqualTo(50)
        assertThat(channel.powerLevels.invite).isEqualTo(0)
        assertThat(discussion.isEncrypted).isTrue()
        assertThat(discussion.name).isEqualTo("News – discussion")
        assertThat(discussion.joinRule).isEqualTo(GsecRoomCreationSpec.JoinRule.Restricted("!chan:geopot.eu"))
        assertThat(discussion.powerLevels.eventsDefault).isEqualTo(0)
        assertThat(service.sentStates).containsExactly(
            Triple(RoomId("!chan:geopot.eu"), GsecRoomsEventType.CHANNEL, """{"discussion_room":"!disc:geopot.eu","version":1,"via":["geopot.eu"]}"""),
            Triple(RoomId("!disc:geopot.eu"), GsecRoomsEventType.CHANNEL_DISCUSSION, """{"channel_room":"!chan:geopot.eu","version":1,"via":["geopot.eu"]}"""),
        ).inOrder()
    }

    @Test
    fun `invalid input creates nothing`() = runTest {
        val service = FakeGsecL2aMatrixService()
        val result = GsecChannelCreationFlow.create(request.copy(name = " ", aliasLocalPart = "Zlá adresa"), service, "", "")
        assertThat(result).isInstanceOf(GsecChannelCreationResult.Invalid::class.java)
        assertThat(service.createdRooms).isEmpty()
    }

    @Test
    fun `failures are reported per step`() = runTest {
        val failing = FakeGsecL2aMatrixService(createRoomResult = { Result.failure(IllegalStateException()) })
        assertThat(GsecChannelCreationFlow.create(request, failing, "", "")).isEqualTo(GsecChannelCreationResult.ChannelRoomFailed)
        var n = 0
        val second = FakeGsecL2aMatrixService(createRoomResult = {
            if (n++ ==
            0) {
                Result.success(RoomId("!c:geopot.eu"))
            } else {
                Result.failure(IllegalStateException())
            }
        })
        assertThat(GsecChannelCreationFlow.create(request, second, "", "")).isEqualTo(GsecChannelCreationResult.DiscussionRoomFailed)
        val linking = FakeGsecL2aMatrixService(sendResult = Result.failure(IllegalStateException()))
        assertThat(GsecChannelCreationFlow.create(request, linking, "", "")).isEqualTo(GsecChannelCreationResult.LinkingFailed)
    }
}
