/*
 * GSEC (R-2612, L2-05): topics seen in a group, remembered on the device so that a topic stays a tab after its root
 * scrolled out of the loaded timeline (iOS GsecRoomsRegistry). Only room IDs, event IDs, titles and counters of rooms
 * this account is in — the same data the SDK store already holds.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.impl.rooms

import android.content.Context
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import io.element.android.libraries.di.SessionScope
import io.element.android.libraries.di.annotations.ApplicationContext
import io.element.android.libraries.matrix.api.MatrixClient
import io.element.android.libraries.gsecl2a.GsecJson
import io.element.android.libraries.gsecl2a.GsecTopic
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.put

interface GsecTopicsStore {
    fun topics(roomId: String): List<GsecTopic>
    fun store(roomId: String, topics: List<GsecTopic>)
}

class InMemoryGsecTopicsStore : GsecTopicsStore {
    private val map = mutableMapOf<String, List<GsecTopic>>()
    override fun topics(roomId: String) = map[roomId].orEmpty()
    override fun store(roomId: String, topics: List<GsecTopic>) {
        map[roomId] = topics
    }
}

@SingleIn(SessionScope::class)
@Inject
class PrefsGsecTopicsStore(
    matrixClient: MatrixClient,
    @ApplicationContext context: Context,
) : GsecTopicsStore {
    private val prefs = context.getSharedPreferences("gsec_topics_${matrixClient.sessionId.value.hashCode()}", Context.MODE_PRIVATE)

    override fun topics(roomId: String): List<GsecTopic> {
        val raw = prefs.getString(roomId, null) ?: return emptyList()
        val array = runCatching { Json.parseToJsonElement(raw).jsonArray }.getOrNull() ?: return emptyList()
        return array.mapNotNull { element ->
            val o = element as? JsonObject ?: return@mapNotNull null
            GsecTopic(
                rootEventID = GsecJson.str(o["root"]) ?: return@mapNotNull null,
                title = GsecJson.str(o["title"]) ?: return@mapNotNull null,
                closedByAuthor = GsecJson.bool(o["closed"]) ?: false,
                senderID = GsecJson.str(o["sender"]).orEmpty(),
                createdAt = GsecJson.long(o["created"]) ?: 0,
                replyCount = GsecJson.int(o["replies"]) ?: 0,
                lastActivity = GsecJson.long(o["activity"]) ?: 0,
            )
        }
    }

    override fun store(roomId: String, topics: List<GsecTopic>) {
        val array: JsonArray = buildJsonArray {
            for (topic in topics) {
                add(
                    buildJsonObject {
                        put("root", topic.rootEventID)
                        put("title", topic.title)
                        put("closed", topic.closedByAuthor)
                        put("sender", topic.senderID)
                        put("created", topic.createdAt)
                        put("replies", topic.replyCount)
                        put("activity", topic.lastActivity)
                    }
                )
            }
        }
        prefs.edit().putString(roomId, array.toString()).apply()
    }
}
