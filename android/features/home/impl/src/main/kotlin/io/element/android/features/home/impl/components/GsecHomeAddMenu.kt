/*
 * GSEC (NAV b71): the "+" of the home screen, as on iPhone b20 (GsecHomeAddMenu): New chat,
 * New group, New channel, New community — the "Channels" tab offers only New channel and New community.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.home.impl.components

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import io.element.android.compound.theme.ElementTheme
import io.element.android.compound.tokens.generated.CompoundIcons
import io.element.android.features.home.impl.R
import io.element.android.libraries.designsystem.theme.components.DropdownMenu
import io.element.android.libraries.designsystem.theme.components.DropdownMenuItem
import io.element.android.libraries.designsystem.theme.components.Icon
import io.element.android.libraries.designsystem.theme.components.IconButton
import io.element.android.libraries.designsystem.theme.components.Text
import kotlinx.collections.immutable.ImmutableList
import kotlinx.collections.immutable.persistentListOf
import kotlinx.collections.immutable.toImmutableList

enum class GsecHomeAddAction(@StringRes val titleRes: Int) {
    Chat(R.string.gsec_home_add_chat),
    Group(R.string.gsec_home_add_group),
    Channel(R.string.gsec_home_add_channel),
    Community(R.string.gsec_home_add_community);

    @Composable
    fun icon(): ImageVector = when (this) {
        Chat -> CompoundIcons.User()
        Group -> CompoundIcons.Group()
        Channel -> ImageVector.vectorResource(R.drawable.ic_gsec_tab_channels)
        Community -> CompoundIcons.Space()
    }

    companion object {
        /** The "+" of "Chats". */
        val chats: ImmutableList<GsecHomeAddAction> = entries.toImmutableList()

        /** The "+" of "Channels". */
        val channels: ImmutableList<GsecHomeAddAction> = persistentListOf(Channel, Community)
    }
}

/** The "+" button (content description "Add") and its menu. */
@Composable
internal fun GsecHomeAddMenu(
    actions: ImmutableList<GsecHomeAddAction>,
    onAction: (GsecHomeAddAction) -> Unit,
) {
    var showMenu by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { showMenu = true }) {
            Icon(
                imageVector = CompoundIcons.Plus(),
                contentDescription = stringResource(R.string.gsec_home_add),
            )
        }
        DropdownMenu(
            expanded = showMenu,
            onDismissRequest = { showMenu = false },
        ) {
            actions.forEach { action ->
                DropdownMenuItem(
                    onClick = {
                        showMenu = false
                        onAction(action)
                    },
                    text = { Text(stringResource(action.titleRes)) },
                    leadingIcon = {
                        Icon(
                            imageVector = action.icon(),
                            tint = ElementTheme.colors.iconSecondary,
                            contentDescription = null,
                        )
                    },
                )
            }
        }
    }
}
