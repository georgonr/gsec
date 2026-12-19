/*
 * GSEC (R-2701, A): communities — creation, children, admins, removal, knocking, auto-join of the announcements channel.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gseccommunity.impl

import android.content.Context
import android.content.SharedPreferences
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.SingleIn
import io.element.android.features.gseccommunity.api.GsecCommunityActionResult
import io.element.android.features.gseccommunity.api.GsecCommunityService
import io.element.android.features.gsecl2a.api.GsecChannelCreator
import io.element.android.libraries.di.SessionScope
import io.element.android.libraries.di.annotations.ApplicationContext
import io.element.android.libraries.matrix.api.MatrixClient
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.core.toRoomIdOrAlias
import io.element.android.libraries.matrix.api.room.CurrentUserMembership
import io.element.android.libraries.matrix.api.room.gsec.community.GsecCommunityMatrixService
import io.element.android.libraries.matrix.api.room.gsec.community.GsecRawEvent
import io.element.android.libraries.gseccommunity.GsecCommunityCreationRequest
import io.element.android.libraries.gseccommunity.GsecCommunityEventType
import io.element.android.libraries.gseccommunity.GsecCommunityRemoval
import io.element.android.libraries.gseccommunity.GsecCommunitySpecs
import io.element.android.libraries.gseccommunity.GsecCommunityState
import io.element.android.libraries.gseccommunity.GsecJoinRule
import io.element.android.libraries.gseccommunity.GsecPowerLevels
import io.element.android.libraries.gseccommunity.GsecRemovalTarget
import io.element.android.libraries.gseccommunity.GsecSpaceChild
import io.element.android.libraries.gseccommunity.GsecSpaceLink
import io.element.android.libraries.gseccommunity.GsecSpaceParent
import io.element.android.libraries.gseccommunity.gsecViaFor
import io.element.android.libraries.gsecl2a.GsecChannelState
import io.element.android.libraries.gsecl2a.GsecJson
import io.element.android.libraries.gsecl2a.GsecRoomsEventType
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart
import kotlinx.serialization.json.JsonArray
import timber.log.Timber
import java.util.concurrent.ConcurrentHashMap

/** The store of announcement IDs and of the communities whose announcements were auto-joined (only IDs). */
interface GsecCommunityStore {
    fun announcements(spaceId: RoomId): String?
    fun setAnnouncements(spaceId: RoomId, roomId: String?)
    fun isAutoJoined(spaceId: RoomId): Boolean
    fun setAutoJoined(spaceId: RoomId)
}

@ContributesBinding(SessionScope::class)
class PrefsGsecCommunityStore(
    matrixClient: MatrixClient,
    @ApplicationContext context: Context,
) : GsecCommunityStore {
    private val prefs: SharedPreferences =
        context.getSharedPreferences("gsec_community_${matrixClient.sessionId.value.hashCode()}", Context.MODE_PRIVATE)

    override fun announcements(spaceId: RoomId): String? = prefs.getString("a|${spaceId.value}", null)
    override fun setAnnouncements(spaceId: RoomId, roomId: String?) =
        prefs.edit().apply { if (roomId == null) remove("a|${spaceId.value}") else putString("a|${spaceId.value}", roomId) }.apply()

    override fun isAutoJoined(spaceId: RoomId): Boolean = prefs.getBoolean("j|${spaceId.value}", false)
    override fun setAutoJoined(spaceId: RoomId) = prefs.edit().putBoolean("j|${spaceId.value}", true).apply()
}

@SingleIn(SessionScope::class)
@ContributesBinding(SessionScope::class)
class DefaultGsecCommunityService(
    private val matrixClient: MatrixClient,
    private val service: GsecCommunityMatrixService,
    private val channelCreator: GsecChannelCreator,
    private val store: GsecCommunityStore,
) : GsecCommunityService {
    private val ownUserId get() = service.ownUserId
    private val via get() = gsecViaFor(ownUserId)
    private val announcements = ConcurrentHashMap<RoomId, MutableStateFlow<String?>>()

    private fun announcementsState(spaceId: RoomId) = announcements.getOrPut(spaceId) { MutableStateFlow(store.announcements(spaceId)) }

    override suspend fun createCommunity(request: GsecCommunityCreationRequest, announcementsName: String): Result<RoomId> = runCatching {
        require(GsecCommunitySpecs.isValid(request)) { "A community needs a name" }
        val spaceId = service.createRoom(GsecJson.string(GsecCommunitySpecs.createSpaceBody(request))).getOrThrow()
        val channelId = channelCreator.createChannel(
            name = announcementsName,
            topic = "",
            isPublic = false,
            aliasLocalPart = "",
            communitySpaceId = spaceId,
        ).getOrThrow()
        service.sendState(spaceId, GsecCommunityEventType.SPACE_CHILD, channelId.value, GsecSpaceChild.announcements(request.via).json).getOrThrow()
        service.sendState(channelId, GsecCommunityEventType.SPACE_PARENT, spaceId.value, GsecSpaceParent(request.via).json).getOrThrow()
        service.sendState(spaceId, GsecCommunityEventType.COMMUNITY, "", GsecCommunityState(channelId.value).json).getOrThrow()
        rememberAnnouncements(spaceId, channelId.value)
        store.setAutoJoined(spaceId)
        spaceId
    }.onFailure { Timber.e(it, "GSEC: community not created") }

    private fun rememberAnnouncements(spaceId: RoomId, roomId: String?) {
        store.setAnnouncements(spaceId, roomId)
        announcementsState(spaceId).value = roomId
    }

    private suspend fun fetchAnnouncements(spaceId: RoomId): Result<String?> =
        service.fetchState(spaceId, GsecCommunityEventType.COMMUNITY).map { GsecCommunityState.fromJson(it)?.announcementsRoomID }
            .onSuccess { rememberAnnouncements(spaceId, it) }

    override fun announcementsFlow(spaceId: RoomId): Flow<RoomId?> =
        announcementsState(spaceId).onStart { fetchAnnouncements(spaceId) }.map { id -> id?.let(::RoomId) }.distinctUntilChanged()

    override suspend fun addChild(spaceId: RoomId, childId: RoomId, openToMembers: Boolean): Result<Unit> = runCatching {
        service.sendState(spaceId, GsecCommunityEventType.SPACE_CHILD, childId.value, GsecSpaceChild(via).json).getOrThrow()
        // The parent link and the join rule only when this user may change them; the room is a child anyway.
        service.sendState(childId, GsecCommunityEventType.SPACE_PARENT, spaceId.value, GsecSpaceParent(via).json)
        if (openToMembers) {
            val rule = service.fetchState(childId, GsecCommunityEventType.JOIN_RULES).getOrNull()?.let(GsecJoinRule::fromJson)
            if (rule == GsecJoinRule.Invite) {
                service.sendState(childId, GsecCommunityEventType.JOIN_RULES, "", GsecJoinRule.restrictedTo(spaceId.value).json)
            }
        }
    }

    override suspend fun removeChild(spaceId: RoomId, childId: RoomId): Result<Unit> = runCatching {
        service.sendState(spaceId, GsecCommunityEventType.SPACE_CHILD, childId.value, GsecSpaceLink.REMOVED_JSON).getOrThrow()
        service.sendState(childId, GsecCommunityEventType.SPACE_PARENT, spaceId.value, GsecSpaceLink.REMOVED_JSON)
    }

    /** Power levels with the room's creators (room version 12: creators outrank everybody and are not in `users`). */
    private suspend fun powerLevels(roomId: RoomId, state: List<GsecRawEvent>? = null): GsecPowerLevels? {
        val events = state ?: service.fetchAllState(roomId).getOrNull()
        val levelsJson = events?.firstOrNull { it.eventType == GsecCommunityEventType.POWER_LEVELS && it.stateKey == "" }?.contentJson
            ?: service.fetchState(roomId, GsecCommunityEventType.POWER_LEVELS).getOrNull()
            ?: return null
        val create = events?.firstOrNull { it.eventType == "m.room.create" }
        val creators = create?.let { event ->
            val content = GsecJson.obj(event.contentJson)
            val version = GsecJson.str(content?.get("room_version"))
            if (version == "12" || version == "org.matrix.hydra.11") {
                setOf(event.sender) + GsecJson.stringsIn(content?.get("additional_creators") as? JsonArray)
            } else {
                emptySet()
            }
        }.orEmpty()
        return GsecPowerLevels.fromJson(levelsJson)?.copy(creators = creators)
    }

    /** The community's child rooms (m.space.child with via) and the discussion rooms of its channels. */
    private suspend fun communityRooms(spaceId: RoomId, spaceState: List<GsecRawEvent>): List<RoomId> {
        val children = spaceState
            .filter { it.eventType == GsecCommunityEventType.SPACE_CHILD && GsecSpaceChild.fromJson(it.contentJson) != null }
            .mapNotNull { it.stateKey?.takeIf { key -> key.startsWith("!") }?.let(::RoomId) }
        val discussions = children.mapNotNull { child ->
            service.fetchState(child, GsecRoomsEventType.CHANNEL).getOrNull()?.let(GsecChannelState::fromJson)?.discussionRoomID?.let(::RoomId)
        }
        return (children + discussions).distinct().filter { it != spaceId }
    }

    override suspend fun admins(spaceId: RoomId): Result<List<String>> = runCatching {
        val levels = powerLevels(spaceId) ?: error("No power levels")
        (levels.usersWithLevel(GsecCommunitySpecs.ADMIN_LEVEL) + levels.creators).distinct().sorted()
    }

    override suspend fun setAdmin(spaceId: RoomId, userId: String, isAdmin: Boolean): Result<GsecCommunityActionResult> = runCatching {
        val level = if (isAdmin) GsecCommunitySpecs.ADMIN_LEVEL else 0
        val spaceState = service.fetchAllState(spaceId).getOrThrow()
        val spaceLevels = powerLevels(spaceId, spaceState) ?: error("No power levels")
        check(spaceLevels.canSetLevel(ownUserId, userId, level)) { "Not allowed in the community" }
        service.sendState(spaceId, GsecCommunityEventType.POWER_LEVELS, "", spaceLevels.settingLevel(userId, level).json).getOrThrow()
        val failed = communityRooms(spaceId, spaceState).filterNot { roomId ->
            val levels = powerLevels(roomId)
            when {
                levels == null -> false
                levels.userLevel(userId) == level -> true
                !levels.canSetLevel(ownUserId, userId, level) -> false
                else -> service.sendState(roomId, GsecCommunityEventType.POWER_LEVELS, "", levels.settingLevel(userId, level).json).isSuccess
            }
        }
        GsecCommunityActionResult(failed)
    }

    override suspend fun removeFromCommunity(spaceId: RoomId, userId: String, reason: String): Result<GsecCommunityActionResult> = runCatching {
        val spaceState = service.fetchAllState(spaceId).getOrThrow()
        suspend fun target(roomId: RoomId, state: List<GsecRawEvent>?): GsecRemovalTarget {
            val membership = state?.firstOrNull { it.eventType == "m.room.member" && it.stateKey == userId }?.contentJson
                ?: service.fetchState(roomId, "m.room.member", userId).getOrNull()
            return GsecRemovalTarget(
                roomID = roomId.value,
                membership = GsecJson.str(GsecJson.obj(membership)?.get("membership")),
                canKick = powerLevels(roomId, state)?.canKick(ownUserId, userId) == true,
            )
        }
        val children = communityRooms(spaceId, spaceState).map { target(it, null) }
        val (kick, notAllowed) = GsecCommunityRemoval.plan(children, target(spaceId, spaceState))
        val failedKicks = kick.filterNot { service.kick(RoomId(it), userId, reason).isSuccess }
        GsecCommunityActionResult((notAllowed + failedKicks).map(::RoomId))
    }

    override suspend fun knock(roomId: RoomId, via: List<String>): Result<Unit> =
        matrixClient.knockRoom(roomId.toRoomIdOrAlias(), message = "", serverNames = via.ifEmpty { this.via }).map { }

    override suspend fun runWhileVisible() {
        combine(matrixClient.roomListService.allRooms.summaries, matrixClient.spaceService.topLevelSpacesFlow) { summaries, topLevel ->
            val joined = summaries.map { it.info }.filter { it.isSpace && it.currentUserMembership == CurrentUserMembership.JOINED }.map { it.id }
            (joined + topLevel.filter { it.state == CurrentUserMembership.JOINED }.map { it.roomId }).toSet()
        }.distinctUntilChanged().collect { spaces ->
            for (spaceId in spaces) {
                if (store.isAutoJoined(spaceId)) continue
                autoJoinAnnouncements(spaceId)
            }
        }
    }

    /** Joins the announcements channel (restricted to the community, so joining works); network errors retry later. */
    internal suspend fun autoJoinAnnouncements(spaceId: RoomId) {
        val announcementsId = fetchAnnouncements(spaceId).getOrElse { return }
        if (announcementsId == null) {
            // Not a gsec community (or not set yet): nothing to join.
            store.setAutoJoined(spaceId)
            return
        }
        val roomId = RoomId(announcementsId)
        val membership = matrixClient.getRoomInfo(roomId).getOrNull()?.currentUserMembership
        if (membership == CurrentUserMembership.JOINED || matrixClient.joinRoomByIdOrAlias(roomId.toRoomIdOrAlias(), via).isSuccess) {
            store.setAutoJoined(spaceId)
        }
    }
}
