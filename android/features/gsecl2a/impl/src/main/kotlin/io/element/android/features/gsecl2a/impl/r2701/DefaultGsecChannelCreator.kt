/*
 * GSEC (R-2701): channel creation for other features (the announcements channel of a new community).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.impl.r2701

import dev.zacsweers.metro.ContributesBinding
import io.element.android.features.gsecl2a.api.GsecChannelCreator
import io.element.android.features.gsecl2a.api.R
import io.element.android.features.gsecl2a.impl.rooms.GsecChannelCreationFlow
import io.element.android.features.gsecl2a.impl.rooms.GsecChannelCreationResult
import io.element.android.libraries.di.SessionScope
import io.element.android.libraries.matrix.api.MatrixClient
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.room.gsec.l2a.GsecL2aMatrixService
import io.element.android.libraries.gsecl2a.GsecChannelAccess
import io.element.android.libraries.gsecl2a.GsecChannelCreationRequest
import io.element.android.services.toolbox.api.strings.StringProvider

@ContributesBinding(SessionScope::class)
class DefaultGsecChannelCreator(
    private val matrixClient: MatrixClient,
    private val service: GsecL2aMatrixService,
    private val stringProvider: StringProvider,
) : GsecChannelCreator {
    override suspend fun createChannel(
        name: String,
        topic: String,
        isPublic: Boolean,
        aliasLocalPart: String,
        communitySpaceId: RoomId?,
    ): Result<RoomId> {
        val request = GsecChannelCreationRequest(
            name = name,
            topic = topic,
            access = if (isPublic) GsecChannelAccess.PUBLIC_LINK else GsecChannelAccess.INVITE_ONLY,
            aliasLocalPart = aliasLocalPart,
            creatorUserID = matrixClient.sessionId.value,
            communitySpaceID = communitySpaceId?.value,
        )
        return when (
            val result = GsecChannelCreationFlow.create(
                request = request,
                service = service,
                discussionName = stringProvider.getString(R.string.gsec_channel_discussion_room_name, request.trimmedName),
                discussionTopic = stringProvider.getString(R.string.gsec_channel_discussion_room_topic, request.trimmedName),
            )
        ) {
            is GsecChannelCreationResult.Created -> Result.success(result.channelRoomId)
            else -> Result.failure(IllegalStateException("Channel not created: $result"))
        }
    }
}
