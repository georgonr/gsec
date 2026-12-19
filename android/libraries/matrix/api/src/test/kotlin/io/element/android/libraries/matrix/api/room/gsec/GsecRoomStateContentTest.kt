/*
 * GSEC (D95, D96)
 */
package io.element.android.libraries.matrix.api.room.gsec

import com.google.common.truth.Truth.assertThat
import org.junit.Test

class GsecRoomStateContentTest {
    @Test
    fun `retention content`() {
        assertThat(GsecRoomStateContent.retentionContent(300_000)).isEqualTo("""{"max_lifetime":300000}""")
        assertThat(GsecRoomStateContent.retentionContent(null)).isEqualTo("{}")
    }

    @Test
    fun `retention parsing`() {
        assertThat(GsecRoomStateContent.retentionMaxLifetime("""{"max_lifetime":604800000}""")).isEqualTo(604_800_000L)
        assertThat(GsecRoomStateContent.retentionMaxLifetime("{}")).isNull()
        assertThat(GsecRoomStateContent.retentionMaxLifetime("""{"max_lifetime":0}""")).isNull()
        assertThat(GsecRoomStateContent.retentionMaxLifetime("""{"max_lifetime":"x"}""")).isNull()
        assertThat(GsecRoomStateContent.retentionMaxLifetime("not json")).isNull()
        assertThat(GsecRoomStateContent.retentionMaxLifetime(null)).isNull()
    }

    @Test
    fun `screen protection`() {
        assertThat(GsecRoomStateContent.screenProtectionContent(true)).isEqualTo("""{"enabled":true}""")
        assertThat(GsecRoomStateContent.screenProtectionEnabled("""{"enabled":true}""")).isTrue()
        assertThat(GsecRoomStateContent.screenProtectionEnabled("""{"enabled":false}""")).isFalse()
        assertThat(GsecRoomStateContent.screenProtectionEnabled("{}")).isFalse()
    }

    @Test
    fun `screenshot notice and event content`() {
        assertThat(GsecRoomStateContent.screenshotNoticeContent("📸 Jana took a screenshot"))
            .isEqualTo("""{"msgtype":"m.notice","body":"📸 Jana took a screenshot","eu.geopot.gsec.screenshot":true}""")
        assertThat(GsecRoomStateContent.contentOfEvent("""{"type":"m.room.retention","content":{"max_lifetime":3600000}}"""))
            .isEqualTo("""{"max_lifetime":3600000}""")
    }

    @Test
    fun `expiry`() {
        val settings = GsecRoomSettings(retentionMaxLifetimeMs = 1000)
        assertThat(settings.isExpired(originServerTs = 0, nowMs = 1000)).isFalse()
        assertThat(settings.isExpired(originServerTs = 0, nowMs = 1001)).isTrue()
        assertThat(GsecRoomSettings().isExpired(originServerTs = 0, nowMs = Long.MAX_VALUE)).isFalse()
    }
}
