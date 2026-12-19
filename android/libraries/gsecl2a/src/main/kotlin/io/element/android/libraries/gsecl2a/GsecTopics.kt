/*
 * GSEC (R-2612, L2-04): topics — port of gsec-ios GsecRooms TopicCodec (+ the pure parts of TopicsModel).
 *
 * A group with `eu.geopot.gsec.topics` {"enabled":true} shows its topics as tabs. A topic is a thread: its root is an
 * m.room.message (m.text) with the readable body "📌 <title>" and `eu.geopot.gsec.topic` {"title","closed"}. Renaming
 * and closing by the topic's author are standard m.replace edits of the root (body "🔒 <title>" when closed). Admins
 * (who may send state) can close any topic: its root event ID is listed in `closed` of the `eu.geopot.gsec.topics`
 * state (IDs only, no titles). Replies are ordinary thread replies.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gsecl2a

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject

data class GsecTopicsState(
    val enabled: Boolean,
    /** Topics closed by an admin (root event IDs). */
    val closed: List<String> = emptyList(),
) {
    val content: JsonObject
        get() = buildJsonObject {
            put("enabled", enabled)
            if (closed.isNotEmpty()) putJsonArray("closed") { closed.forEach { add(JsonPrimitive(it)) } }
        }

    val json: String get() = GsecJson.string(content)

    fun settingClosed(isClosed: Boolean, rootEventID: String): GsecTopicsState {
        val list = closed.filter { it != rootEventID }
        return copy(closed = if (isClosed) list + rootEventID else list)
    }

    companion object {
        fun fromContent(content: JsonObject): GsecTopicsState = GsecTopicsState(
            enabled = GsecJson.bool(content["enabled"]) ?: false,
            closed = GsecJson.stringsIn(content["closed"]).filter { it.startsWith("$") },
        )

        /** Never null: a missing or unreadable state means "off". */
        fun fromJson(json: String?): GsecTopicsState = fromContent(GsecJson.obj(json) ?: JsonObject(emptyMap()))
    }
}

/** Timestamps are epoch milliseconds. */
data class GsecTopic(
    val rootEventID: String,
    val title: String,
    /** Closed by its author (edit of the root). */
    val closedByAuthor: Boolean = false,
    /** Closed by an admin (`closed` list of the topics state). */
    val closedByAdmin: Boolean = false,
    val senderID: String,
    val createdAt: Long,
    val replyCount: Int = 0,
    val lastActivity: Long = createdAt,
) {
    val isClosed: Boolean get() = closedByAuthor || closedByAdmin
}

data class GsecTopicFields(val title: String, val closed: Boolean)

object GsecTopicCodec {
    const val OPEN_PREFIX = "📌 "
    const val CLOSED_PREFIX = "🔒 "
    const val MAX_TITLE_LENGTH = 80

    fun normalizedTitle(title: String): String = title.singleLineDroppingEmpty().trimSpaces().prefixCodePoints(MAX_TITLE_LENGTH)

    fun body(title: String, closed: Boolean): String = (if (closed) CLOSED_PREFIX else OPEN_PREFIX) + title

    private fun topicObject(title: String, closed: Boolean) = buildJsonObject {
        put("title", title)
        put("closed", closed)
    }

    /** The root message of a new topic. */
    fun rootContent(title: String): JsonObject {
        val normalized = normalizedTitle(title)
        return buildJsonObject {
            put("msgtype", "m.text")
            put("body", body(normalized, false))
            put(GsecRoomsEventType.TOPIC_KEY, topicObject(normalized, false))
        }
    }

    /** An m.replace edit of the root: rename and/or close / reopen. */
    fun editContent(rootEventID: String, title: String, closed: Boolean): JsonObject {
        val normalized = normalizedTitle(title)
        return buildJsonObject {
            put("msgtype", "m.text")
            put("body", "* " + body(normalized, closed))
            putJsonObject("m.new_content") {
                put("msgtype", "m.text")
                put("body", body(normalized, closed))
                put(GsecRoomsEventType.TOPIC_KEY, topicObject(normalized, closed))
            }
            putJsonObject("m.relates_to") {
                put("rel_type", "m.replace")
                put("event_id", rootEventID)
            }
        }
    }

    /** Title and closed flag of a root message: from its latest edit if any, else from the original; null = no topic. */
    fun parse(originalEventJSON: String?, latestEditEventJSON: String?): GsecTopicFields? {
        val original = GsecJson.contentOfEvent(originalEventJSON) ?: return null
        val base = topicFields(original) ?: return null
        val newContent = GsecJson.contentOfEvent(latestEditEventJSON)?.get("m.new_content") as? JsonObject
        return newContent?.let(::topicFields) ?: base
    }

    fun topicFields(content: JsonObject): GsecTopicFields? {
        val topic = content[GsecRoomsEventType.TOPIC_KEY] as? JsonObject ?: return null
        val title = GsecJson.str(topic["title"]) ?: return null
        val normalized = normalizedTitle(title)
        if (normalized.isEmpty()) return null
        return GsecTopicFields(normalized, GsecJson.bool(topic["closed"]) ?: false)
    }
}

/** A topic root seen in the room timeline. */
data class GsecTopicObservation(
    val rootEventID: String,
    val senderID: String,
    val timestamp: Long,
    val title: String,
    val closed: Boolean,
    val replyCount: Int = 0,
    val latestReplyAt: Long? = null,
) {
    companion object {
        /** From a timeline item: original event JSON, latest edit JSON and the thread summary. */
        fun parse(
            rootEventID: String,
            senderID: String,
            timestamp: Long,
            originalEventJSON: String?,
            latestEditEventJSON: String?,
            replyCount: Int,
            latestReplyAt: Long?,
        ): GsecTopicObservation? {
            val fields = GsecTopicCodec.parse(originalEventJSON, latestEditEventJSON) ?: return null
            return GsecTopicObservation(rootEventID, senderID, timestamp, fields.title, fields.closed, replyCount, latestReplyAt)
        }
    }
}

object GsecTopicMerge {
    /**
     * Merges what the timeline shows now into the topics known before (cache): a topic stays a tab even after its
     * root scrolled out of the loaded timeline; newer observations win; admin-closed comes from the state.
     */
    fun merge(known: List<GsecTopic>, observed: List<GsecTopicObservation>, state: GsecTopicsState): List<GsecTopic> {
        val byID = LinkedHashMap<String, GsecTopic>()
        known.forEach { byID[it.rootEventID] = it }
        for (observation in observed) {
            val existing = byID[observation.rootEventID]
                ?: GsecTopic(observation.rootEventID, observation.title, senderID = observation.senderID, createdAt = observation.timestamp)
            byID[observation.rootEventID] = existing.copy(
                title = observation.title,
                closedByAuthor = observation.closed,
                senderID = observation.senderID,
                createdAt = observation.timestamp,
                replyCount = maxOf(observation.replyCount, 0),
                lastActivity = maxOf(observation.latestReplyAt ?: observation.timestamp, observation.timestamp),
            )
        }
        val closed = state.closed.toSet()
        return byID.values.map { it.copy(closedByAdmin = it.rootEventID in closed) }.sortedWith(tabOrder)
    }

    /** Open topics first, most recently active first; closed topics at the end. */
    val tabOrder: Comparator<GsecTopic> = compareBy<GsecTopic> { it.isClosed }
        .thenByDescending { it.lastActivity }
        .thenBy { it.rootEventID }
}

/** GSEC (R-2701): one chip of the topic bar above a group's timeline. */
sealed interface GsecTopicTab {
    /** "All": the whole group timeline (every topic's root with its thread summary and the other messages). */
    data object All : GsecTopicTab

    data class Topic(val topic: GsecTopic) : GsecTopicTab

    /** Shows / hides the closed topics. */
    data class ClosedToggle(val closedCount: Int, val showingClosed: Boolean) : GsecTopicTab

    data object New : GsecTopicTab
}

object GsecTopicTabs {
    /**
     * The chips in order, as iOS GsecTopicsBar: "All" first (the group timeline, selected while it is shown), the
     * topics in tab order (closed ones only when [showClosed]), the closed toggle when any is closed, "+".
     */
    fun tabs(topics: List<GsecTopic>, showClosed: Boolean): List<GsecTopicTab> = buildList {
        add(GsecTopicTab.All)
        topics.sortedWith(GsecTopicMerge.tabOrder).filter { showClosed || !it.isClosed }.forEach { add(GsecTopicTab.Topic(it)) }
        val closedCount = topics.count { it.isClosed }
        if (closedCount > 0) add(GsecTopicTab.ClosedToggle(closedCount, showClosed))
        add(GsecTopicTab.New)
    }

    /** "All" is the selected tab on the group timeline; a topic's own thread screen has no topic bar. */
    fun isSelected(tab: GsecTopicTab, threadRootEventID: String?): Boolean = when (tab) {
        GsecTopicTab.All -> threadRootEventID == null
        is GsecTopicTab.Topic -> tab.topic.rootEventID == threadRootEventID
        else -> false
    }
}
