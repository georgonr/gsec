/*
 * GSEC (EDITIONS, b4): notices that are never shown in a room: the key cards and channel shares the full edition
 * sends (m.notice with a body prefix and an extra content key). Both editions hide them; only the full edition acts
 * on them (features/lora). Formerly in libraries/gseccore (GsecLoRaEvents / GsecLoRaCardFilter), which now delegate
 * here, so the play edition needs no part of gseccore.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import java.util.concurrent.ConcurrentHashMap

object GsecHiddenNotices {
    const val CARD_KEY = "eu.geopot.gsec.meshcore_card"
    const val CHANNEL_KEY = "eu.geopot.gsec.meshcore_channel"
    const val BODY_PREFIX = "📡 gsec LoRa"

    private val json = Json { ignoreUnknownKeys = true }

    /** An m.notice whose body starts with [BODY_PREFIX] and that carries a card or channel key. */
    fun isHiddenEvent(eventJson: String?): Boolean {
        if (!mayContainKey(eventJson)) return false
        val content = contentOf(eventJson) ?: return false
        val body = (content["body"] as? JsonPrimitive)?.contentOrNull.orEmpty()
        val msgtype = (content["msgtype"] as? JsonPrimitive)?.contentOrNull
        return msgtype == "m.notice" && body.startsWith(BODY_PREFIX) && (content.containsKey(CARD_KEY) || content.containsKey(CHANNEL_KEY))
    }

    /** Cheap pre-check before parsing a whole event. */
    fun mayContainKey(eventJson: String?): Boolean = eventJson != null && (eventJson.contains(CARD_KEY) || eventJson.contains(CHANNEL_KEY))

    /** The `content` of a full event JSON, or the JSON itself when it is already a content object. */
    fun contentOf(eventJson: String?): JsonObject? {
        val root = eventJson?.let { runCatching { json.parseToJsonElement(it).jsonObject }.getOrNull() } ?: return null
        return (root["content"] as? JsonObject) ?: root
    }

    /** Room list: a hidden card is never the preview. */
    fun isCard(isNotice: Boolean, body: String?): Boolean = isNotice && body != null && body.startsWith(BODY_PREFIX)

    /** A card counted as an unread message must not light the unread dot: one card is taken off the count. */
    fun unreadMessagesCount(count: Long, latestIsIncomingCard: Boolean): Long =
        if (latestIsIncomingCard && count > 0) count - 1 else count

    /**
     * The last preview of each room that was not a card, so a card that became the latest event leaves the previous
     * message in the room list. Only what this process saw; otherwise the preview stays empty (as on iOS).
     */
    class Previews<T : Any> {
        private val previews = ConcurrentHashMap<String, T>()

        fun remember(roomId: String, preview: T) {
            previews[roomId] = preview
        }

        fun lastVisible(roomId: String): T? = previews[roomId]
    }
}
