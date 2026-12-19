/*
 * GSEC (A-PUSH)
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.pushproviders.gsecpush

import com.google.common.truth.Truth.assertThat
import io.element.android.libraries.matrix.api.core.EventId
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.pushproviders.api.PushData
import org.junit.Test

class GsecPushParserTest {
    private val parser = GsecPushParser()

    @Test
    fun `a Matrix push-gateway body gives the same PushData as UnifiedPush`() {
        val body = """
            {"notification":{"event_id":"${'$'}Rqnc-F-dvnEYJTyHq_iKxU2bZ1CI92-kuZq3a5lr5Zg","room_id":"!aRoomId:domain",
            "counts":{"unread":3},"prio":"high","devices":[{"app_id":"eu.geopot.gsec","pushkey":"k","data":{}}]}}
        """.trimIndent()
        assertThat(parser.parse(body, "cs")).isEqualTo(
            PushData(
                eventId = EventId("\$Rqnc-F-dvnEYJTyHq_iKxU2bZ1CI92-kuZq3a5lr5Zg"),
                roomId = RoomId("!aRoomId:domain"),
                unread = 3,
                clientSecret = "cs",
            )
        )
    }

    @Test
    fun `the diagnostic push of the troubleshooter is parsed`() {
        val body = """{"notification":{"event_id":"${'$'}THIS_IS_A_FAKE_EVENT_ID","room_id":"!room:domain","devices":[]}}"""
        assertThat(parser.parse(body, "cs")?.eventId?.value).isEqualTo("\$THIS_IS_A_FAKE_EVENT_ID")
    }

    @Test
    fun `invalid bodies give null`() {
        assertThat(parser.parse("", "cs")).isNull()
        assertThat(parser.parse("{}", "cs")).isNull()
        assertThat(parser.parse("""{"notification":{"room_id":"!r:d"}}""", "cs")).isNull()
    }
}
