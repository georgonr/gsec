/*
 * GSEC (R-2612): composable extension points the upstream screens call (messages, room details, home), so that the
 * gsec L2 UI lives in this feature and the upstream files only get a slot each.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.api

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import io.element.android.libraries.matrix.api.core.EventId
import io.element.android.libraries.matrix.api.core.RoomId
import kotlinx.collections.immutable.ImmutableList
import kotlinx.collections.immutable.ImmutableSet
import kotlinx.collections.immutable.persistentListOf

/** Navigation and actions the messages screen offers to the gsec UI. */
interface GsecMessagesCallbacks {
    /** Opens a thread of this room (topics). */
    fun openThread(rootEventId: EventId)

    /** Opens another room, optionally on a thread (channel ⇄ discussion, comments). */
    fun openRoom(roomId: RoomId, threadRootEventId: EventId?, via: List<String>)

    /** Toggles the own reaction [key] on an event of the shown timeline (checklist ticks). */
    fun toggleReaction(eventId: EventId, key: String)

    /** GSEC (R-2701, B3): opens a post of another room ("Forwarded from <channel>"). */
    fun openEvent(roomId: RoomId, eventId: EventId, via: List<String>) = openRoom(roomId, null, via)
}

/** Provided around a messages screen; read by the timeline (checklists, channel posts) and the composer menu. */
@Stable
interface GsecTimelineExtras {
    val ownUserId: String? get() = null

    /** Channel / discussion banner, topic tabs and the gsec dialogs, above the timeline. */
    @Composable
    fun Header(modifier: Modifier) = Unit

    /**
     * GSEC (R-2701, B3): under a message — "Forwarded from <channel>" for posts forwarded with their source.
     * [originalJson] is the event's original JSON (decrypted).
     */
    @Composable
    fun ForwardedFrom(eventId: EventId?, isMine: Boolean, originalJson: () -> String?) = Unit

    /** Under a message of a channel room: the comments button. */
    @Composable
    fun BelowEvent(eventId: EventId?, body: String?) = Unit

    /** Extra entries in the composer's attachment menu (checklist, new topic). */
    @Composable
    fun AttachmentMenuItems(dismiss: () -> Unit) = Unit

    fun toggleChecklistReaction(eventId: EventId, key: String) = Unit

    companion object {
        val None = object : GsecTimelineExtras {}
    }
}

val LocalGsecTimelineExtras = staticCompositionLocalOf<GsecTimelineExtras> { GsecTimelineExtras.None }

/** Room scope: wraps the messages screen and provides [LocalGsecTimelineExtras]. */
interface GsecMessagesExtension {
    /** [threadRootEventId]: the thread shown, null for the room's main timeline. */
    @Composable
    fun Provide(threadRootEventId: EventId?, callbacks: GsecMessagesCallbacks, content: @Composable () -> Unit)

    companion object {
        val None = object : GsecMessagesExtension {
            @Composable
            override fun Provide(threadRootEventId: EventId?, callbacks: GsecMessagesCallbacks, content: @Composable () -> Unit) = content()
        }
    }
}

/** Room scope: the gsec sections of the room details (channel info, topics toggle, no forwarding). */
interface GsecRoomDetailsExtension {
    @Composable
    fun Sections(openRoom: (RoomId) -> Unit)

    companion object {
        val None = object : GsecRoomDetailsExtension {
            @Composable
            override fun Sections(openRoom: (RoomId) -> Unit) = Unit
        }
    }
}

/** Home: folder tabs above the room list filters and the pinned Saved row. */
@Immutable
data class GsecHomeState(
    /** The rooms of the selected folder tab, null = "All". */
    val folderRoomIds: ImmutableSet<RoomId>?,
    /** The Saved room shown pinned (and left out of the list) — only in the plain "All" list. */
    val pinnedSavedRoomId: RoomId?,
    val showPinnedSaved: Boolean,
    val folderTabs: @Composable (Modifier) -> Unit,
    val savedRow: @Composable (onOpenRoom: (RoomId) -> Unit) -> Unit,
    /** GSEC (NAV b71): all joined channels (`eu.geopot.gsec.channel`), for the "Channels" tab. */
    val channels: ImmutableList<GsecHomeChannel> = persistentListOf(),
    /** GSEC (NAV b71): the small channel / discussion / topics icon after a room name, see [LocalGsecRoomKindIcon]. */
    val roomKindIcon: GsecRoomKindIcon = GsecRoomKindIcon.None,
) {
    companion object {
        val Empty = GsecHomeState(folderRoomIds = null, pinnedSavedRoomId = null, showPinnedSaved = false, folderTabs = {}, savedRow = {})
    }
}

/** GSEC (NAV b71): a joined channel of the room list. */
@Immutable
data class GsecHomeChannel(
    val roomId: RoomId,
    val name: String,
    val isUnread: Boolean,
)

/** GSEC (NAV b71): the room kind icon of the room list (iPhone: megaphone.fill, bubbles, split rectangle). */
@Stable
fun interface GsecRoomKindIcon {
    @Composable
    fun Icon(roomId: RoomId, modifier: Modifier)

    companion object {
        val None = GsecRoomKindIcon { _, _ -> }
    }
}

/** Provided around the room list by the home screen; read by the room rows. */
val LocalGsecRoomKindIcon = staticCompositionLocalOf { GsecRoomKindIcon.None }

interface GsecHomeExtension {
    /** [isFiltering]: a filter chip, a space filter or the search is active (the Saved row is then not pinned). */
    @Composable
    fun present(isFiltering: Boolean): GsecHomeState

    companion object {
        val None = object : GsecHomeExtension {
            @Composable
            override fun present(isFiltering: Boolean) = GsecHomeState.Empty
        }
    }
}
