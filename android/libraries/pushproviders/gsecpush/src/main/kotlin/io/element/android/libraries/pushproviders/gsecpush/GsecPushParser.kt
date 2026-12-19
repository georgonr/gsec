/*
 * GSEC (A-PUSH): the `message` of an ntfy "message" line is the exact JSON body the homeserver posted to the push
 * gateway (format event_id_only), i.e. what a UnifiedPush distributor delivers as bytes. Parsed like
 * UnifiedPushParser does (same JSON shape, same PushData).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.pushproviders.gsecpush

import dev.zacsweers.metro.Inject
import io.element.android.libraries.matrix.api.core.EventId
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.pushproviders.api.PushData
import io.element.android.libraries.core.extensions.runCatchingExceptions
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

@Serializable
internal data class GsecPushGatewayBody(
    val notification: GsecPushGatewayNotification? = null,
)

@Serializable
internal data class GsecPushGatewayNotification(
    @SerialName("event_id") val eventId: String? = null,
    @SerialName("room_id") val roomId: String? = null,
    @SerialName("counts") val counts: GsecPushGatewayCounts? = null,
    @SerialName("prio") val prio: String? = null,
)

@Serializable
internal data class GsecPushGatewayCounts(
    @SerialName("unread") val unread: Int? = null,
)

@Inject
class GsecPushParser {
    private val json = Json { ignoreUnknownKeys = true }

    fun parse(body: String, clientSecret: String): PushData? {
        val notification = runCatchingExceptions { json.decodeFromString<GsecPushGatewayBody>(body) }.getOrNull()?.notification ?: return null
        val eventId = notification.eventId ?: return null
        val roomId = notification.roomId ?: return null
        return runCatchingExceptions {
            PushData(
                eventId = EventId(eventId),
                roomId = RoomId(roomId),
                unread = notification.counts?.unread,
                clientSecret = clientSecret,
            )
        }.getOrNull()
    }
}
