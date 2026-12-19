/*
 * GSEC (R-2701-UX, C/H): help URLs.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gsecl2a

import com.google.common.truth.Truth.assertThat
import org.junit.Test

class GsecHelpTest {
    @Test
    fun `urls are always the English documentation`() {
        assertThat(GsecHelp.indexUrl()).isEqualTo("https://geopot.eu/docs/en/")
        assertThat(GsecHelp.topicUrl("calls")).isEqualTo("https://geopot.eu/docs/en/calls")
        assertThat(GsecHelp.topicUrl("threads")).isEqualTo("https://geopot.eu/docs/en/threads")
    }

    @Test
    fun `all topics of the spec are listed once`() {
        assertThat(GsecHelp.TOPICS).hasSize(19)
        assertThat(GsecHelp.TOPICS.toSet()).hasSize(GsecHelp.TOPICS.size)
        assertThat(GsecHelp.TOPICS.first()).isEqualTo("first-steps")
        assertThat(GsecHelp.TOPICS.last()).isEqualTo("changelog")
        assertThat(GsecHelp.TOPICS).containsAtLeast("calls", "threads", "screen-protection", "desktop-web")
    }
}
