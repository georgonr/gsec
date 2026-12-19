/*
 * GSEC (D96)
 */
package io.element.android.appnav.room.joined

import com.google.common.truth.Truth.assertThat
import io.element.android.libraries.matrix.api.core.RoomId
import org.junit.Test

class GsecScreenshotNotifierTest {
    @Test
    fun `at most one screenshot notice per 10 s per room`() {
        val room = RoomId("!gsec-rate:example.org")
        val other = RoomId("!gsec-other:example.org")
        assertThat(GsecScreenshotNotifier.tryAcquire(room, nowMs = 100_000)).isTrue()
        assertThat(GsecScreenshotNotifier.tryAcquire(room, nowMs = 105_000)).isFalse()
        assertThat(GsecScreenshotNotifier.tryAcquire(other, nowMs = 105_000)).isTrue()
        assertThat(GsecScreenshotNotifier.tryAcquire(room, nowMs = 110_000)).isTrue()
    }
}
