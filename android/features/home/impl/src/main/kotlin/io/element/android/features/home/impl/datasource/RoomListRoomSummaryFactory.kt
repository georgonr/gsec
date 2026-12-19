/*
 * Copyright (c) 2025 Element Creations Ltd.
 * Copyright 2024, 2025 New Vector Ltd.
 *
 * SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
 * Please see LICENSE files in the repository root for full details.
 */

package io.element.android.features.home.impl.datasource

import io.element.android.features.gsecl2b.api.GsecL2bService

import dev.zacsweers.metro.Inject
import io.element.android.features.home.impl.model.LatestEvent
import io.element.android.features.home.impl.model.RoomListRoomSummary
import io.element.android.features.home.impl.model.RoomSummaryDisplayType
import io.element.android.libraries.core.extensions.orEmpty
import io.element.android.libraries.dateformatter.api.DateFormatter
import io.element.android.libraries.dateformatter.api.DateFormatterMode
import io.element.android.libraries.designsystem.components.avatar.AvatarSize
import io.element.android.libraries.eventformatter.api.RoomLatestEventFormatter
import io.element.android.libraries.matrix.api.room.CallIntentConsensus
import io.element.android.libraries.matrix.api.room.CurrentUserMembership
import io.element.android.libraries.matrix.api.room.RoomInfo
import io.element.android.libraries.matrix.api.roomlist.LatestEventValue
import io.element.android.libraries.matrix.api.roomlist.RoomSummary
import io.element.android.libraries.matrix.api.timeline.item.event.MessageContent
import io.element.android.libraries.matrix.api.timeline.item.event.NoticeMessageType
import io.element.android.libraries.core.GsecHiddenNotices
import io.element.android.libraries.matrix.ui.model.dmUserStatus
import io.element.android.libraries.matrix.ui.model.getAvatarData
import io.element.android.libraries.matrix.ui.model.toInviteSender
import io.element.android.libraries.matrix.api.room.gsec.GsecRoomSettingsService
import kotlinx.collections.immutable.toImmutableList

@Inject
class RoomListRoomSummaryFactory(
    private val dateFormatter: DateFormatter,
    private val roomLatestEventFormatter: RoomLatestEventFormatter,
    // GSEC (D95)
    private val gsecRoomSettingsService: GsecRoomSettingsService,
    // GSEC (R-2612): custom DM names (L2-19), "History cleared" preview (L2-18)
    private val gsecL2bService: GsecL2bService,
) {
    fun create(roomSummary: RoomSummary): RoomListRoomSummary {
        val roomInfo = roomSummary.info
        val avatarData = roomInfo.getAvatarData(size = AvatarSize.RoomListItem)
        // GSEC (LORA-PHASE2, spec §18 D1): a hidden LoRa card is never the preview (the last visible one stays, or
        // none) and never an unread message.
        val latest = roomSummary.latestEvent
        val isCard = latest.isGsecLoRaCard()
        val latestIsIncomingCard = isCard && latest is LatestEventValue.Remote && !latest.isOwn
        val previousVisible = if (isCard) visiblePreviews.lastVisible(roomSummary.roomId.value) else null
        val previewTimestamp = if (isCard) previousVisible?.timestamp else roomSummary.latestEventTimestamp
        val latestEvent = if (isCard) {
            previousVisible?.event ?: LatestEvent.None
        } else {
            computeVisibleLatestEvent(roomSummary, roomInfo).also { event ->
                if (latest is LatestEventValue.Local || latest is LatestEventValue.Remote) {
                    visiblePreviews.remember(roomSummary.roomId.value, VisiblePreview(event, roomSummary.latestEventTimestamp))
                }
            }
        }
        return RoomListRoomSummary(
            id = roomSummary.roomId.value,
            roomId = roomSummary.roomId,
            name = gsecL2bService.roomName(roomInfo) ?: roomInfo.name,
            numberOfUnreadMessages = GsecHiddenNotices.unreadMessagesCount(roomInfo.numUnreadMessages, latestIsIncomingCard),
            numberOfUnreadMentions = roomInfo.numUnreadMentions,
            numberOfUnreadNotifications = roomInfo.numUnreadNotifications,
            isMarkedUnread = roomInfo.isMarkedUnread,
            timestamp = dateFormatter.format(
                timestamp = previewTimestamp,
                mode = DateFormatterMode.TimeOrDate,
                useRelative = true,
            ),
            latestEvent = latestEvent,
            avatarData = avatarData,
            userDefinedNotificationMode = roomInfo.userDefinedNotificationMode,
            hasRoomCall = roomInfo.hasRoomCall,
            activeCallIntent = when (val consensus = roomInfo.activeCallIntentConsensus) {
                is CallIntentConsensus.Full -> consensus.callIntent
                is CallIntentConsensus.Partial -> consensus.callIntent
                CallIntentConsensus.None -> null
            },
            isDirect = roomInfo.isDirect,
            isFavorite = roomInfo.isFavorite,
            inviteSender = roomInfo.inviter?.toInviteSender(),
            isDm = roomInfo.isDm,
            canonicalAlias = roomInfo.canonicalAlias,
            displayType = when (roomInfo.currentUserMembership) {
                CurrentUserMembership.INVITED -> {
                    RoomSummaryDisplayType.INVITE
                }
                CurrentUserMembership.KNOCKED -> {
                    RoomSummaryDisplayType.KNOCKED
                }
                else -> {
                    RoomSummaryDisplayType.ROOM
                }
            },
            heroes = roomInfo.heroes.map { user ->
                user.getAvatarData(size = AvatarSize.RoomListItem)
            }.toImmutableList(),
            isTombstoned = roomInfo.successorRoom != null,
            isSpace = roomInfo.isSpace,
            dmUserStatus = roomInfo.dmUserStatus(),
        )
    }

    // GSEC (D95): no preview of a message that disappeared (best effort: checked when the room list updates).
    private fun computeVisibleLatestEvent(roomSummary: RoomSummary, roomInfo: RoomInfo): LatestEvent {
        gsecL2bService.roomListPreviewOverride(roomSummary.roomId, roomSummary.latestEventTimestamp)?.let { return LatestEvent.Synced(content = it) }
        val expired = gsecRoomSettingsService.cachedSettings(roomSummary.roomId)
            .isExpired(originServerTs = roomSummary.latestEventTimestamp ?: Long.MAX_VALUE, nowMs = System.currentTimeMillis())
        return if (expired) LatestEvent.None else computeLatestEvent(roomSummary.latestEvent, roomInfo.hasOnlyTwoMembers())
    }

    private fun LatestEventValue.isGsecLoRaCard(): Boolean {
        val content = when (this) {
            is LatestEventValue.Remote -> content
            is LatestEventValue.Local -> content
            else -> return false
        }
        val notice = (content as? MessageContent)?.type as? NoticeMessageType
        return GsecHiddenNotices.isCard(isNotice = notice != null, body = notice?.body)
    }

    private fun RoomInfo.hasOnlyTwoMembers(): Boolean {
        return isDm || activeMembersCount <= 2
    }

    /** GSEC (LORA-PHASE2, §18 D1): the last preview that was not a hidden card. */
    data class VisiblePreview(val event: LatestEvent, val timestamp: Long?)

    companion object {
        /** Process-wide, like iOS: only what this process saw; after a restart a card preview is empty. */
        private val visiblePreviews = GsecHiddenNotices.Previews<VisiblePreview>()
    }

    private fun computeLatestEvent(latestEvent: LatestEventValue, dm: Boolean): LatestEvent {
        return when (latestEvent) {
            is LatestEventValue.None -> {
                LatestEvent.None
            }
            is LatestEventValue.Local -> {
                if (latestEvent.isSending) {
                    val content = roomLatestEventFormatter.format(latestEvent, dm).orEmpty()
                    LatestEvent.Sending(
                        content = content,
                    )
                } else {
                    LatestEvent.Error
                }
            }
            is LatestEventValue.Remote -> {
                val content = roomLatestEventFormatter.format(latestEvent, dm).orEmpty()
                LatestEvent.Synced(
                    content = content,
                )
            }
            is LatestEventValue.RoomInvite -> LatestEvent.None
        }
    }
}
