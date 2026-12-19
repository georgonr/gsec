/*
 * GSEC (R-2701): the "All" tab of the topic bar.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gsecl2a

import com.google.common.truth.Truth.assertThat
import org.junit.Test

class GsecTopicTabsTest {
    private val open = GsecTopic(rootEventID = "\$a", title = "A", senderID = "@u:x", createdAt = 1, lastActivity = 10)
    private val newer = GsecTopic(rootEventID = "\$b", title = "B", senderID = "@u:x", createdAt = 2, lastActivity = 20)
    private val closed = GsecTopic(rootEventID = "\$c", title = "C", senderID = "@u:x", createdAt = 3, closedByAdmin = true)

    @Test
    fun `all comes first, then topics in tab order, then the closed toggle and new`() {
        assertThat(GsecTopicTabs.tabs(listOf(open, closed, newer), showClosed = false)).containsExactly(
            GsecTopicTab.All,
            GsecTopicTab.Topic(newer),
            GsecTopicTab.Topic(open),
            GsecTopicTab.ClosedToggle(1, false),
            GsecTopicTab.New,
        ).inOrder()
    }

    @Test
    fun `closed topics are listed when shown`() {
        assertThat(GsecTopicTabs.tabs(listOf(open, closed), showClosed = true)).containsExactly(
            GsecTopicTab.All,
            GsecTopicTab.Topic(open),
            GsecTopicTab.Topic(closed),
            GsecTopicTab.ClosedToggle(1, true),
            GsecTopicTab.New,
        ).inOrder()
    }

    @Test
    fun `without topics there is still the all tab and new`() {
        assertThat(GsecTopicTabs.tabs(emptyList(), showClosed = false)).containsExactly(GsecTopicTab.All, GsecTopicTab.New).inOrder()
    }

    @Test
    fun `all is selected on the group timeline`() {
        assertThat(GsecTopicTabs.isSelected(GsecTopicTab.All, null)).isTrue()
        assertThat(GsecTopicTabs.isSelected(GsecTopicTab.All, "\$a")).isFalse()
        assertThat(GsecTopicTabs.isSelected(GsecTopicTab.Topic(open), null)).isFalse()
        assertThat(GsecTopicTabs.isSelected(GsecTopicTab.Topic(open), "\$a")).isTrue()
        assertThat(GsecTopicTabs.isSelected(GsecTopicTab.New, null)).isFalse()
    }
}
