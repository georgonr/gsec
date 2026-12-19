/*
 * GSEC (LORA-PHASE2): the LoRa tab (mockups 01, 02, 03, 06, 08): the large title with the orange "+", the device
 * chip, "Conversations | Contacts | Groups | Network" and the lists; the empty state without a device. Same as the iPhone
 * (GSecCoreUI/LoRaHomeViews.swift).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.PreviewParameter
import androidx.compose.ui.tooling.preview.PreviewParameterProvider
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.element.android.compound.theme.ElementTheme
import io.element.android.compound.tokens.generated.CompoundIcons
import io.element.android.features.lora.impl.R
import io.element.android.libraries.designsystem.preview.ElementPreview
import io.element.android.libraries.designsystem.preview.PreviewsDayNight
import io.element.android.libraries.designsystem.theme.components.DropdownMenu
import io.element.android.libraries.designsystem.theme.components.DropdownMenuItem
import io.element.android.libraries.designsystem.theme.components.Icon
import io.element.android.libraries.designsystem.theme.components.Scaffold
import io.element.android.libraries.designsystem.theme.components.Text
import io.element.android.libraries.designsystem.theme.components.TopAppBar

/** What the "+" of the groups segment offers (§12.8). */
enum class LoRaGroupAction { CreatePrivate, AddFromQr }

@Composable
internal fun LoRaHomeView(
    state: LoRaHomeState,
    chipText: String?,
    segment: LoRaSegment,
    onSegmentChange: (LoRaSegment) -> Unit,
    contentPadding: PaddingValues,
    onChip: () -> Unit,
    onConnect: () -> Unit,
    onOpenConversation: (String) -> Unit,
    onOpenContact: (String) -> Unit,
    onOutOfRange: () -> Unit,
    onNetworkOlder: () -> Unit,
    onNewConversation: () -> Unit,
    onAdd: () -> Unit,
    onGroupAction: (LoRaGroupAction) -> Unit,
    modifier: Modifier = Modifier,
    onBackClick: (() -> Unit)? = null,
) {
    var search by remember { mutableStateOf("") }
    var groupMenu by remember { mutableStateOf(false) }
    Scaffold(
        modifier = modifier,
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.gsec_lora_title), style = ElementTheme.typography.fontHeadingLgBold) },
                navigationIcon = { onBackClick?.let { io.element.android.libraries.designsystem.components.button.BackButton(onClick = it) } },
                actions = {
                    if (!state.isEmpty) {
                        Box(modifier = Modifier.padding(end = 12.dp)) {
                            when (segment) {
                                LoRaSegment.Groups -> {
                                    LoRaPlusButton(stringResource(R.string.gsec_lora_add), onClick = { groupMenu = true })
                                    DropdownMenu(expanded = groupMenu, onDismissRequest = { groupMenu = false }) {
                                        listOf(
                                            LoRaGroupAction.CreatePrivate to R.string.gsec_lora_group_create_private,
                                            LoRaGroupAction.AddFromQr to R.string.gsec_lora_group_add_qr,
                                        ).forEach { (action, label) ->
                                            DropdownMenuItem(
                                                text = { Text(stringResource(label)) },
                                                onClick = {
                                                    groupMenu = false
                                                    onGroupAction(action)
                                                },
                                            )
                                        }
                                    }
                                }
                                LoRaSegment.Conversations -> LoRaPlusButton(stringResource(R.string.gsec_lora_new_conversation), onClick = onNewConversation)
                                LoRaSegment.Contacts, LoRaSegment.Network -> LoRaPlusButton(stringResource(R.string.gsec_lora_add_title), onClick = onAdd)
                            }
                        }
                    }
                },
            )
        },
    ) { padding ->
        if (state.isEmpty) {
            LoRaEmptyState(
                onConnect = onConnect,
                modifier = Modifier
                    .padding(padding)
                    .consumeWindowInsets(padding)
                    .padding(contentPadding),
            )
        } else {
            LazyColumn(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
                    .consumeWindowInsets(padding),
                contentPadding = contentPadding,
            ) {
                item(key = "header") {
                    Column(
                        modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 4.dp, bottom = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        if (state.chip != null && chipText != null) {
                            LoRaChip(text = chipText, phase = state.chip.phase, onClick = onChip)
                        } else {
                            Text(
                                stringResource(R.string.gsec_lora_empty_connect),
                                modifier = Modifier.clickable(onClick = onConnect),
                                style = ElementTheme.typography.fontBodyLgMedium,
                                color = LoRaColors.Accent,
                            )
                        }
                        if (state.isBoardFull) BoardFullBanner(onOutOfRange)
                        LoRaSegmentedControl(segment, onSegmentChange)
                    }
                }
                when (segment) {
                    LoRaSegment.Conversations -> conversations(state, onOpenConversation)
                    LoRaSegment.Contacts -> contacts(state, search, { search = it }, onOpenContact, onOutOfRange)
                    LoRaSegment.Groups -> groups(state, onOpenConversation)
                    LoRaSegment.Network -> network(state, onNetworkOlder)
                }
            }
        }
    }
}

@Composable
private fun BoardFullBanner(onShow: () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(LoRaColors.Red.copy(alpha = 0.1f))
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(stringResource(R.string.gsec_lora_board_full_banner), style = ElementTheme.typography.fontBodyMdMedium, color = ElementTheme.colors.textPrimary)
        Text(
            stringResource(R.string.gsec_lora_board_full_action),
            modifier = Modifier.clickable(onClick = onShow),
            style = ElementTheme.typography.fontBodyMdRegular,
            color = LoRaColors.Accent,
        )
    }
}

/** iOS-like segmented control (gray track, white selected pill). */
@Composable
internal fun LoRaSegmentedControl(selected: LoRaSegment, onChange: (LoRaSegment) -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(9.dp))
            .background(ElementTheme.colors.bgSubtlePrimary)
            .padding(2.dp),
    ) {
        LoRaSegment.entries.forEach { segment ->
            val isSelected = segment == selected
            Box(
                modifier = Modifier
                    .weight(1f)
                    .then(if (isSelected) Modifier.shadow(1.dp, RoundedCornerShape(7.dp)) else Modifier)
                    .clip(RoundedCornerShape(7.dp))
                    .background(if (isSelected) ElementTheme.colors.bgCanvasDefault else Color.Transparent)
                    .clickable { onChange(segment) }
                    .padding(vertical = 7.dp, horizontal = 2.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    stringResource(segment.label()),
                    style = if (isSelected) ElementTheme.typography.fontBodySmMedium else ElementTheme.typography.fontBodySmRegular,
                    color = ElementTheme.colors.textPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

private fun LoRaSegment.label() = when (this) {
    LoRaSegment.Conversations -> R.string.gsec_lora_seg_conversations
    LoRaSegment.Contacts -> R.string.gsec_lora_seg_contacts
    LoRaSegment.Groups -> R.string.gsec_lora_seg_groups
    LoRaSegment.Network -> R.string.gsec_lora_seg_network
}

private fun LazyListScope.conversations(state: LoRaHomeState, onOpen: (String) -> Unit) {
    if (state.conversations.isEmpty()) {
        item(key = "conv-empty") { LoRaHint(stringResource(R.string.gsec_lora_conversations_empty)) }
    } else {
        items(state.conversations, key = { it.id }) { row -> LoRaConversationRow(row, onClick = { onOpen(row.id) }) }
    }
}

private fun LazyListScope.contacts(
    state: LoRaHomeState,
    search: String,
    onSearch: (String) -> Unit,
    onOpen: (String) -> Unit,
    onOutOfRange: () -> Unit,
) {
    item(key = "search") { LoRaSearchField(search, onSearch) }
    val query = search.trim()
    val rows = if (query.isEmpty()) state.contactsInRange else state.contactsInRange.filter { it.title.contains(query, ignoreCase = true) }
    if (rows.isEmpty() && state.outOfRangeCount == 0) {
        item(key = "contacts-empty") { LoRaHint(stringResource(R.string.gsec_lora_contacts_empty)) }
        return
    }
    if (rows.isNotEmpty()) {
        item(key = "in-range") { LoRaListHeader(stringResource(R.string.gsec_lora_contacts_in_range)) }
        items(rows, key = { "c-" + it.id }) { row -> LoRaContactRow(row, onClick = { onOpen(row.id) }) }
    }
    if (state.outOfRangeCount > 0) {
        item(key = "out-of-range") {
            LoRaDisclosureRow(stringResource(R.string.gsec_lora_contacts_out_of_range_row, state.outOfRangeCount), onClick = onOutOfRange)
        }
    }
}

private fun LazyListScope.groups(state: LoRaHomeState, onOpen: (String) -> Unit) {
    if (state.privateGroups.isEmpty()) {
        item(key = "groups-empty") { LoRaHint(stringResource(R.string.gsec_lora_groups_empty)) }
        return
    }
    item(key = "private") { LoRaListHeader(stringResource(R.string.gsec_lora_groups_private)) }
    items(state.privateGroups, key = { it.id }) { row -> LoRaConversationRow(row, onClick = { onOpen(row.id) }) }
}

private fun LazyListScope.network(state: LoRaHomeState, onOlder: () -> Unit) {
    item(key = "net-intro") {
        Text(
            stringResource(R.string.gsec_lora_network_intro),
            modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
            style = ElementTheme.typography.fontBodyMdRegular,
            color = ElementTheme.colors.textSecondary,
        )
    }
    if (state.networkLastHour.isEmpty() && state.networkLastDay.isEmpty() && state.networkOlderCount == 0) {
        item(key = "net-empty") { LoRaHint(stringResource(R.string.gsec_lora_network_empty)) }
        return
    }
    if (state.networkLastHour.isNotEmpty()) {
        item(key = "net-hour") { LoRaListHeader(stringResource(R.string.gsec_lora_network_last_hour, state.networkLastHour.size)) }
        items(state.networkLastHour, key = { "h-" + it.id }) { LoRaNetworkRow(it) }
    }
    if (state.networkLastDay.isNotEmpty()) {
        item(key = "net-day") { LoRaListHeader(stringResource(R.string.gsec_lora_network_last_day, state.networkLastDay.size)) }
        items(state.networkLastDay, key = { "d-" + it.id }) { LoRaNetworkRow(it) }
    }
    if (state.networkOlderCount > 0) {
        item(key = "net-older") { LoRaDisclosureRow(stringResource(R.string.gsec_lora_network_older, state.networkOlderCount), onClick = onOlder) }
    }
}

@Composable
private fun LoRaSearchField(value: String, onChange: (String) -> Unit) {
    Row(
        modifier = Modifier
            .padding(horizontal = 20.dp, vertical = 4.dp)
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(ElementTheme.colors.bgSubtlePrimary)
            .padding(10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(CompoundIcons.Search(), null, tint = ElementTheme.colors.iconSecondary, modifier = Modifier.size(20.dp))
        Box(modifier = Modifier.weight(1f)) {
            if (value.isEmpty()) {
                Text(stringResource(R.string.gsec_lora_contacts_search), style = ElementTheme.typography.fontBodyLgRegular, color = ElementTheme.colors.textSecondary)
            }
            BasicTextField(
                value = value,
                onValueChange = onChange,
                singleLine = true,
                textStyle = ElementTheme.typography.fontBodyLgRegular.copy(color = ElementTheme.colors.textPrimary),
                cursorBrush = SolidColor(LoRaColors.Accent),
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

/** §12.2 no device (mockup 06). */
@Composable
internal fun LoRaEmptyState(onConnect: () -> Unit, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        Spacer(Modifier.height(48.dp))
        Box(
            modifier = Modifier
                .size(112.dp)
                .clip(CircleShape)
                .background(LoRaColors.AccentSoft),
            contentAlignment = Alignment.Center,
        ) {
            Text("📡", style = ElementTheme.typography.fontBodyLgRegular.copy(fontSize = 52.sp))
        }
        Text(
            stringResource(R.string.gsec_lora_empty_title),
            style = ElementTheme.typography.fontHeadingLgBold,
            color = ElementTheme.colors.textPrimary,
            textAlign = TextAlign.Center,
        )
        Text(
            stringResource(R.string.gsec_lora_empty_body),
            style = ElementTheme.typography.fontBodyLgRegular,
            color = ElementTheme.colors.textSecondary,
            textAlign = TextAlign.Center,
        )
        Box(
            modifier = Modifier
                .padding(top = 8.dp)
                .fillMaxWidth()
                .clip(RoundedCornerShape(14.dp))
                .background(LoRaColors.Accent)
                .clickable(onClick = onConnect)
                .padding(vertical = 14.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(stringResource(R.string.gsec_lora_empty_connect), style = ElementTheme.typography.fontBodyLgMedium, color = Color.White)
        }
        Text(
            stringResource(R.string.gsec_lora_empty_hint),
            style = ElementTheme.typography.fontBodySmRegular,
            color = ElementTheme.colors.textSecondary,
            textAlign = TextAlign.Center,
        )
    }
}

internal class LoRaSegmentProvider : PreviewParameterProvider<LoRaSegment> {
    override val values = LoRaSegment.entries.asSequence()
}

@PreviewsDayNight
@Composable
internal fun LoRaHomeViewPreview(@PreviewParameter(LoRaSegmentProvider::class) segment: LoRaSegment) = ElementPreview {
    LoRaHomeView(
        state = LoRaPreviewData.home,
        chipText = "Geo Blue · connected",
        segment = segment,
        onSegmentChange = {},
        contentPadding = PaddingValues(),
        onChip = {},
        onConnect = {},
        onOpenConversation = {},
        onOpenContact = {},
        onOutOfRange = {},
        onNetworkOlder = {},
        onNewConversation = {},
        onAdd = {},
        onGroupAction = {},
    )
}

@PreviewsDayNight
@Composable
internal fun LoRaHomeEmptyPreview() = ElementPreview {
    LoRaHomeView(
        state = LoRaHomeState(isEmpty = true),
        chipText = null,
        segment = LoRaSegment.Conversations,
        onSegmentChange = {},
        contentPadding = PaddingValues(),
        onChip = {},
        onConnect = {},
        onOpenConversation = {},
        onOpenContact = {},
        onOutOfRange = {},
        onNetworkOlder = {},
        onNewConversation = {},
        onAdd = {},
        onGroupAction = {},
    )
}

@PreviewsDayNight
@Composable
internal fun LoRaHomeBoardFullPreview() = ElementPreview {
    LoRaHomeView(
        state = LoRaPreviewData.home.copy(isBoardFull = true),
        chipText = "Geo Blue · connected",
        segment = LoRaSegment.Contacts,
        onSegmentChange = {},
        contentPadding = PaddingValues(),
        onChip = {},
        onConnect = {},
        onOpenConversation = {},
        onOpenContact = {},
        onOutOfRange = {},
        onNetworkOlder = {},
        onNewConversation = {},
        onAdd = {},
        onGroupAction = {},
    )
}
