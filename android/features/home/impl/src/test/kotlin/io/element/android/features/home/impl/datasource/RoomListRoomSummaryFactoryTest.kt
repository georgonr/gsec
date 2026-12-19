/*
 * Copyright (c) 2025 Element Creations Ltd.
 * Copyright 2024, 2025 New Vector Ltd.
 *
 * SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
 * Please see LICENSE files in the repository root for full details.
 */

package io.element.android.features.home.impl.datasource

import com.google.common.truth.Truth.assertThat
import io.element.android.libraries.dateformatter.api.DateFormatter
import io.element.android.libraries.dateformatter.test.FakeDateFormatter
import io.element.android.libraries.eventformatter.api.RoomLatestEventFormatter
import io.element.android.libraries.eventformatter.test.FakeRoomLatestEventFormatter
import io.element.android.libraries.matrix.test.room.aRoomInfo
import io.element.android.libraries.matrix.test.room.aRoomSummary
import io.element.android.features.home.impl.model.LatestEvent
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.timeline.item.event.NoticeMessageType
import io.element.android.libraries.matrix.test.room.aRemoteLatestEvent
import io.element.android.libraries.matrix.test.timeline.aMessageContent
import org.junit.Test

class RoomListRoomSummaryFactoryTest {
    @Test
    fun `a room with two members does not prefix its preview with the sender`() {
        val formatter = FakeRoomLatestEventFormatter()
        val factory = aRoomListRoomSummaryFactory(roomLatestEventFormatter = formatter)

        factory.create(aRoomSummary(info = aRoomInfo(isDm = false, activeMembersCount = 2)))

        assertThat(formatter.lastIsDmRoom).isTrue()
    }

    @Test
    fun `a room with more than two members prefixes its preview with the sender`() {
        val formatter = FakeRoomLatestEventFormatter()
        val factory = aRoomListRoomSummaryFactory(roomLatestEventFormatter = formatter)

        factory.create(aRoomSummary(info = aRoomInfo(isDm = false, activeMembersCount = 3)))

        assertThat(formatter.lastIsDmRoom).isFalse()
    }

    private fun aCard(isOwn: Boolean = false, timestamp: Long = 2_000L) = aRemoteLatestEvent(
        content = aMessageContent(body = "📡 gsec LoRa (gSecCore)", messageType = NoticeMessageType("📡 gsec LoRa (gSecCore)", null)),
        timestamp = timestamp,
        isOwn = isOwn,
    )

    @Test
    fun `a hidden LoRa card is not the preview, the last visible message and its time stay (spec 18 D1)`() {
        val formatter = FakeRoomLatestEventFormatter().apply { givenFormatResult("Ahoj") }
        var lastTimestamp: Long? = null
        val factory = aRoomListRoomSummaryFactory(
            dateFormatter = FakeDateFormatter { ts, _, _ -> lastTimestamp = ts; "t$ts" },
            roomLatestEventFormatter = formatter,
        )
        val info = aRoomInfo(id = RoomId("!d1-visible:x"), numUnreadMessages = 2)
        val visible = factory.create(aRoomSummary(info = info, latestEventValue = aRemoteLatestEvent(timestamp = 1_000L)))
        assertThat(visible.latestEvent).isEqualTo(LatestEvent.Synced("Ahoj"))
        assertThat(visible.numberOfUnreadMessages).isEqualTo(2)

        formatter.givenFormatResult("📡 gsec LoRa (gSecCore)")
        val card = factory.create(aRoomSummary(info = info.copy(numUnreadMessages = 3), latestEventValue = aCard()))
        assertThat(card.latestEvent).isEqualTo(LatestEvent.Synced("Ahoj"))
        assertThat(card.timestamp).isEqualTo("t1000")
        assertThat(lastTimestamp).isEqualTo(1_000L)
        // the incoming card does not count as unread
        assertThat(card.numberOfUnreadMessages).isEqualTo(2)
    }

    @Test
    fun `a card in a room without a seen message has an empty preview, my own card does not change unread`() {
        val factory = aRoomListRoomSummaryFactory()
        val info = aRoomInfo(id = RoomId("!d1-empty:x"), numUnreadMessages = 0)
        val incoming = factory.create(aRoomSummary(info = info, latestEventValue = aCard()))
        assertThat(incoming.latestEvent).isEqualTo(LatestEvent.None)
        assertThat(incoming.numberOfUnreadMessages).isEqualTo(0)
        val own = factory.create(aRoomSummary(info = info.copy(numUnreadMessages = 1), latestEventValue = aCard(isOwn = true)))
        assertThat(own.numberOfUnreadMessages).isEqualTo(1)
    }

    @Test
    fun `a notice from a person is a normal preview`() {
        val formatter = FakeRoomLatestEventFormatter().apply { givenFormatResult("Bot: hello") }
        val factory = aRoomListRoomSummaryFactory(roomLatestEventFormatter = formatter)
        val notice = aRemoteLatestEvent(content = aMessageContent(messageType = NoticeMessageType("hello", null)))
        val summary = factory.create(aRoomSummary(info = aRoomInfo(id = RoomId("!d1-notice:x"), numUnreadMessages = 1), latestEventValue = notice))
        assertThat(summary.latestEvent).isEqualTo(LatestEvent.Synced("Bot: hello"))
        assertThat(summary.numberOfUnreadMessages).isEqualTo(1)
    }
}

fun aRoomListRoomSummaryFactory(
    dateFormatter: DateFormatter = FakeDateFormatter { _, _, _ -> "Today" },
    roomLatestEventFormatter: RoomLatestEventFormatter = FakeRoomLatestEventFormatter(),
    gsecRoomSettingsService: io.element.android.libraries.matrix.api.room.gsec.GsecRoomSettingsService =
        io.element.android.libraries.matrix.test.room.gsec.FakeGsecRoomSettingsService(),
) = RoomListRoomSummaryFactory(
    gsecL2bService = io.element.android.features.gsecl2b.api.NoOpGsecL2bService,
    dateFormatter = dateFormatter,
    roomLatestEventFormatter = roomLatestEventFormatter,
    gsecRoomSettingsService = gsecRoomSettingsService,
)
