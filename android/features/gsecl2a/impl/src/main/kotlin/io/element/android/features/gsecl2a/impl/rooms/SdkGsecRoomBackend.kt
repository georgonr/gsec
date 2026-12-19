/*
 * GSEC (R-2612): GsecRoomBackend on top of the Matrix client (raw state / sends through GsecL2aMatrixService).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.impl.rooms

import io.element.android.libraries.matrix.api.MatrixClient
import io.element.android.libraries.matrix.api.core.EventId
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.core.toRoomIdOrAlias
import io.element.android.libraries.matrix.api.room.JoinedRoom
import io.element.android.libraries.matrix.api.room.gsec.l2a.GsecL2aMatrixService
import io.element.android.libraries.matrix.api.timeline.MatrixTimelineItem
import io.element.android.libraries.matrix.api.timeline.Timeline
import io.element.android.libraries.matrix.api.timeline.item.EventThreadInfo
import io.element.android.libraries.matrix.api.timeline.item.event.EventTimelineItem
import io.element.android.libraries.matrix.api.timeline.item.event.MessageContent
import io.element.android.libraries.gsecl2a.GsecReactionCount
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

class SdkGsecRoomBackend(
    private val room: JoinedRoom,
    private val matrixClient: MatrixClient,
    private val service: GsecL2aMatrixService,
) : GsecRoomBackend {
    override val roomId: RoomId = room.roomId
    override val ownUserId: String = matrixClient.sessionId.value

    override fun stateFlow(roomId: RoomId, eventType: String): Flow<String?> = service.stateContentFlow(roomId, eventType)

    override suspend fun sendMessage(roomId: RoomId, contentJson: String): Result<EventId> = service.sendMessage(roomId, contentJson)

    override suspend fun sendState(roomId: RoomId, eventType: String, contentJson: String): Result<Unit> =
        service.sendState(roomId, eventType, contentJson)

    override suspend fun ensureJoined(roomId: RoomId, via: List<String>): Boolean {
        matrixClient.getJoinedRoom(roomId)?.let {
            it.destroy()
            return true
        }
        return matrixClient.joinRoomByIdOrAlias(roomId.toRoomIdOrAlias(), via).isSuccess
    }

    override fun messages(roomId: RoomId): Flow<List<GsecTimelineMessage>> =
        if (roomId == room.roomId) {
            room.liveTimeline.messages()
        } else {
            channelFlow {
                val other = matrixClient.getJoinedRoom(roomId) ?: return@channelFlow
                try {
                    launch { other.liveTimeline.messages().collect { send(it) } }
                    // Some history, so that older posts show their comments too.
                    repeat(HISTORY_PAGES) { other.liveTimeline.paginate(Timeline.PaginationDirection.BACKWARDS) }
                    awaitCancellation()
                } finally {
                    other.destroy()
                }
            }
        }

    private fun Timeline.messages(): Flow<List<GsecTimelineMessage>> = timelineItems.map { items ->
        items.mapNotNull { (it as? MatrixTimelineItem.Event)?.event?.toGsecMessage(ownUserId) }
    }

    private companion object {
        const val HISTORY_PAGES = 5
    }
}

internal fun EventTimelineItem.toGsecMessage(ownUserId: String): GsecTimelineMessage? {
    val eventId = eventId ?: return null
    val message = content as? MessageContent ?: return null
    val summary = (message.threadInfo as? EventThreadInfo.ThreadRoot)?.summary
    return GsecTimelineMessage(
        eventId = eventId.value,
        senderId = sender.value,
        timestamp = timestamp,
        body = message.body,
        originalJson = { timelineItemDebugInfoProvider().originalJson },
        latestEditJson = { timelineItemDebugInfoProvider().latestEditedJson },
        replyCount = summary?.numberOfReplies?.toInt() ?: 0,
        latestReplyAt = summary?.latestEvent?.dataOrNull()?.timestamp,
        reactions = reactions.map { reaction ->
            GsecReactionCount(key = reaction.key, count = reaction.senders.size, includesMe = reaction.senders.any { it.senderId.value == ownUserId })
        },
    )
}
