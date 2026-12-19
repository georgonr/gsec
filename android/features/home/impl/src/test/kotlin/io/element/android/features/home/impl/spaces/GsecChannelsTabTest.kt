/*
 * GSEC (NAV b71): the channel list of the "Channels" tab.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.home.impl.spaces

import com.google.common.truth.Truth.assertThat
import io.element.android.features.gsecl2a.api.GsecHomeChannel
import io.element.android.libraries.matrix.api.core.RoomId
import kotlinx.collections.immutable.persistentSetOf
import org.junit.Test

class GsecChannelsTabTest {
    private fun channel(id: String, name: String, isUnread: Boolean = false) = GsecHomeChannel(RoomId("!$id:geopot.eu"), name, isUnread)

    @Test
    fun `channels of my communities are left out, unread first, then by name`() {
        val result = gsecChannelsOutsideCommunities(
            channels = listOf(
                channel("a", "zebra"),
                channel("b", "Alpha"),
                channel("c", "Mesto", isUnread = true),
                channel("d", "beta"),
                channel("e", "Komunita", isUnread = true),
            ),
            communityRoomIds = persistentSetOf(RoomId("!e:geopot.eu")),
        )
        assertThat(result.map { it.name }).containsExactly("Mesto", "Alpha", "beta", "zebra").inOrder()
    }
}
