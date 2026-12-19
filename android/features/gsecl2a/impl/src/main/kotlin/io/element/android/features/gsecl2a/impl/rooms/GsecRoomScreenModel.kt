/*
 * GSEC (R-2612, L2-02 … L2-05): what the messages screen of one room knows about channels, discussion rooms and topic
 * tabs (port of iOS GsecRoomsScreenSession, GsecChannelFeed and GsecTopicsViewModel). The SDK side is behind
 * [GsecRoomBackend] (tested with a fake).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.impl.rooms

import io.element.android.libraries.matrix.api.core.EventId
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.permalink.GsecPermalinks
import io.element.android.libraries.gsecl2a.GsecChannelAnchor
import io.element.android.libraries.gsecl2a.GsecChannelDiscussionState
import io.element.android.libraries.gsecl2a.GsecChannelEvents
import io.element.android.libraries.gsecl2a.GsecChannelMerge
import io.element.android.libraries.gsecl2a.GsecChannelPostSummary
import io.element.android.libraries.gsecl2a.GsecChannelState
import io.element.android.libraries.gsecl2a.GsecJson
import io.element.android.libraries.gsecl2a.GsecReactionCount
import io.element.android.libraries.gsecl2a.GsecRoomsEventType
import io.element.android.libraries.gsecl2a.GsecRoomsText
import io.element.android.libraries.gsecl2a.GsecTopic
import io.element.android.libraries.gsecl2a.GsecTopicCodec
import io.element.android.libraries.gsecl2a.GsecTopicMerge
import io.element.android.libraries.gsecl2a.GsecTopicObservation
import io.element.android.libraries.gsecl2a.GsecTopicsState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** A message of a timeline, reduced to what channels and topics need. */
data class GsecTimelineMessage(
    val eventId: String,
    val senderId: String,
    val timestamp: Long,
    val body: String,
    val originalJson: () -> String?,
    val latestEditJson: () -> String?,
    val replyCount: Int,
    val latestReplyAt: Long?,
    val reactions: List<GsecReactionCount>,
)

interface GsecRoomBackend {
    val roomId: RoomId
    val ownUserId: String
    fun stateFlow(roomId: RoomId, eventType: String): Flow<String?>
    suspend fun sendMessage(roomId: RoomId, contentJson: String): Result<EventId>
    suspend fun sendState(roomId: RoomId, eventType: String, contentJson: String): Result<Unit>

    /** Joins the room if needed; true when the user is a member now. */
    suspend fun ensureJoined(roomId: RoomId, via: List<String>): Boolean

    /** The messages of a room's live timeline (loads some history). */
    fun messages(roomId: RoomId): Flow<List<GsecTimelineMessage>>
}

sealed interface GsecRoomKind {
    data object Plain : GsecRoomKind
    data class Channel(val state: GsecChannelState) : GsecRoomKind
    data class Discussion(val state: GsecChannelDiscussionState) : GsecRoomKind
    data class Group(val topics: GsecTopicsState) : GsecRoomKind
}

@OptIn(FlowPreview::class, ExperimentalCoroutinesApi::class)
class GsecRoomScreenModel(
    private val scope: CoroutineScope,
    private val backend: GsecRoomBackend,
    private val topicsStore: GsecTopicsStore,
    /** "💬 Comments on a post in %1$s: “%2$s”\n%3$s" localized. */
    private val anchorBody: (channelName: String, excerpt: String, link: String) -> String,
    private val debounceMs: Long = 200,
) {
    private val roomId get() = backend.roomId

    private val _kind = MutableStateFlow<GsecRoomKind>(GsecRoomKind.Plain)
    val kind: StateFlow<GsecRoomKind> = _kind.asStateFlow()

    private val _topics = MutableStateFlow(topicsStore.topics(roomId.value))
    val topics: StateFlow<List<GsecTopic>> = _topics.asStateFlow()

    private val _summaries = MutableStateFlow<Map<String, GsecChannelPostSummary>>(emptyMap())
    val summaries: StateFlow<Map<String, GsecChannelPostSummary>> = _summaries.asStateFlow()

    private var topicsJob: Job? = null
    private var discussionJob: Job? = null
    private var discussionRoomId: String? = null
    private var lastObserved: List<GsecTopicObservation> = emptyList()

    fun start() {
        scope.launch {
            combine(
                backend.stateFlow(roomId, GsecRoomsEventType.CHANNEL),
                backend.stateFlow(roomId, GsecRoomsEventType.CHANNEL_DISCUSSION),
                backend.stateFlow(roomId, GsecRoomsEventType.TOPICS),
            ) { channel, discussion, topics ->
                GsecChannelState.fromJson(channel)?.let { GsecRoomKind.Channel(it) }
                    ?: GsecChannelDiscussionState.fromJson(discussion)?.let { GsecRoomKind.Discussion(it) }
                    ?: GsecRoomKind.Group(GsecTopicsState.fromJson(topics))
            }.distinctUntilChanged().collect(::apply)
        }
    }

    private fun apply(kind: GsecRoomKind) {
        _kind.value = kind
        if (kind is GsecRoomKind.Group && kind.topics.enabled) {
            if (topicsJob == null) topicsJob = scope.launch { observeTopics() }
            recomputeTopics()
        } else {
            topicsJob?.cancel()
            topicsJob = null
        }
        val discussion = (kind as? GsecRoomKind.Channel)?.state?.discussionRoomID
        if (discussion != discussionRoomId) {
            discussionJob?.cancel()
            discussionRoomId = discussion
            discussionJob = discussion?.let { id ->
                val via = (kind as GsecRoomKind.Channel).state.via
                scope.launch { observeDiscussion(RoomId(id), via) }
            }
        }
    }

    // region Topics

    val topicsState: GsecTopicsState get() = (kind.value as? GsecRoomKind.Group)?.topics ?: GsecTopicsState(enabled = false)

    private suspend fun observeTopics() {
        backend.messages(roomId).debounce(debounceMs).collect { messages ->
            lastObserved = messages.mapNotNull { message ->
                if (!message.body.startsWith(GsecTopicCodec.OPEN_PREFIX) && !message.body.startsWith(GsecTopicCodec.CLOSED_PREFIX)) {
                    return@mapNotNull null
                }
                GsecTopicObservation.parse(
                    rootEventID = message.eventId,
                    senderID = message.senderId,
                    timestamp = message.timestamp,
                    originalEventJSON = message.originalJson(),
                    latestEditEventJSON = message.latestEditJson(),
                    replyCount = message.replyCount,
                    latestReplyAt = message.latestReplyAt,
                )
            }
            recomputeTopics()
        }
    }

    private fun recomputeTopics() {
        val merged = GsecTopicMerge.merge(topicsStore.topics(roomId.value), lastObserved, topicsState)
        topicsStore.store(roomId.value, merged)
        _topics.value = merged
    }

    fun canRename(topic: GsecTopic) = topic.senderID == backend.ownUserId

    fun canToggleClosed(topic: GsecTopic, canManage: Boolean): Boolean =
        if (topic.closedByAdmin) canManage else canRename(topic) || canManage

    suspend fun createTopic(title: String): Result<EventId> {
        val normalized = GsecTopicCodec.normalizedTitle(title)
        if (normalized.isEmpty()) return Result.failure(IllegalArgumentException("empty title"))
        return backend.sendMessage(roomId, GsecJson.string(GsecTopicCodec.rootContent(normalized))).onSuccess { eventId ->
            val topic = GsecTopic(rootEventID = eventId.value, title = normalized, senderID = backend.ownUserId, createdAt = System.currentTimeMillis())
            topicsStore.store(roomId.value, topicsStore.topics(roomId.value) + topic)
            recomputeTopics()
        }
    }

    suspend fun renameTopic(topic: GsecTopic, title: String): Result<Unit> {
        val normalized = GsecTopicCodec.normalizedTitle(title)
        if (normalized.isEmpty()) return Result.failure(IllegalArgumentException("empty title"))
        return backend.sendMessage(roomId, GsecJson.string(GsecTopicCodec.editContent(topic.rootEventID, normalized, topic.closedByAuthor))).map { }
    }

    /** The author closes by editing the root; an admin by listing the root in the topics state. */
    suspend fun setClosed(topic: GsecTopic, closed: Boolean, canManage: Boolean): Result<Unit> = when {
        topic.senderID == backend.ownUserId && !topic.closedByAdmin ->
            backend.sendMessage(roomId, GsecJson.string(GsecTopicCodec.editContent(topic.rootEventID, topic.title, closed))).map { }
        canManage -> {
            val newState = topicsState.settingClosed(closed, topic.rootEventID)
            backend.sendState(roomId, GsecRoomsEventType.TOPICS, newState.json)
        }
        else -> Result.failure(IllegalStateException("not allowed"))
    }

    suspend fun setTopicsEnabled(enabled: Boolean): Result<Unit> =
        backend.sendState(roomId, GsecRoomsEventType.TOPICS, topicsState.copy(enabled = enabled).json)

    // endregion

    // region Channel

    private suspend fun observeDiscussion(discussion: RoomId, via: List<String>) {
        if (!backend.ensureJoined(discussion, via)) return
        backend.messages(discussion).debounce(debounceMs).collect { messages ->
            val anchors = messages.mapNotNull { message ->
                if (!message.body.startsWith("💬")) return@mapNotNull null
                GsecChannelAnchor.parse(
                    eventID = message.eventId,
                    eventJSON = message.originalJson(),
                    timestamp = message.timestamp,
                    replyCount = message.replyCount,
                    reactions = message.reactions,
                )
            }
            val merged = GsecChannelMerge.summaries(anchors, roomId.value)
            // Keep anchors created here that the timeline has not delivered yet.
            _summaries.value = _summaries.value.filterValues { it.anchorEventID != null } + merged
        }
    }

    fun summary(postEventId: String): GsecChannelPostSummary = _summaries.value[postEventId] ?: GsecChannelPostSummary.empty

    /**
     * The anchor of a channel post in the discussion room — sent (by the first commenter) when there is none yet.
     * Returns the discussion room and the anchor to open as a thread.
     */
    suspend fun anchorFor(postEventId: String, postBody: String, channelName: String): Pair<RoomId, EventId>? {
        val channel = (kind.value as? GsecRoomKind.Channel)?.state ?: return null
        val discussion = channel.discussionRoomID?.let(::RoomId) ?: return null
        _summaries.value[postEventId]?.anchorEventID?.let { return discussion to EventId(it) }
        if (!backend.ensureJoined(discussion, channel.via)) return null
        _summaries.value[postEventId]?.anchorEventID?.let { return discussion to EventId(it) }
        val via = channel.via.ifEmpty { listOfNotNull(GsecRoomsText.serverName(backend.ownUserId)) }
        val link = GsecPermalinks.event(roomId.value, postEventId, via)
        val body = anchorBody(channelName, GsecRoomsText.excerpt(postBody), link)
        val content: JsonObject = GsecChannelEvents.anchorContent(postEventId, roomId.value, body)
        val eventId = backend.sendMessage(discussion, GsecJson.string(content)).getOrNull() ?: return null
        _summaries.value += postEventId to summary(postEventId).copy(anchorEventID = eventId.value)
        return discussion to eventId
    }

    // endregion
}

/** Adds the thread relation to a message content sent inside a thread (checklists in topics). */
fun JsonObject.inThread(rootEventId: String?): JsonObject {
    if (rootEventId == null) return this
    return JsonObject(
        this + ("m.relates_to" to buildJsonObject {
            put("rel_type", "m.thread")
            put("event_id", rootEventId)
            put("is_falling_back", true)
            put("m.in_reply_to", buildJsonObject { put("event_id", rootEventId) })
        })
    )
}
