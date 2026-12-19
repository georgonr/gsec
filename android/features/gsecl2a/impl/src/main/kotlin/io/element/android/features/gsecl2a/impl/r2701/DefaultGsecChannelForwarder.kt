/*
 * GSEC (R-2701, B3): forwarding the posts of a channel with their source — the original content (newest edit) +
 * eu.geopot.gsec.forwarded_from, and the footer for text. Sent as m.room.message, encrypted in E2EE rooms. Still blocked
 * by no_forward (L2-12).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.impl.r2701

import dev.zacsweers.metro.ContributesBinding
import io.element.android.features.gsecl2a.api.GsecChannelForwarder
import io.element.android.features.gsecl2a.api.GsecNoForwardService
import io.element.android.libraries.di.RoomScope
import io.element.android.libraries.matrix.api.core.EventId
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.permalink.GsecPermalinks
import io.element.android.libraries.matrix.api.room.CreateTimelineParams
import io.element.android.libraries.matrix.api.room.JoinedRoom
import io.element.android.libraries.matrix.api.room.gsec.l2a.GsecL2aMatrixService
import io.element.android.libraries.matrix.api.timeline.MatrixTimelineItem
import io.element.android.libraries.gsecl2a.GsecChannelState
import io.element.android.libraries.gsecl2a.GsecForwardedFrom
import io.element.android.libraries.gsecl2a.GsecForwarding
import io.element.android.libraries.gsecl2a.GsecJson
import io.element.android.libraries.gsecl2a.GsecRoomsEventType
import io.element.android.libraries.gsecl2a.GsecRoomsText
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeout

@ContributesBinding(RoomScope::class)
class DefaultGsecChannelForwarder(
    private val room: JoinedRoom,
    private val service: GsecL2aMatrixService,
    private val noForward: GsecNoForwardService,
) : GsecChannelForwarder {
    private fun channel(): GsecChannelState? = GsecChannelState.fromJson(service.cachedStateContent(room.roomId, GsecRoomsEventType.CHANNEL))

    override suspend fun isChannel(): Boolean = channel() != null

    override suspend fun forward(eventIds: List<EventId>, toRoomIds: List<RoomId>): Result<Unit> = runCatching {
        check(!noForward.isEnabledNow(room.roomId)) { "Forwarding is off in this channel" }
        val via = channel()?.via?.ifEmpty { null } ?: listOfNotNull(GsecRoomsText.serverName(room.sessionId.value) ?: "geopot.eu")
        val name = room.info().name ?: room.roomId.value
        val contents = eventIds.map { eventId ->
            val current = currentContent(eventId)
            val from = GsecForwardedFrom(eventID = eventId.value, roomID = room.roomId.value, via = via)
            GsecJson.string(GsecForwarding.forwardedContent(current, from, name, GsecPermalinks.event(room.roomId.value, eventId.value, via)))
        }
        for (target in toRoomIds) {
            for (content in contents) service.sendMessage(target, content).getOrThrow()
        }
    }

    /** The post's content as it reads now (the original JSON is decrypted in E2EE rooms). */
    private suspend fun currentContent(eventId: EventId): kotlinx.serialization.json.JsonObject {
        val timeline = room.createTimeline(CreateTimelineParams.Focused(eventId)).getOrThrow()
        return try {
            val item = withTimeout(TIMEOUT_MS) {
                timeline.timelineItems.first { items -> items.any { (it as? MatrixTimelineItem.Event)?.eventId == eventId } }
                    .firstNotNullOf { (it as? MatrixTimelineItem.Event)?.takeIf { event -> event.eventId == eventId } }
            }
            val debugInfo = item.event.timelineItemDebugInfoProvider()
            val original = GsecJson.obj(debugInfo.originalJson) ?: error("No content")
            check(GsecJson.str(original["type"]) in setOf(null, "m.room.message")) { "Only messages are forwarded" }
            GsecForwarding.currentContent(GsecJson.contentOfEvent(debugInfo.originalJson)!!, GsecJson.contentOfEvent(debugInfo.latestEditedJson))
        } finally {
            timeline.close()
        }
    }

    private companion object {
        const val TIMEOUT_MS = 10_000L
    }
}
