/*
 * GSEC (R-2701, A): gsec communities — what the other features use.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gseccommunity.api

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import com.bumble.appyx.core.modality.BuildContext
import com.bumble.appyx.core.node.Node
import com.bumble.appyx.core.plugin.Plugin
import io.element.android.libraries.architecture.FeatureEntryPoint
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.gseccommunity.GsecCommunityCreationRequest
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf

/** Rooms where an action of the community admins could not be done (no permission, not a member). */
data class GsecCommunityActionResult(val failedRooms: List<RoomId>)

/** Session scope: communities (Matrix spaces with the eu.geopot.gsec.community state). */
interface GsecCommunityService {
    /**
     * Creates the space (spec R-2701 A), its announcements channel ([announcementsName], restricted to the community,
     * suggested child "0") and the community state. Returns the space.
     */
    suspend fun createCommunity(request: GsecCommunityCreationRequest, announcementsName: String): Result<RoomId>

    /** The announcements channel of a community (null = not a gsec community / not known yet). */
    fun announcementsFlow(spaceId: RoomId): Flow<RoomId?>

    /**
     * Lists [childId] in the community (m.space.child) and sets the room's m.space.parent when allowed. With
     * [openToMembers], an invite-only room becomes restricted to the community's members (when allowed).
     */
    suspend fun addChild(spaceId: RoomId, childId: RoomId, openToMembers: Boolean): Result<Unit>

    /** Removes the child (empty m.space.child, and the parent link when allowed). */
    suspend fun removeChild(spaceId: RoomId, childId: RoomId): Result<Unit>

    /** The community admins (PL 100 in the space). */
    suspend fun admins(spaceId: RoomId): Result<List<String>>

    /** PL 100 (or 0) in the space and in every child room (+ discussion rooms) where this user's own PL allows it. */
    suspend fun setAdmin(spaceId: RoomId, userId: String, isAdmin: Boolean): Result<GsecCommunityActionResult>

    /** Kicks [userId] (with [reason]) from every child room where they are joined, invited or knocking, then the space. */
    suspend fun removeFromCommunity(spaceId: RoomId, userId: String, reason: String): Result<GsecCommunityActionResult>

    /** Asks to join a room of a community (`knock`). */
    suspend fun knock(roomId: RoomId, via: List<String>): Result<Unit>

    /** Joins the announcements channel of the communities this user joined (once per community and device). */
    suspend fun runWhileVisible()

    companion object {
        val None = object : GsecCommunityService {
            private fun <T> unsupported() = Result.failure<T>(UnsupportedOperationException())
            override suspend fun createCommunity(request: GsecCommunityCreationRequest, announcementsName: String) = unsupported<RoomId>()
            override fun announcementsFlow(spaceId: RoomId): Flow<RoomId?> = flowOf(null)
            override suspend fun addChild(spaceId: RoomId, childId: RoomId, openToMembers: Boolean) = unsupported<Unit>()
            override suspend fun removeChild(spaceId: RoomId, childId: RoomId) = unsupported<Unit>()
            override suspend fun admins(spaceId: RoomId) = unsupported<List<String>>()
            override suspend fun setAdmin(spaceId: RoomId, userId: String, isAdmin: Boolean) = unsupported<GsecCommunityActionResult>()
            override suspend fun removeFromCommunity(spaceId: RoomId, userId: String, reason: String) = unsupported<GsecCommunityActionResult>()
            override suspend fun knock(roomId: RoomId, via: List<String>) = unsupported<Unit>()
            override suspend fun runWhileVisible() = Unit
        }
    }
}

/** "New community". */
interface GsecCommunityCreateEntryPoint : FeatureEntryPoint {
    interface Callback : Plugin {
        fun onCommunityCreated(spaceId: RoomId)
        fun onCancel()
    }

    fun createNode(parentNode: Node, buildContext: BuildContext, callback: Callback): Node
}

/** Navigation the community screen offers to the gsec sections. */
interface GsecCommunityCallbacks {
    fun openRoom(roomId: RoomId)

    /** "New channel" in this community. */
    fun createChannel()
}

/** Room scope (the room is the space): the gsec parts of the community screen and its settings. */
interface GsecCommunitySpaceExtension {
    /** Under the community header: invite link, admins & members, welcome message, new channel. */
    @Composable
    fun Header(callbacks: GsecCommunityCallbacks, modifier: Modifier)

    companion object {
        val None = object : GsecCommunitySpaceExtension {
            @Composable
            override fun Header(callbacks: GsecCommunityCallbacks, modifier: Modifier) = Unit
        }
    }
}
