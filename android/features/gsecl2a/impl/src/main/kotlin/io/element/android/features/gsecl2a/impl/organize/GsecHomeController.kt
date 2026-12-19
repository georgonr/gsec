/*
 * GSEC (R-2612, L2-10, L2-11): session-wide state of the home screen additions — folders and the pinned Saved row.
 * The SDK has no observer for custom global account data, so the account data is re-read from the local store
 * (filled by the sync) every 30 s while the room list is shown and after every write (same as iOS).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.impl.organize

import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import io.element.android.features.gsecl2a.api.GsecSavedMessagesService
import io.element.android.libraries.di.SessionScope
import io.element.android.libraries.matrix.api.MatrixClient
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.room.CurrentUserMembership
import io.element.android.libraries.matrix.api.room.RoomNotificationMode
import io.element.android.libraries.matrix.api.room.gsec.l2a.GsecL2aMatrixService
import io.element.android.libraries.matrix.api.roomlist.RoomSummary
import io.element.android.libraries.gsecl2a.GsecChannelState
import io.element.android.libraries.gsecl2a.GsecChatInfo
import io.element.android.libraries.gsecl2a.GsecOrganizeEventType
import io.element.android.libraries.gsecl2a.GsecRoomsEventType
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.util.concurrent.ConcurrentHashMap

/** Maps the room list summaries to what the folder rules need (spaces, invites and tombstoned rooms are left out). */
internal fun RoomSummary.toGsecChatInfo(): GsecChatInfo? {
    if (info.isSpace || info.successorRoom != null) return null
    return GsecChatInfo(
        id = roomId.value,
        name = info.name ?: roomId.value,
        kind = if (info.isDirect) GsecChatInfo.Kind.DIRECT else GsecChatInfo.Kind.GROUP,
        isUnread = info.numUnreadNotifications > 0 || info.numUnreadMentions > 0 || info.isMarkedUnread,
        isMuted = info.userDefinedNotificationMode == RoomNotificationMode.MUTE,
        isJoined = info.currentUserMembership == CurrentUserMembership.JOINED,
    )
}

@SingleIn(SessionScope::class)
@Inject
class GsecHomeController(
    private val matrixClient: MatrixClient,
    private val matrixService: GsecL2aMatrixService,
    val saved: GsecSavedMessagesService,
) {
    private val scope = matrixClient.sessionCoroutineScope
    val folders = GsecFoldersModel(scope) { json ->
        matrixService.setAccountData(GsecOrganizeEventType.FOLDERS, json).isSuccess
    }

    private val _joinedRoomIds = MutableStateFlow<Set<String>>(emptySet())
    val joinedRoomIds: StateFlow<Set<String>> = _joinedRoomIds.asStateFlow()

    private val watchedChannels = ConcurrentHashMap.newKeySet<String>()
    private val _channelIds = MutableStateFlow<Set<String>>(emptySet())

    /** GSEC (NAV b71): the rooms with `eu.geopot.gsec.channel` state (the "Channels" tab, room kind icons). */
    val channelIds: StateFlow<Set<String>> = _channelIds.asStateFlow()
    private var started = false

    fun start() {
        if (started) return
        started = true
        scope.launch {
            matrixClient.roomListService.allRooms.summaries.collect { summaries ->
                val chats = summaries.mapNotNull { it.toGsecChatInfo() }
                _joinedRoomIds.value = chats.filter { it.isJoined }.mapTo(HashSet()) { it.id }
                folders.updateChats(chats)
                watchChannelsIfNeeded()
            }
        }
        scope.launch { saved.savedRoomId.collect { folders.savedRoomId = it?.value } }
        scope.launch { _channelIds.collect { folders.setChannelIds(it) } }
    }

    /** GSEC (NAV b71): the last state content known on this device, without a request (room kind icons). */
    fun cachedState(roomId: RoomId, eventType: String): String? = matrixService.cachedStateContent(roomId, eventType)

    suspend fun refresh() {
        folders.applyRemote(matrixService.accountData(GsecOrganizeEventType.FOLDERS))
        saved.refresh()
        watchChannelsIfNeeded()
    }

    /**
     * Which rooms are channels (`eu.geopot.gsec.channel` state). GSEC (NAV b71): always, as on iPhone
     * (detectsAllChannels) — the "Channels" tab lists all channels, not only those of a channel folder.
     */
    private fun watchChannelsIfNeeded() {
        for (chat in folders.chats.value) {
            if (chat.kind != GsecChatInfo.Kind.GROUP && chat.kind != GsecChatInfo.Kind.CHANNEL) continue
            if (!watchedChannels.add(chat.id)) continue
            scope.launch {
                matrixService.stateContentFlow(RoomId(chat.id), GsecRoomsEventType.CHANNEL).collect { json ->
                    val isChannel = GsecChannelState.fromJson(json) != null
                    _channelIds.update { if (isChannel) it + chat.id else it - chat.id }
                }
            }
        }
    }
}
