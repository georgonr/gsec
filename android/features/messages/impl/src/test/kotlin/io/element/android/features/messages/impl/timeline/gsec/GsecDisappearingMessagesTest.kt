/*
 * GSEC (D95)
 */
package io.element.android.features.messages.impl.timeline.gsec

import app.cash.turbine.test
import com.google.common.truth.Truth.assertThat
import io.element.android.libraries.matrix.api.core.UniqueId
import io.element.android.libraries.matrix.api.room.gsec.GsecRetention
import io.element.android.libraries.matrix.api.room.gsec.GsecRoomSettings
import io.element.android.libraries.matrix.api.timeline.MatrixTimelineItem
import io.element.android.libraries.matrix.api.timeline.item.event.OtherState
import io.element.android.libraries.matrix.api.timeline.item.event.StateContent
import io.element.android.libraries.matrix.test.timeline.aMessageContent
import io.element.android.libraries.matrix.test.timeline.anEventTimelineItem
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runTest
import org.junit.Test

class GsecDisappearingMessagesTest {
    private fun message(id: String, ts: Long) = MatrixTimelineItem.Event(
        uniqueId = UniqueId(id),
        event = anEventTimelineItem(timestamp = ts, content = aMessageContent()),
    )

    private fun state(id: String, ts: Long, type: String = "m.room.retention") = MatrixTimelineItem.Event(
        uniqueId = UniqueId(id),
        event = anEventTimelineItem(timestamp = ts, content = StateContent("", OtherState.Custom(type, "{}"))),
    )

    @Test
    fun `only the gsec custom state is kept`() {
        val retention = state("r", 0, "org.matrix.msc1763.retention")
        val protection = state("p", 0, "eu.geopot.gsec.screen_protection")
        val foreign = state("f", 0, "com.example.whatever")
        val msg = message("m", 0)
        assertThat(listOf(retention, protection, foreign, msg).withoutForeignCustomState())
            .containsExactly(retention, protection, msg).inOrder()
    }

    @Test
    fun `off - nothing is hidden`() {
        val items = listOf(message("a", 0), message("b", 1))
        assertThat(items.withoutExpiredMessages(GsecRoomSettings(), nowMs = Long.MAX_VALUE / 2)).isEqualTo(items)
    }

    @Test
    fun `expired messages are hidden, state events and recent messages stay`() {
        val settings = GsecRoomSettings(retentionMaxLifetimeMs = GsecRetention.FIVE_MINUTES)
        val now = 1_000_000_000L
        val old = message("old", now - GsecRetention.FIVE_MINUTES - 1)
        val edge = message("edge", now - GsecRetention.FIVE_MINUTES)
        val recent = message("recent", now - 1_000)
        val oldState = state("state", now - GsecRetention.ONE_WEEK)
        val result = listOf(oldState, old, edge, recent).withoutExpiredMessages(settings, now)
        assertThat(result).containsExactly(oldState, edge, recent).inOrder()
    }

    @Test
    fun `a message disappears while the timeline is open`() = runTest {
        val start = 10_000_000L
        val item = message("m", start - GsecRetention.FIVE_MINUTES + 7_000)
        val settings = MutableStateFlow(GsecRoomSettings(retentionMaxLifetimeMs = GsecRetention.FIVE_MINUTES))
        flowOf(listOf<MatrixTimelineItem>(item))
            .hidingExpiredMessages(settings, clock = { start + currentTime })
            .test {
                assertThat(awaitItem()).containsExactly(item)
                advanceTimeBy(10_001)
                assertThat(awaitItem()).isEmpty()
                // Turning it off shows the (not yet purged) message again.
                settings.value = GsecRoomSettings()
                assertThat(awaitItem()).containsExactly(item)
                cancelAndIgnoreRemainingEvents()
            }
    }
}
