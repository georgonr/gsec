/*
 * GSEC (R-2612, L2-19): wire formats of the custom contact names — port of iOS GsecContacts/Model/GsecNicknameCodec.swift.
 *
 * 1. Account data `eu.geopot.gsec.private_store` (NOT end-to-end encrypted, the server can read it) holds only where the
 *    names are: {"version":1,"room_id":"!…:geopot.eu","created_ts":<ms>}. No names, no user IDs.
 * 2. The names live in a private room with the user as its only member, encrypted from creation. Each change sends the
 *    whole map as one Megolm-encrypted `m.room.message`:
 *      {"msgtype":"m.notice","body":"gSec: private settings (contact names) …",          ← neutral, never a name
 *       "eu.geopot.gsec.nicknames":{"version":1,
 *                                  "names":{"@u:geopot.eu":{"name":"Janko","ts":<ms>},"@v:geopot.eu":{"ts":<ms>}},
 *                                  "updated_ts":<ms>}}
 *    A plain string value ("@u:geopot.eu":"Janko") is accepted too and gets `updated_ts` as its time.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gsecl2b.contacts

import io.element.android.libraries.gsecl2b.common.GsecJson
import io.element.android.libraries.gsecl2b.common.asBoolean
import io.element.android.libraries.gsecl2b.common.asLong
import io.element.android.libraries.gsecl2b.common.asObject
import io.element.android.libraries.gsecl2b.common.asString
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

object GsecContactsEventType {
    /** Global account data: the private room's ID. */
    const val PRIVATE_STORE = "eu.geopot.gsec.private_store"

    /** The field in the encrypted m.room.message that carries the map. */
    const val NICKNAMES_FIELD = "eu.geopot.gsec.nicknames"
    const val ROOM_MESSAGE = "m.room.message"
}

data class GsecPrivateStoreRecord(val roomId: String, val createdTimestamp: Long) {
    /** The account data content: version, room ID and creation time — nothing else. */
    fun encoded(): String = GsecJson.stringify(
        GsecJson.obj("version" to CURRENT_VERSION, "room_id" to roomId, "created_ts" to createdTimestamp)
    )

    companion object {
        const val CURRENT_VERSION = 1

        fun decode(json: String?): GsecPrivateStoreRecord? {
            val obj = GsecJson.obj(json) ?: return null
            val roomId = obj["room_id"].asString()?.takeIf { it.startsWith("!") } ?: return null
            return GsecPrivateStoreRecord(roomId, obj["created_ts"].asLong() ?: 0L)
        }

        /** Two devices created a room at the same time: everyone keeps the oldest (then the smaller room ID). */
        fun winner(lhs: GsecPrivateStoreRecord, rhs: GsecPrivateStoreRecord): GsecPrivateStoreRecord {
            if (lhs.createdTimestamp != rhs.createdTimestamp) return if (lhs.createdTimestamp < rhs.createdTimestamp) lhs else rhs
            return if (lhs.roomId <= rhs.roomId) lhs else rhs
        }
    }
}

object GsecNicknameCodec {
    const val CURRENT_VERSION = 1

    /** The `m.room.message` content to send (encrypted by the room) for the given map. [noticeBody] never names anyone. */
    fun messageContentJson(map: GsecNicknameMap, noticeBody: String): String = GsecJson.stringify(
        JsonObject(
            mapOf(
                "msgtype" to JsonPrimitive("m.notice"),
                "body" to JsonPrimitive(noticeBody),
                GsecContactsEventType.NICKNAMES_FIELD to payload(map),
            )
        )
    )

    internal fun payload(map: GsecNicknameMap): JsonObject {
        val names = map.entries.mapValues { (_, entry) ->
            GsecJson.obj("ts" to entry.timestamp, "name" to entry.name)
        }
        return JsonObject(
            mapOf(
                "version" to JsonPrimitive(CURRENT_VERSION),
                "names" to JsonObject(names),
                "updated_ts" to JsonPrimitive(map.updatedTimestamp),
            )
        )
    }

    /**
     * The map in an event's `content` JSON, or in a whole event JSON (`{"type":…,"sender":…,"content":{…}}`, as the
     * timeline's original JSON). When [ownUserId] is given and the event names a sender, it must be that user: only the
     * user's own devices write the private room.
     */
    fun decode(json: String?, ownUserId: String? = null): GsecNicknameMap? {
        var obj = GsecJson.obj(json) ?: return null
        val content = obj["content"].asObject()
        if (content != null) {
            val sender = obj["sender"].asString()
            if (ownUserId != null && sender != null && sender != ownUserId) return null
            val type = obj["type"].asString()
            if (type != null && type != GsecContactsEventType.ROOM_MESSAGE) return null
            obj = content
        }
        return decodePayload(obj[GsecContactsEventType.NICKNAMES_FIELD].asObject())
    }

    internal fun decodePayload(payload: JsonObject?): GsecNicknameMap? {
        payload ?: return null
        val names = payload["names"].asObject() ?: return null
        val updated = payload["updated_ts"].asLong() ?: 0L
        val entries = mutableMapOf<String, GsecNicknameEntry>()
        for ((userId, value) in names) {
            val plain = value.asString()
            if (plain != null) {
                entries[userId] = GsecNicknameEntry(GsecNicknameValidation.normalized(plain), updated)
                continue
            }
            val entry = value.asObject() ?: continue
            entries[userId] = GsecNicknameEntry(
                name = entry["name"].asString()?.let(GsecNicknameValidation::normalized),
                timestamp = entry["ts"].asLong() ?: updated,
            )
        }
        return GsecNicknameMap(entries)
    }
}

/** Local copy (this device only, never sent anywhere). */
data class GsecNicknameLocalCopy(
    val map: GsecNicknameMap = GsecNicknameMap.EMPTY,
    /** Local edits not yet confirmed in the private room. */
    val needsPublish: Boolean = false,
    /** The last known private room (for hiding it from the room list before the account data synced). */
    val roomId: String? = null,
) {
    fun encoded(): String = GsecJson.stringify(
        JsonObject(
            buildMap {
                put("version", JsonPrimitive(1))
                put("map", GsecNicknameCodec.payload(map))
                put("needs_publish", JsonPrimitive(needsPublish))
                roomId?.let { put("room_id", JsonPrimitive(it)) }
            }
        )
    )

    companion object {
        fun decode(text: String?): GsecNicknameLocalCopy? {
            val obj = GsecJson.obj(text) ?: return null
            val payload = obj["map"].asObject() ?: return null
            return GsecNicknameLocalCopy(
                map = GsecNicknameCodec.decodePayload(payload) ?: GsecNicknameMap.EMPTY,
                needsPublish = obj["needs_publish"].asBoolean() ?: false,
                roomId = obj["room_id"].asString(),
            )
        }
    }
}
