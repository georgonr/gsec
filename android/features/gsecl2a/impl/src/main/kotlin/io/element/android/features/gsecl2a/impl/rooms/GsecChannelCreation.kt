/*
 * GSEC (R-2612, L2-02): creating a channel = channel room + discussion room restricted to the channel's members +
 * `eu.geopot.gsec.channel` in the channel + `eu.geopot.gsec.channel_discussion` in the discussion room (as iOS
 * GsecChannelCreationFlow). Both rooms are end-to-end encrypted from creation.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.impl.rooms

import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.room.gsec.l2a.GsecL2aMatrixService
import io.element.android.libraries.gsecl2a.GsecChannelCreationRequest
import io.element.android.libraries.gsecl2a.GsecChannelDiscussionState
import io.element.android.libraries.gsecl2a.GsecChannelSpecs
import io.element.android.libraries.gsecl2a.GsecChannelState
import io.element.android.libraries.gsecl2a.GsecChannelValidationError
import io.element.android.libraries.gsecl2a.GsecRoomsEventType

sealed interface GsecChannelCreationResult {
    data class Created(val channelRoomId: RoomId, val discussionRoomId: RoomId) : GsecChannelCreationResult
    data class Invalid(val errors: List<GsecChannelValidationError>) : GsecChannelCreationResult
    data object ChannelRoomFailed : GsecChannelCreationResult
    data object DiscussionRoomFailed : GsecChannelCreationResult
    data object LinkingFailed : GsecChannelCreationResult
}

object GsecChannelCreationFlow {
    suspend fun create(
        request: GsecChannelCreationRequest,
        service: GsecL2aMatrixService,
        discussionName: String,
        discussionTopic: String,
    ): GsecChannelCreationResult {
        val errors = GsecChannelSpecs.validate(request)
        if (errors.isNotEmpty()) return GsecChannelCreationResult.Invalid(errors)
        val channelId = service.createRoom(GsecChannelSpecs.channelRoom(request)).getOrNull()
            ?: return GsecChannelCreationResult.ChannelRoomFailed
        val discussionId = service.createRoom(GsecChannelSpecs.discussionRoom(request, channelId.value, discussionName, discussionTopic)).getOrNull()
            ?: return GsecChannelCreationResult.DiscussionRoomFailed
        val via = listOf(request.serverName)
        val linked1 = service.sendState(
            channelId,
            GsecRoomsEventType.CHANNEL,
            GsecChannelState(discussionRoomID = discussionId.value, via = via).json,
        ).isSuccess
        val linked2 = service.sendState(
            discussionId,
            GsecRoomsEventType.CHANNEL_DISCUSSION,
            GsecChannelDiscussionState(channelRoomID = channelId.value, via = via).json,
        ).isSuccess
        if (!linked1 || !linked2) return GsecChannelCreationResult.LinkingFailed
        return GsecChannelCreationResult.Created(channelId, discussionId)
    }
}
