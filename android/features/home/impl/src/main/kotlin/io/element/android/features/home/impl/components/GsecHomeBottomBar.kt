/*
 * GSEC (NAV b71): the bottom bar of iPhone b20 — Chats (unread badge) · Channels · LoRa
 * with the labels under the icons, and the round "Search" button at its trailing end (no centered "+" any more: the "+"
 * menus are in the top bars).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.home.impl.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.BadgedBox
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import io.element.android.compound.theme.ElementTheme
import io.element.android.compound.tokens.generated.CompoundIcons
import io.element.android.features.home.impl.HomeNavigationBarItem
import io.element.android.libraries.designsystem.atomic.atoms.UnreadIndicatorAtom
import io.element.android.libraries.designsystem.theme.components.Icon
import io.element.android.libraries.designsystem.theme.components.IconButton
import io.element.android.libraries.designsystem.theme.components.Surface
import io.element.android.libraries.designsystem.theme.components.Text
import io.element.android.libraries.ui.strings.CommonStrings

@Composable
internal fun GsecHomeBottomBar(
    currentItem: HomeNavigationBarItem,
    totalUnreadCount: Int,
    onItemClick: (HomeNavigationBarItem) -> Unit,
    onSearchClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .zIndex(1f)
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Surface(
            modifier = Modifier
                .weight(1f)
                .shadow(elevation = 8.dp, shape = RoundedCornerShape(32.dp)),
            shape = RoundedCornerShape(32.dp),
            color = ElementTheme.colors.bgSubtleSecondary,
        ) {
            Row(
                modifier = Modifier
                    .padding(4.dp)
                    .selectableGroup(),
                horizontalArrangement = Arrangement.SpaceEvenly,
            ) {
                HomeNavigationBarItem.visibleEntries.forEach { item ->
                    GsecHomeBarItem(
                        item = item,
                        isSelected = item == currentItem,
                        counter = totalUnreadCount.takeIf { item == HomeNavigationBarItem.Chats && it > 0 },
                        onClick = { onItemClick(item) },
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }
        Spacer(modifier = Modifier.width(8.dp))
        // "Search": the search leaves the bar, as on iOS 26
        Surface(
            modifier = Modifier
                .size(56.dp)
                .shadow(elevation = 8.dp, shape = CircleShape),
            shape = CircleShape,
            color = ElementTheme.colors.bgSubtleSecondary,
        ) {
            IconButton(onClick = onSearchClick) {
                Icon(
                    imageVector = CompoundIcons.Search(),
                    contentDescription = stringResource(CommonStrings.action_search),
                    tint = ElementTheme.colors.iconPrimary,
                )
            }
        }
    }
}

@Composable
private fun GsecHomeBarItem(
    item: HomeNavigationBarItem,
    isSelected: Boolean,
    counter: Int?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val color = if (isSelected) ElementTheme.colors.textActionAccent else ElementTheme.colors.iconSecondary
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(28.dp))
            .background(if (isSelected) ElementTheme.colors.bgCanvasDefault else ElementTheme.colors.bgSubtleSecondary)
            .selectable(selected = isSelected, role = Role.Tab, onClick = onClick)
            .padding(vertical = 6.dp, horizontal = 2.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        BadgedBox(
            badge = {
                counter?.let {
                    UnreadIndicatorAtom(
                        count = it.toLong(),
                        modifier = Modifier.offset(x = (-4).dp, y = 2.dp),
                    )
                }
            }
        ) {
            Icon(
                modifier = Modifier.size(24.dp),
                imageVector = item.icon(isSelected),
                contentDescription = null,
                tint = color,
            )
        }
        Spacer(modifier = Modifier.height(2.dp))
        Text(
            text = stringResource(item.labelRes),
            style = ElementTheme.typography.fontBodyXsMedium,
            color = color,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}
