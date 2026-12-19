/*
 * GSEC (R-2701): custom names in notifications.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.push.impl.notifications

import com.google.common.truth.Truth.assertThat
import io.element.android.libraries.matrix.api.core.UserId
import io.element.android.libraries.matrix.api.notification.NotificationContent
import io.element.android.libraries.matrix.api.timeline.item.event.TextMessageType
import io.element.android.libraries.matrix.test.A_USER_ID_2
import io.element.android.libraries.matrix.test.notification.aNotificationData
import org.junit.Test

class GsecNotificationNicknamesTest {
    private val content = NotificationContent.MessageLike.RoomMessage(senderId = A_USER_ID_2, messageType = TextMessageType(body = "Ahoj", formatted = null))
    private val nicknames = { userId: UserId -> if (userId == A_USER_ID_2) "Mamka" else null }

    @Test
    fun `the sender gets my custom name, the group keeps its name`() {
        val data = aNotificationData(content = content, senderDisplayName = "Jana", senderIsNameAmbiguous = true, roomDisplayName = "Rodina")
        val result = GsecNotificationNicknames.apply(data, A_USER_ID_2, nicknames)
        assertThat(result.getDisambiguatedDisplayName(A_USER_ID_2)).isEqualTo("Mamka")
        assertThat(result.roomDisplayName).isEqualTo("Rodina")
    }

    @Test
    fun `a DM named after its partner shows my custom name`() {
        val data = aNotificationData(content = content, senderDisplayName = "Jana", roomDisplayName = "Jana").copy(isDm = true)
        assertThat(GsecNotificationNicknames.apply(data, A_USER_ID_2, nicknames).roomDisplayName).isEqualTo("Mamka")
        val unnamed = aNotificationData(content = content, senderDisplayName = null, roomDisplayName = null).copy(isDm = true)
        assertThat(GsecNotificationNicknames.apply(unnamed, A_USER_ID_2, nicknames).roomDisplayName).isEqualTo("Mamka")
    }

    @Test
    fun `a DM with an explicit room name keeps it`() {
        val data = aNotificationData(content = content, senderDisplayName = "Jana", roomDisplayName = "Nákupy").copy(isDm = true)
        assertThat(GsecNotificationNicknames.apply(data, A_USER_ID_2, nicknames).roomDisplayName).isEqualTo("Nákupy")
    }

    @Test
    fun `without a custom name or sender nothing changes`() {
        val data = aNotificationData(content = content, senderDisplayName = "Jana")
        assertThat(GsecNotificationNicknames.apply(data, A_USER_ID_2) { null }).isEqualTo(data)
        assertThat(GsecNotificationNicknames.apply(data, A_USER_ID_2) { "  " }).isEqualTo(data)
        assertThat(GsecNotificationNicknames.apply(data, null, nicknames)).isEqualTo(data)
    }
}
