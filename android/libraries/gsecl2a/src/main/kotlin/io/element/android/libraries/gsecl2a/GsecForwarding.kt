/*
 * GSEC (R-2701, B3): forwarding a channel post with its source.
 *
 * The forwarded m.room.message keeps the original content (msgtype, body, media, …) and adds, inside the content (so
 * encrypted with the message):
 *   "eu.geopot.gsec.forwarded_from":{"event_id":"$p","room_id":"!c:geopot.eu","via":["geopot.eu"],"version":1}
 * For m.text / m.notice only, the body gets a readable footer (identical in every language, the dash is U+2014):
 *   "\n\n— <channel name>: https://geopot.eu/r/<room>/<event>?via=geopot.eu"
 * Media keep their body. Forwarding is still blocked by eu.geopot.gsec.no_forward {"enabled":true} (L2-12).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gsecl2a

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray

data class GsecForwardedFrom(
    val eventID: String,
    val roomID: String,
    val via: List<String>,
    val version: Int = CURRENT_VERSION,
) {
    val content: JsonObject
        get() = buildJsonObject {
            put("event_id", eventID)
            put("room_id", roomID)
            putJsonArray("via") { via.forEach { add(JsonPrimitive(it)) } }
            put("version", version)
        }

    val json: String get() = GsecJson.string(content)

    companion object {
        const val CURRENT_VERSION = 1
        const val KEY = "eu.geopot.gsec.forwarded_from"

        /** The source in a message content, null when it has none (or a broken one). */
        fun fromMessageContent(content: JsonObject?): GsecForwardedFrom? {
            val obj = content?.get(KEY) as? JsonObject ?: return null
            val version = GsecJson.int(obj["version"])?.takeIf { it >= 1 } ?: return null
            val eventID = GsecJson.str(obj["event_id"])?.takeIf { it.startsWith("$") } ?: return null
            val roomID = GsecJson.str(obj["room_id"])?.takeIf { it.startsWith("!") } ?: return null
            return GsecForwardedFrom(eventID, roomID, GsecJson.stringsIn(obj["via"]), version)
        }
    }
}

object GsecForwarding {
    private val textTypes = setOf("m.text", "m.notice")

    /** Keys of the original content that belong to the original room only (relations, edit payloads). */
    private val dropped = setOf("m.relates_to", "m.new_content")

    fun footer(channelName: String, link: String): String = "\n\n— $channelName: $link"

    private val footerPattern = Regex("\n\n— (.+): https://(?:www\\.)?geopot\\.eu/r/\\S+\\s*$")

    /** The channel name in a forwarded text's footer (when the receiver does not know the channel room). */
    fun channelNameFromFooter(body: String?): String? = body?.let { footerPattern.find(it)?.groupValues?.get(1) }

    /**
     * The content to send: [original] (the newest version of the post's content) with the source, and the footer for
     * text. [link] is the geopot.eu link of the post (GsecPermalinks.event).
     */
    fun forwardedContent(original: JsonObject, from: GsecForwardedFrom, channelName: String, link: String): JsonObject {
        val result = LinkedHashMap(original.filterKeys { it !in dropped })
        if (GsecJson.str(original["msgtype"]) in textTypes) {
            val body = GsecJson.str(original["body"]).orEmpty()
            result["body"] = JsonPrimitive(body + footer(channelName, link))
        }
        result[GsecForwardedFrom.KEY] = from.content
        return GsecJson.sorted(JsonObject(result)) as JsonObject
    }

    /** The content of the post as it reads now: the latest edit's m.new_content when there is one. */
    fun currentContent(originalContent: JsonObject, latestEditContent: JsonObject?): JsonObject {
        val newContent = latestEditContent?.get("m.new_content") as? JsonObject ?: return originalContent
        // Media edits replace the caption only: keep the original's media keys and add the new text.
        return JsonObject(originalContent.filterKeys { it !in dropped } + newContent)
    }
}
