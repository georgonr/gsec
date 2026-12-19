/*
 * GSEC (R-2612, L2-10, L2-11): folder tabs above the room list filters and the pinned Saved row.
 * GSEC (NAV b71): folder tabs as on iPhone b20 (GsecFolderTabsView: "All" first, unread badges, the
 * "Folders" button last, long press → "Edit folders"), the channels for the "Channels" tab and the room kind icon.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.impl.organize

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.zacsweers.metro.ContributesBinding
import io.element.android.compound.theme.ElementTheme
import io.element.android.compound.tokens.generated.CompoundIcons
import io.element.android.features.gsecl2a.api.GsecHomeChannel
import io.element.android.features.gsecl2a.api.GsecHomeExtension
import io.element.android.features.gsecl2a.api.GsecHomeState
import io.element.android.features.gsecl2a.api.GsecRoomKindIcon
import io.element.android.features.gsecl2a.api.R
import io.element.android.libraries.designsystem.theme.components.DropdownMenu
import io.element.android.libraries.designsystem.theme.components.DropdownMenuItem
import io.element.android.libraries.gsecl2a.GsecChannelDiscussionState
import io.element.android.libraries.gsecl2a.GsecChatInfo
import io.element.android.libraries.gsecl2a.GsecRoomsEventType
import io.element.android.libraries.gsecl2a.GsecTopicsState
import kotlinx.collections.immutable.toImmutableList
import io.element.android.libraries.designsystem.components.dialogs.ErrorDialog
import io.element.android.libraries.designsystem.components.list.ListItemContent
import io.element.android.libraries.designsystem.theme.components.Icon
import io.element.android.libraries.designsystem.theme.components.IconButton
import io.element.android.libraries.designsystem.theme.components.IconSource
import io.element.android.libraries.designsystem.theme.components.ListItem
import io.element.android.libraries.designsystem.theme.components.Text
import io.element.android.libraries.di.SessionScope
import io.element.android.libraries.matrix.api.core.RoomId
import kotlinx.collections.immutable.toImmutableSet
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.time.Duration.Companion.seconds

@ContributesBinding(SessionScope::class)
class DefaultGsecHomeExtension(
    private val controller: GsecHomeController,
) : GsecHomeExtension {
    @Composable
    override fun present(isFiltering: Boolean): GsecHomeState {
        LaunchedEffect(Unit) {
            controller.start()
            while (true) {
                controller.refresh()
                delay(30.seconds)
            }
        }
        val filter by controller.folders.filterRoomIds.collectAsState()
        val selected by controller.folders.selectedFolderId.collectAsState()
        val savedRoomId by controller.saved.savedRoomId.collectAsState()
        val joined by controller.joinedRoomIds.collectAsState()
        val pinned = savedRoomId?.takeIf { it.value in joined }
        // GSEC (NAV b71): the joined channels (the "Channels" tab sorts them and leaves out those of my communities)
        val chats by controller.folders.chats.collectAsState()
        val channels = remember(chats) {
            chats.filter { it.kind == GsecChatInfo.Kind.CHANNEL && it.isJoined }
                .map { GsecHomeChannel(roomId = RoomId(it.id), name = it.name, isUnread = it.isUnread) }
                .toImmutableList()
        }
        val roomKindIcon = remember { GsecRoomKindIcon { roomId, modifier -> GsecRoomKindIconView(controller, roomId, modifier) } }
        return GsecHomeState(
            folderRoomIds = filter?.map(::RoomId)?.toImmutableSet(),
            pinnedSavedRoomId = pinned,
            showPinnedSaved = !isFiltering && selected == null,
            folderTabs = { modifier -> GsecFolderTabs(controller, modifier) },
            savedRow = { onOpenRoom -> GsecSavedRow(controller, exists = pinned != null, onOpenRoom = onOpenRoom) },
            channels = channels,
            roomKindIcon = roomKindIcon,
        )
    }
}

/** GSEC (NAV b71): the kind of a room, as on iPhone (GsecRoomKindIcon). */
private enum class GsecRoomKind { Channel, Discussion, Topics }

@Composable
private fun GsecRoomKindIconView(controller: GsecHomeController, roomId: RoomId, modifier: Modifier) {
    val channelIds by controller.channelIds.collectAsState()
    val kind = when {
        roomId.value in channelIds -> GsecRoomKind.Channel
        GsecChannelDiscussionState.fromJson(controller.cachedState(roomId, GsecRoomsEventType.CHANNEL_DISCUSSION)) != null -> GsecRoomKind.Discussion
        GsecTopicsState.fromJson(controller.cachedState(roomId, GsecRoomsEventType.TOPICS)).enabled -> GsecRoomKind.Topics
        else -> null
    } ?: return
    Icon(
        imageVector = when (kind) {
            GsecRoomKind.Channel -> ImageVector.vectorResource(R.drawable.ic_gsec_megaphone_solid)
            GsecRoomKind.Discussion -> CompoundIcons.ThreadsSolid()
            GsecRoomKind.Topics -> CompoundIcons.ListBulleted()
        },
        contentDescription = stringResource(
            when (kind) {
                GsecRoomKind.Channel -> R.string.gsec_kind_channel
                GsecRoomKind.Discussion -> R.string.gsec_kind_discussion
                GsecRoomKind.Topics -> R.string.gsec_kind_topics
            }
        ),
        tint = ElementTheme.colors.iconSecondary,
        modifier = modifier.size(16.dp),
    )
}

@Composable
private fun GsecFolderTabs(controller: GsecHomeController, modifier: Modifier) {
    val model = controller.folders
    val set by model.folderSet.collectAsState()
    val selected by model.selectedFolderId.collectAsState()
    val chats by model.chats.collectAsState()
    val error by model.error.collectAsState()
    var showManager by remember { mutableStateOf(false) }
    Row(
        modifier = modifier
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // GSEC (NAV b71): "All" is always first, as on iPhone
        GsecFolderTab(title = stringResource(R.string.gsec_folder_all), badge = 0, selected = selected == null, onClick = { model.select(null) })
        for (folder in set.folders) {
            val unread = chats.count { it.isUnread && folder.contains(it) }
            GsecFolderTab(
                title = folder.title,
                badge = unread,
                selected = selected == folder.id,
                onClick = { model.select(folder.id) },
                onEditFolders = { showManager = true },
            )
        }
        IconButton(onClick = { showManager = true }) {
            Icon(
                imageVector = if (set.folders.isEmpty()) CompoundIcons.Folder() else CompoundIcons.AdvancedSettings(),
                contentDescription = stringResource(R.string.gsec_folders_title),
                tint = ElementTheme.colors.iconSecondary,
            )
        }
    }
    if (showManager) {
        GsecFoldersManagerDialog(model = model, onDismiss = { showManager = false })
    }
    error?.let {
        ErrorDialog(content = stringResource(it), onSubmit = model::dismissError)
    }
}

/** A folder tab of iPhone b20: a capsule, the number of unread chats (99+) and "Edit folders" on long press. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun GsecFolderTab(
    title: String,
    badge: Int,
    selected: Boolean,
    onClick: () -> Unit,
    onEditFolders: (() -> Unit)? = null,
) {
    var showMenu by remember { mutableStateOf(false) }
    Box {
        Row(
            modifier = Modifier
                .heightIn(min = 32.dp)
                .clip(CircleShape)
                .background(if (selected) ElementTheme.colors.bgActionPrimaryRest else ElementTheme.colors.bgSubtleSecondary)
                .combinedClickable(onClick = onClick, onLongClick = onEditFolders?.let { { showMenu = true } })
                .semantics { this.selected = selected }
                .padding(horizontal = 12.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = title,
                style = if (selected) ElementTheme.typography.fontBodyMdMedium else ElementTheme.typography.fontBodyMdRegular,
                color = if (selected) ElementTheme.colors.textOnSolidPrimary else ElementTheme.colors.textPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (badge > 0) {
                Text(
                    text = if (badge > 99) "99+" else "$badge",
                    style = ElementTheme.typography.fontBodyXsMedium.copy(fontWeight = FontWeight.SemiBold),
                    color = if (selected) ElementTheme.colors.textOnSolidPrimary else ElementTheme.colors.textActionAccent,
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(
                            if (selected) ElementTheme.colors.textOnSolidPrimary.copy(alpha = 0.25f) else ElementTheme.colors.textActionAccent.copy(alpha = 0.18f)
                        )
                        .padding(horizontal = 5.dp, vertical = 1.dp),
                )
            }
        }
        if (onEditFolders != null) {
            DropdownMenu(expanded = showMenu, onDismissRequest = { showMenu = false }) {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.gsec_folders_edit)) },
                    onClick = {
                        showMenu = false
                        onEditFolders()
                    },
                )
            }
        }
    }
}

@Composable
private fun GsecSavedRow(controller: GsecHomeController, exists: Boolean, onOpenRoom: (RoomId) -> Unit) {
    val scope = rememberCoroutineScope()
    var isWorking by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    ListItem(
        leadingContent = ListItemContent.Icon(IconSource.Vector(CompoundIcons.PinSolid())),
        content = { Text(stringResource(R.string.gsec_saved_title)) },
        supportingContent = {
            Text(stringResource(if (exists) R.string.gsec_saved_empty_hint else R.string.gsec_saved_create_hint))
        },
        trailingContent = ListItemContent.Text(stringResource(R.string.gsec_saved_pinned)),
        enabled = !isWorking,
        onClick = {
            val roomId = controller.saved.savedRoomId.value
            if (exists && roomId != null) {
                onOpenRoom(roomId)
            } else {
                isWorking = true
                scope.launch {
                    val created = controller.saved.resolveRoom(create = true)
                    isWorking = false
                    if (created != null) onOpenRoom(created) else failed = true
                }
            }
        },
    )
    if (failed) {
        ErrorDialog(content = stringResource(R.string.gsec_saved_create_failed), onSubmit = { failed = false })
    }
}
