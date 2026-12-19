/*
 * GSEC (LORA-PHASE2): the Matrix key card (spec §8, format v1 unchanged) and the phase-1 channel share. Both are
 * m.room.message m.notice with an extra key; both are hidden in the timeline (before an item is made). Only the card is
 * still sent and accepted (in an encrypted DM); channel shares are no longer sent and never added automatically (§6):
 *
 *   {"msgtype":"m.notice","body":"📡 gsec LoRa (gSecCore)",
 *    "eu.geopot.gsec.meshcore_card":{"v":1,"pubkey":"<64 hex>","name":"<radio name>","user_id":"<sender mxid>"}}
 *   {"msgtype":"m.notice","body":"📡 gsec LoRa channel: <name>",
 *    "eu.geopot.gsec.meshcore_channel":{"v":1,"name":"<name>","secret":"<32 hex>"}}
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import io.element.android.libraries.core.GsecHiddenNotices
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject

data class MeshCoreCard(val pubkeyHex: String, val name: String, val userId: String)

data class MeshCoreChannel(val name: String, val secretHex: String)

/** A card / channel event as found in a timeline (full event JSON). */
data class RoomEventInfo(val sender: String?, val originServerTs: Long?)

object GsecLoRaEvents {
    // GSEC (EDITIONS, b4): the hiding rules live in libraries/core (GsecHiddenNotices), shared with the play edition
    const val CARD_KEY = GsecHiddenNotices.CARD_KEY
    const val CHANNEL_KEY = GsecHiddenNotices.CHANNEL_KEY
    const val CARD_BODY = "📡 gsec LoRa (gSecCore)"
    const val BODY_PREFIX = GsecHiddenNotices.BODY_PREFIX
    const val VERSION = 1

    private val json = Json { ignoreUnknownKeys = true }

    fun cardContent(card: MeshCoreCard): String = buildJsonObject {
        put("msgtype", "m.notice")
        put("body", CARD_BODY)
        putJsonObject(CARD_KEY) {
            put("v", VERSION)
            put("pubkey", card.pubkeyHex.lowercase())
            put("name", card.name)
            put("user_id", card.userId)
        }
    }.toString()

    /**
     * §8 point 1: an m.notice whose body starts with "📡 gsec LoRa" and that carries the card or channel key is never
     * shown. [eventJson] may be the full event or only its content.
     */
    fun isHiddenEvent(eventJson: String?): Boolean = GsecHiddenNotices.isHiddenEvent(eventJson)

    /** Cheap pre-check before parsing a whole event. */
    fun mayContainLoRaKey(eventJson: String?): Boolean = GsecHiddenNotices.mayContainKey(eventJson)

    private fun parseObject(s: String?): JsonObject? = s?.let { runCatching { json.parseToJsonElement(it).jsonObject }.getOrNull() }

    /** The `content` of a full event JSON, or the JSON itself when it is already a content object. */
    private fun contentOf(eventJson: String?): JsonObject? {
        val root = parseObject(eventJson) ?: return null
        return (root["content"] as? JsonObject) ?: root
    }

    fun eventInfo(eventJson: String?): RoomEventInfo {
        val root = parseObject(eventJson)
        return RoomEventInfo(
            sender = (root?.get("sender") as? JsonPrimitive)?.contentOrNull,
            originServerTs = (root?.get("origin_server_ts") as? JsonPrimitive)?.longOrNull,
        )
    }

    /** A structurally valid card (v 1, 64-hex key, user id), or null. The key is returned in lowercase. */
    fun parseCard(eventJson: String?): MeshCoreCard? {
        val obj = contentOf(eventJson)?.get(CARD_KEY) as? JsonObject ?: return null
        if ((obj["v"] as? JsonPrimitive)?.intOrNull != VERSION) return null
        val pubkey = (obj["pubkey"] as? JsonPrimitive)?.contentOrNull?.lowercase() ?: return null
        if (!Hex.isLowerHex(pubkey, 64)) return null
        val userId = (obj["user_id"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() } ?: return null
        val name = (obj["name"] as? JsonPrimitive)?.contentOrNull.orEmpty()
        return MeshCoreCard(pubkey, Utf8.truncate(name, GSecCoreProtocol.MAX_NAME_BYTES), userId)
    }
}

/** §8 point 2 acceptance rules. */
object LoRaEventRules {
    /**
     * A card is accepted only in an encrypted DM (≤ 2 active members), from its own user (sender == card.user_id), not
     * from me, and only when it is newer (origin_server_ts) than the card we have for that key.
     */
    fun acceptCard(
        card: MeshCoreCard,
        sender: String,
        me: String,
        roomEncrypted: Boolean,
        originServerTs: Long,
        knownTs: Long?,
        isDirect: Boolean = true,
    ): Boolean = roomEncrypted && isDirect && sender == card.userId && sender != me && Hex.isLowerHex(card.pubkeyHex, 64) &&
        (knownTs == null || originServerTs > knownTs)

}
