/*
 * GSEC (NAV b71): the "Channels" tab of iPhone b20 (GsecChannelsTabSection, SpacesScreen) — header "Channels",
 * "COMMUNITIES" (my communities, Element's space rows) and "CHANNELS" (the joined channels outside my communities, unread
 * first, then by name; they open in "Chats"), the footer, and the empty state with "New channel" / "New community".
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.home.impl.spaces

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.element.android.compound.theme.ElementTheme
import io.element.android.compound.tokens.generated.CompoundIcons
import io.element.android.features.home.impl.R
import io.element.android.features.gsecl2a.api.GsecHomeChannel
import io.element.android.libraries.designsystem.atomic.molecules.ButtonColumnMolecule
import io.element.android.libraries.designsystem.atomic.pages.HeaderFooterPage
import io.element.android.libraries.designsystem.components.BigIcon
import io.element.android.libraries.designsystem.theme.components.Button
import io.element.android.libraries.designsystem.theme.components.Icon
import io.element.android.libraries.designsystem.theme.components.OutlinedButton
import io.element.android.libraries.designsystem.theme.components.Text
import io.element.android.libraries.matrix.api.core.RoomId
import kotlinx.collections.immutable.ImmutableList
import kotlinx.collections.immutable.ImmutableSet
import kotlinx.collections.immutable.toImmutableList
import java.text.Collator

/** The joined channels outside my communities: unread first, then by name (as iPhone's GsecChannelsTabList). */
internal fun gsecChannelsOutsideCommunities(
    channels: List<GsecHomeChannel>,
    communityRoomIds: ImmutableSet<RoomId>,
): ImmutableList<GsecHomeChannel> {
    val collator = Collator.getInstance().apply { strength = Collator.SECONDARY }
    return channels
        .filter { it.roomId !in communityRoomIds }
        .sortedWith(compareBy<GsecHomeChannel> { !it.isUnread }.thenComparator { a, b -> collator.compare(a.name, b.name) })
        .toImmutableList()
}

/** "Channels" at the top of the tab. */
@Composable
internal fun GsecChannelsTabHeader(modifier: Modifier = Modifier) {
    Text(
        text = stringResource(R.string.gsec_home_tab_channels),
        style = ElementTheme.typography.fontHeadingLgBold,
        color = ElementTheme.colors.textPrimary,
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp)
            .padding(top = 8.dp)
            .semantics { heading() },
    )
}

/** A section title of the tab (uppercase, secondary). */
@Composable
internal fun GsecHomeSectionHeader(title: String, modifier: Modifier = Modifier) {
    Text(
        text = title.uppercase(),
        style = ElementTheme.typography.fontBodySmMedium.copy(fontWeight = FontWeight.SemiBold),
        color = ElementTheme.colors.textSecondary,
        modifier = modifier
            .fillMaxWidth()
            .padding(start = 16.dp, end = 16.dp, top = 20.dp, bottom = 6.dp)
            .semantics { heading() },
    )
}

/** A channel: 44dp accent circle with a megaphone, the name (semibold when unread), the unread dot and a chevron. */
@Composable
internal fun GsecChannelRow(
    channel: GsecHomeChannel,
    onClick: (RoomId) -> Unit,
    modifier: Modifier = Modifier,
) {
    val accent = ElementTheme.colors.textActionAccent
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clickable { onClick(channel.roomId) }
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(44.dp)
                .background(accent.copy(alpha = 0.15f), CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = ImageVector.vectorResource(io.element.android.features.gsecl2a.api.R.drawable.ic_gsec_megaphone_solid),
                contentDescription = null,
                tint = accent,
                modifier = Modifier.size(22.dp),
            )
        }
        Spacer(modifier = Modifier.width(16.dp))
        Text(
            text = channel.name,
            style = if (channel.isUnread) {
                ElementTheme.typography.fontBodyLgMedium.copy(fontWeight = FontWeight.SemiBold)
            } else {
                ElementTheme.typography.fontBodyLgRegular
            },
            color = ElementTheme.colors.textPrimary,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Spacer(modifier = Modifier.width(8.dp))
        if (channel.isUnread) {
            val unread = stringResource(R.string.gsec_channels_tab_unread)
            Box(
                modifier = Modifier
                    .size(10.dp)
                    .background(accent, CircleShape)
                    .semantics { contentDescription = unread },
            )
            Spacer(modifier = Modifier.width(8.dp))
        }
        Icon(
            imageVector = CompoundIcons.ChevronRight(),
            contentDescription = null,
            tint = ElementTheme.colors.iconTertiary,
            modifier = Modifier.size(20.dp),
        )
    }
}

/** "Community channels are in the community." */
@Composable
internal fun GsecChannelsFooter(modifier: Modifier = Modifier) {
    Text(
        text = stringResource(R.string.gsec_channels_tab_channels_footer),
        style = ElementTheme.typography.fontBodySmRegular,
        color = ElementTheme.colors.textSecondary,
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 8.dp),
    )
}

/** No community and no channel: "You're not in any channel or community yet." + "New channel" / "New community". */
@Composable
internal fun GsecChannelsEmptyState(
    onCreateChannelClick: () -> Unit,
    onCreateCommunityClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    HeaderFooterPage(
        modifier = modifier,
        topBar = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 32.dp, bottom = 16.dp, start = 24.dp, end = 24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                BigIcon(
                    style = BigIcon.Style.Default(CompoundIcons.SpaceSolid())
                )
                Text(
                    text = stringResource(R.string.gsec_channels_tab_empty),
                    style = ElementTheme.typography.fontHeadingMdBold,
                    color = ElementTheme.colors.textPrimary,
                    textAlign = TextAlign.Center,
                )
            }
        },
        footer = {
            ButtonColumnMolecule {
                Button(
                    modifier = Modifier.fillMaxWidth(),
                    text = stringResource(R.string.gsec_home_add_channel),
                    onClick = onCreateChannelClick,
                )
                OutlinedButton(
                    modifier = Modifier.fillMaxWidth(),
                    text = stringResource(R.string.gsec_home_add_community),
                    onClick = onCreateCommunityClick,
                )
            }
        }
    )
}
