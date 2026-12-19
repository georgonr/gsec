/*
 * GSEC (R-2612): the timeline as gsec shows it — cleared history hidden (also when the marker came from another device),
 * pagination blocked at the cutoff, custom names on senders, and what goes into the local search index.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2b.impl

import com.google.common.truth.Truth.assertThat
import io.element.android.features.gsecl2b.impl.search.TimelineIndexing
import io.element.android.libraries.matrix.api.core.EventId
import io.element.android.libraries.matrix.api.core.UniqueId
import io.element.android.libraries.matrix.api.core.UserId
import io.element.android.libraries.matrix.api.media.ImageInfo
import io.element.android.libraries.matrix.api.media.MediaSource
import io.element.android.libraries.matrix.api.timeline.MatrixTimelineItem
import io.element.android.libraries.matrix.api.timeline.Timeline
import io.element.android.libraries.matrix.api.timeline.item.event.EventContent
import io.element.android.libraries.matrix.api.timeline.item.event.ImageMessageType
import io.element.android.libraries.matrix.api.timeline.item.event.ProfileDetails
import io.element.android.libraries.matrix.api.timeline.item.event.RedactedContent
import io.element.android.libraries.matrix.api.timeline.item.event.UnableToDecryptContent
import io.element.android.libraries.matrix.api.timeline.item.virtual.VirtualTimelineItem
import io.element.android.libraries.matrix.test.timeline.aMessageContent
import io.element.android.libraries.matrix.test.timeline.aProfileDetails
import io.element.android.libraries.matrix.test.timeline.anEventTimelineItem
import io.element.android.libraries.gsecl2b.contacts.GsecNicknameEntry
import io.element.android.libraries.gsecl2b.contacts.GsecNicknameMap
import io.element.android.libraries.gsecl2b.history.HistoryClearedMarker
import io.element.android.libraries.gsecl2b.search.IndexedMessageKind
import io.element.android.libraries.gsecl2b.search.SearchIndexFeeder
import org.junit.Test

private val BOB = UserId("@bob:geopot.eu")

private fun event(id: String, ts: Long, content: EventContent = aMessageContent("sprava $id"), sender: UserId = BOB) =
    MatrixTimelineItem.Event(UniqueId(id), anEventTimelineItem(eventId = EventId(id), timestamp = ts, content = content, sender = sender))

private fun virtual(id: String, item: VirtualTimelineItem) = MatrixTimelineItem.Virtual(UniqueId(id), item)

class TimelineTransformsTest {
    private val marker = HistoryClearedMarker(1_000, "\$cut")

    @Test
    fun clearedHistoryIsHiddenAndPaginationStops() {
        val items = listOf(
            virtual("loading", VirtualTimelineItem.LoadingIndicator(Timeline.PaginationDirection.BACKWARDS, 0)),
            virtual("day1", VirtualTimelineItem.DayDivider(500)),
            event("\$old", 500),
            event("\$cut", 1_000),
            virtual("read", VirtualTimelineItem.ReadMarker),
            virtual("day2", VirtualTimelineItem.DayDivider(2_000)),
            event("\$new", 2_000),
        )
        val (visible, reaches) = TimelineTransforms.hideCleared(items, marker)
        assertThat(reaches).isTrue()
        assertThat(visible.map { (it as? MatrixTimelineItem.Event)?.eventId?.value ?: (it as MatrixTimelineItem.Virtual).uniqueId.value })
            .containsExactly("read", "day2", "\$new").inOrder()
    }

    @Test
    fun withoutMarkerNothingChanges() {
        val items = listOf(event("\$a", 1), event("\$b", 2))
        assertThat(TimelineTransforms.hideCleared(items, null)).isEqualTo(items to false)
        // Only newer events loaded: paginating back is still allowed (it will reach the cutoff and stop there).
        assertThat(TimelineTransforms.hideCleared(listOf(event("\$n", 5_000)), marker).second).isFalse()
    }

    @Test
    fun customNamesReplaceTheSenderName() {
        val names = GsecNicknameMap(mapOf(BOB.value to GsecNicknameEntry("Bobko", 1)))
        val seen = mutableListOf<Pair<String, String>>()
        val items = listOf(
            MatrixTimelineItem.Event(UniqueId("1"), anEventTimelineItem(sender = BOB, senderProfile = aProfileDetails(displayName = "Bob Novák"))),
            MatrixTimelineItem.Event(UniqueId("2"), anEventTimelineItem(sender = UserId("@eva:geopot.eu"), senderProfile = aProfileDetails(displayName = "Eva"))),
        )
        val result = TimelineTransforms.withNicknames(items, names) { original, userId -> seen += original to userId }
        assertThat(((result[0] as MatrixTimelineItem.Event).event.senderProfile as ProfileDetails.Ready).displayName).isEqualTo("Bobko")
        assertThat(((result[1] as MatrixTimelineItem.Event).event.senderProfile as ProfileDetails.Ready).displayName).isEqualTo("Eva")
        assertThat(seen).containsExactly("Bob Novák" to BOB.value)
        // A restored name (tombstone) changes nothing.
        val restored = GsecNicknameMap(mapOf(BOB.value to GsecNicknameEntry(null, 2)))
        assertThat(TimelineTransforms.withNicknames(items, restored)).isEqualTo(items)
    }

    @Test
    fun indexingTakesDecryptedTextAndCaptionsAndRemovesRedactions() {
        val image = aMessageContent(
            messageType = ImageMessageType(
                filename = "vylet-tatry.jpg", caption = null, formattedCaption = null,
                source = MediaSource("mxc://x/y"), info = ImageInfo(null, null, null, null, null, null, null),
            )
        )
        val items = listOf(
            event("\$t", 10, aMessageContent("Čakám ťa")),
            event("\$i", 11, image),
            event("\$r", 12, RedactedContent(threadInfo = null)),
            event("\$u", 13, UnableToDecryptContent(UnableToDecryptContent.Data.Unknown, threadInfo = null)),
            virtual("day", VirtualTimelineItem.DayDivider(0)),
        )
        val feed = TimelineIndexing.feedItems("!r:geopot.eu", "Rodina", items) { userId, original -> if (userId == BOB.value) "Bobko" else original.orEmpty() }
        assertThat(feed).hasSize(3)
        val text = (feed[0] as SearchIndexFeeder.Item.Message).message
        assertThat(text.body).isEqualTo("Čakám ťa")
        assertThat(text.senderName).isEqualTo("Bobko")
        assertThat(text.roomName).isEqualTo("Rodina")
        assertThat((feed[1] as SearchIndexFeeder.Item.Message).message.kind).isEqualTo(IndexedMessageKind.IMAGE)
        assertThat((feed[1] as SearchIndexFeeder.Item.Message).message.body).isEqualTo("vylet-tatry.jpg")
        assertThat(feed[2]).isEqualTo(SearchIndexFeeder.Item.Removed("\$r"))
    }
}
