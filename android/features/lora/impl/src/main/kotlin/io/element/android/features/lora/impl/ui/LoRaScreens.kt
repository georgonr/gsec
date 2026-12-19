/*
 * GSEC (LORA-PHASE2): the pushed LoRa screens — contact profile (mockup 05), LoRa device (07) and its details, "Add
 * LoRa contact" (09), manual entry, "Out of range" (02b), older network nodes, the QR code, the QR scanner, the gsec DM
 * picker, the new conversation picker and the scan list. Same as the iPhone (GSecCoreUI/LoRaScreens.swift).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.ui

import android.content.ClipData
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.toClipEntry
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.element.android.compound.theme.ElementTheme
import io.element.android.compound.tokens.generated.CompoundIcons
import io.element.android.features.lora.impl.R
import io.element.android.libraries.designsystem.preview.ElementPreview
import io.element.android.libraries.designsystem.preview.PreviewsDayNight
import io.element.android.libraries.designsystem.theme.components.CircularProgressIndicator
import io.element.android.libraries.designsystem.theme.components.Icon
import io.element.android.libraries.designsystem.theme.components.IconButton
import io.element.android.libraries.designsystem.theme.components.Text
import io.element.android.libraries.qrcode.QrCodeImage
import kotlinx.coroutines.launch

// region profile (§12.7)

@Composable
internal fun LoRaProfileView(
    state: LoRaProfileState,
    routeMessage: String?,
    isFindingRoute: Boolean,
    onBackClick: () -> Unit,
    onWriteLoRa: () -> Unit,
    onWriteInternet: () -> Unit,
    onShareQr: () -> Unit,
    onRename: () -> Unit,
    onFindRoute: () -> Unit,
    onRemove: () -> Unit,
    modifier: Modifier = Modifier,
) {
    LoRaScreenScaffold(
        title = "",
        onBackClick = onBackClick,
        modifier = modifier,
        actions = {
            IconButton(onClick = onRename) { Icon(CompoundIcons.Edit(), stringResource(R.string.gsec_lora_profile_rename), tint = LoRaColors.Accent) }
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding)
                .verticalScroll(rememberScrollState())
                .padding(bottom = 24.dp),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                LoRaAvatar(state.title, LoRaAvatarKind.Person, size = 110.dp)
                Text(state.title, style = ElementTheme.typography.fontHeadingLgBold, color = ElementTheme.colors.textPrimary, textAlign = TextAlign.Center)
                Text(state.subtitle, style = ElementTheme.typography.fontBodyLgRegular, color = ElementTheme.colors.textSecondary)
                Row(modifier = Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    ActionTile("📡", stringResource(R.string.gsec_lora_profile_write_lora), LoRaColors.Accent, onWriteLoRa, Modifier.weight(1f))
                    if (state.gsecUser != null) {
                        ActionTile("🌐", stringResource(R.string.gsec_lora_profile_write_internet), LoRaColors.Blue, onWriteInternet, Modifier.weight(1f))
                    }
                    ActionTile("▦", stringResource(R.string.gsec_lora_profile_share_qr), LoRaColors.Accent, onShareQr, Modifier.weight(1f))
                }
            }
            LoRaSection(header = stringResource(R.string.gsec_lora_profile_section_range)) {
                LoRaSectionRow(stringResource(R.string.gsec_lora_profile_last_heard), value = state.lastHeard)
                LoRaSectionDivider()
                LoRaSectionRow(stringResource(R.string.gsec_lora_profile_route), subtitle = state.routeExplanation, value = state.route)
                state.signal?.let { signal ->
                    LoRaSectionDivider()
                    LoRaSectionRow(stringResource(R.string.gsec_lora_profile_signal), subtitle = signal.value, value = signal.word) {
                        LoRaSignalBars(signal.bars)
                    }
                }
                LoRaSectionDivider()
                LoRaSectionRow(
                    stringResource(R.string.gsec_lora_profile_find_route),
                    titleColor = LoRaColors.Accent,
                    onClick = if (isFindingRoute) null else onFindRoute,
                ) {
                    if (isFindingRoute) CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                }
                routeMessage?.let {
                    Text(
                        it,
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp),
                        style = ElementTheme.typography.fontBodyMdRegular,
                        color = ElementTheme.colors.textSecondary,
                    )
                }
            }
            state.gsecUser?.let { user ->
                LoRaSection(header = "gSec", footer = stringResource(R.string.gsec_lora_profile_separate_footer)) {
                    LoRaSectionRow(
                        stringResource(R.string.gsec_lora_profile_gsec_account),
                        subtitle = stringResource(R.string.gsec_lora_profile_keys_exchanged),
                        value = user,
                    )
                }
            }
            if (state.isSaved) {
                LoRaSection {
                    LoRaSectionRow(stringResource(R.string.gsec_lora_profile_remove), titleColor = LoRaColors.Red, onClick = onRemove)
                }
            }
        }
    }
}

@Composable
private fun ActionTile(icon: String, title: String, color: Color, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier
            .heightIn(min = 84.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(ElementTheme.colors.bgSubtleSecondary)
            .clickable(onClick = onClick)
            .padding(horizontal = 6.dp, vertical = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
    ) {
        Text(icon, color = color, style = ElementTheme.typography.fontBodyLgRegular.copy(fontSize = 22.sp))
        Text(title, style = ElementTheme.typography.fontBodyMdRegular, color = color, textAlign = TextAlign.Center, maxLines = 2)
    }
}

// endregion

// region device (§12.10)

@Composable
internal fun LoRaDeviceView(
    state: LoRaDeviceState,
    statusText: String,
    onBackClick: () -> Unit,
    onDetails: () -> Unit,
    onRename: () -> Unit,
    onChooseOther: () -> Unit,
    onConnect: () -> Unit,
    onDisconnect: () -> Unit,
    onForget: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val statusColor = when (state.phase) {
        LoRaDevicePhase.Connected -> LoRaColors.Direct
        LoRaDevicePhase.Connecting -> LoRaColors.Orange
        LoRaDevicePhase.PairingFailed -> LoRaColors.Red
        else -> ElementTheme.colors.textSecondary
    }
    LoRaScreenScaffold(title = stringResource(R.string.gsec_lora_device_title), onBackClick = onBackClick, modifier = modifier) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding)
                .verticalScroll(rememberScrollState())
                .padding(bottom = 24.dp),
        ) {
            LoRaSection {
                Row(
                    modifier = Modifier.padding(16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(60.dp)
                            .clip(RoundedCornerShape(14.dp))
                            .background(LoRaColors.AccentSoft),
                        contentAlignment = Alignment.Center,
                    ) { Text("📡", style = ElementTheme.typography.fontBodyLgRegular.copy(fontSize = 30.sp)) }
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(state.name ?: stringResource(R.string.gsec_lora_device), style = ElementTheme.typography.fontHeadingSmMedium, color = ElementTheme.colors.textPrimary)
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Box(
                                modifier = Modifier
                                    .size(10.dp)
                                    .clip(CircleShape)
                                    .background(statusColor)
                            )
                            Text(statusText, style = ElementTheme.typography.fontBodyMdRegular, color = statusColor)
                        }
                    }
                }
            }
            if (state.phase == LoRaDevicePhase.Connected) {
                LoRaSection(
                    header = stringResource(R.string.gsec_lora_device_section_status),
                    footer = stringResource(R.string.gsec_lora_device_background_footer_android),
                ) {
                    state.battery?.let {
                        LoRaSectionRow(stringResource(R.string.gsec_lora_device_battery), value = it)
                        LoRaSectionDivider()
                    }
                    state.reception?.let { reception ->
                        LoRaSectionRow(stringResource(R.string.gsec_lora_device_radio_reception), value = reception.word) {
                            if (reception.bars > 0) LoRaSignalBars(reception.bars)
                        }
                        LoRaSectionDivider()
                    }
                    LoRaSectionRow(
                        stringResource(R.string.gsec_lora_device_background),
                        subtitle = stringResource(R.string.gsec_lora_device_background_sub),
                        value = stringResource(if (state.background) R.string.gsec_lora_device_background_value else R.string.gsec_lora_device_background_value_no),
                    )
                    LoRaSectionDivider()
                    LoRaSectionRow(stringResource(R.string.gsec_lora_device_details), chevron = true, onClick = onDetails)
                }
                state.myName?.let { name ->
                    LoRaSection(header = stringResource(R.string.gsec_lora_device_my_name)) {
                        LoRaSectionRow(name, chevron = true, onClick = onRename)
                    }
                }
            } else if (state.phase == LoRaDevicePhase.Connecting) {
                LoRaSection { PinNote() }
            }
            state.notice?.let { notice ->
                LoRaSection {
                    Text(notice, modifier = Modifier.padding(16.dp), style = ElementTheme.typography.fontBodySmRegular, color = ElementTheme.colors.textSecondary)
                }
            }
            LoRaSection {
                LoRaSectionRow(stringResource(R.string.gsec_lora_device_choose_other), titleColor = LoRaColors.Accent, onClick = onChooseOther)
                if (state.name != null) {
                    when (state.phase) {
                        LoRaDevicePhase.Disconnected, LoRaDevicePhase.BluetoothOff, LoRaDevicePhase.PairingFailed -> {
                            LoRaSectionDivider()
                            LoRaSectionRow(stringResource(R.string.gsec_lora_connect), titleColor = LoRaColors.Blue, onClick = onConnect)
                        }
                        LoRaDevicePhase.Connected, LoRaDevicePhase.Connecting -> {
                            LoRaSectionDivider()
                            LoRaSectionRow(stringResource(R.string.gsec_lora_device_disconnect), titleColor = LoRaColors.Accent, onClick = onDisconnect)
                        }
                        LoRaDevicePhase.NoDevice -> Unit
                    }
                    LoRaSectionDivider()
                    LoRaSectionRow(stringResource(R.string.gsec_lora_device_forget), titleColor = LoRaColors.Red, onClick = onForget)
                }
            }
        }
    }
}

@Composable
internal fun PinNote() {
    Row(modifier = Modifier.padding(16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(CompoundIcons.KeySolid(), null, tint = LoRaColors.Accent, modifier = Modifier.size(18.dp))
        Text(stringResource(R.string.gsec_lora_pin_hint), style = ElementTheme.typography.fontBodySmRegular, color = ElementTheme.colors.textPrimary)
    }
}

/** „Podrobnosti“: radio, firmware, voltage, capacities. */
@Composable
internal fun LoRaDeviceDetailsView(state: LoRaDeviceState, onBackClick: () -> Unit, modifier: Modifier = Modifier) {
    LoRaScreenScaffold(title = stringResource(R.string.gsec_lora_device_details), onBackClick = onBackClick, modifier = modifier) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding)
                .verticalScroll(rememberScrollState()),
        ) {
            LoRaSection {
                val rows = listOfNotNull(
                    state.radio?.let { stringResource(R.string.gsec_lora_device_radio) to it },
                    state.firmware?.let { stringResource(R.string.gsec_lora_device_firmware) to it },
                    state.voltage?.let { stringResource(R.string.gsec_lora_device_voltage) to it },
                    state.contactsCapacity?.let { it to null },
                    state.groupsCapacity?.let { it to null },
                )
                rows.forEachIndexed { index, (title, value) ->
                    if (index > 0) LoRaSectionDivider()
                    LoRaSectionRow(title, value = value)
                }
            }
        }
    }
}

/** Search results while pairing (without the system companion picker). */
@Composable
internal fun LoRaScanView(
    devices: List<LoRaFoundDevice>,
    problem: String?,
    onBackClick: () -> Unit,
    onSelect: (LoRaFoundDevice) -> Unit,
    modifier: Modifier = Modifier,
) {
    LoRaScreenScaffold(title = stringResource(R.string.gsec_lora_find), onBackClick = onBackClick, modifier = modifier) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding)
                .verticalScroll(rememberScrollState()),
        ) {
            LoRaSection(footer = stringResource(R.string.gsec_lora_pin_hint)) {
                if (problem != null) {
                    Text(problem, modifier = Modifier.padding(16.dp), style = ElementTheme.typography.fontBodyMdRegular, color = ElementTheme.colors.textSecondary)
                } else if (devices.isEmpty()) {
                    Row(modifier = Modifier.padding(16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                        Text(stringResource(R.string.gsec_lora_searching), style = ElementTheme.typography.fontBodyLgRegular, color = ElementTheme.colors.textSecondary)
                    }
                    Text(
                        stringResource(R.string.gsec_lora_no_devices_hint),
                        modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp),
                        style = ElementTheme.typography.fontBodySmRegular,
                        color = ElementTheme.colors.textSecondary,
                    )
                }
                devices.forEachIndexed { index, device ->
                    if (index > 0) LoRaSectionDivider()
                    LoRaSectionRow(device.name, subtitle = device.address, value = "${device.rssi} dBm", onClick = { onSelect(device) })
                }
            }
        }
    }
}

// endregion

// region add (§12.9)

@Composable
internal fun LoRaAddView(
    state: LoRaAddState,
    onBackClick: () -> Unit,
    onScanQr: () -> Unit,
    onFromGsec: () -> Unit,
    onManual: () -> Unit,
    onAddHeard: (String) -> Unit,
    onShareMine: () -> Unit,
    onAnnounce: () -> Unit,
    modifier: Modifier = Modifier,
) {
    LoRaScreenScaffold(title = stringResource(R.string.gsec_lora_add_title), onBackClick = onBackClick, modifier = modifier) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding)
                .verticalScroll(rememberScrollState())
                .padding(bottom = 24.dp),
        ) {
            LoRaSection(footer = stringResource(R.string.gsec_lora_add_gsec_footer)) {
                IconRow(CompoundIcons.QrCode(), stringResource(R.string.gsec_lora_add_scan_qr), onScanQr)
                LoRaSectionDivider()
                IconRow(CompoundIcons.UserProfile(), stringResource(R.string.gsec_lora_add_from_gsec), onFromGsec, chevron = true)
                LoRaSectionDivider()
                IconRow(CompoundIcons.Key(), stringResource(R.string.gsec_lora_add_manual), onManual)
            }
            if (state.heardNearby.isNotEmpty()) {
                LoRaSection(header = stringResource(R.string.gsec_lora_add_heard_nearby)) {
                    state.heardNearby.forEachIndexed { index, row ->
                        if (index > 0) LoRaSectionDivider()
                        LoRaSectionRow(row.title, subtitle = "${row.heard} · ${row.route}") {
                            Text(
                                stringResource(R.string.gsec_lora_add),
                                modifier = Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .clickable { onAddHeard(row.id) }
                                    .padding(horizontal = 8.dp, vertical = 4.dp),
                                style = ElementTheme.typography.fontBodyLgMedium,
                                color = LoRaColors.Accent,
                            )
                        }
                    }
                }
            }
            LoRaSection(header = stringResource(R.string.gsec_lora_add_my_contact), footer = stringResource(R.string.gsec_lora_add_announce_footer)) {
                LoRaSectionRow(
                    stringResource(R.string.gsec_lora_add_share_mine),
                    titleColor = if (state.ownContactLink != null) LoRaColors.Accent else ElementTheme.colors.textDisabled,
                    onClick = if (state.ownContactLink != null) onShareMine else null,
                )
                LoRaSectionDivider()
                LoRaSectionRow(stringResource(R.string.gsec_lora_add_announce), titleColor = LoRaColors.Accent, onClick = onAnnounce)
            }
        }
    }
}

@Composable
private fun IconRow(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, onClick: () -> Unit, chevron: Boolean = false) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(icon, null, tint = LoRaColors.Accent, modifier = Modifier.size(22.dp))
        Text(title, modifier = Modifier.weight(1f), style = ElementTheme.typography.fontBodyLgRegular, color = LoRaColors.Accent)
        if (chevron) Icon(CompoundIcons.ChevronRight(), null, tint = ElementTheme.colors.iconTertiary, modifier = Modifier.size(18.dp))
    }
}

/** "Enter manually (public key)". */
@Composable
internal fun LoRaManualAddView(
    publicKey: String,
    name: String,
    error: String?,
    onPublicKeyChange: (String) -> Unit,
    onNameChange: (String) -> Unit,
    onBackClick: () -> Unit,
    onAdd: () -> Unit,
    modifier: Modifier = Modifier,
) {
    LoRaScreenScaffold(title = stringResource(R.string.gsec_lora_add_manual), onBackClick = onBackClick, modifier = modifier) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding)
                .verticalScroll(rememberScrollState()),
        ) {
            LoRaSection(header = stringResource(R.string.gsec_lora_public_key), footer = error) {
                PlainField(publicKey, onPublicKeyChange, stringResource(R.string.gsec_lora_public_key_placeholder), monospace = true)
            }
            LoRaSection {
                PlainField(name, onNameChange, stringResource(R.string.gsec_lora_contact_name_optional))
            }
            LoRaSection {
                LoRaSectionRow(
                    stringResource(R.string.gsec_lora_add),
                    titleColor = if (publicKey.isNotEmpty()) LoRaColors.Accent else ElementTheme.colors.textDisabled,
                    onClick = if (publicKey.isNotEmpty()) onAdd else null,
                )
            }
        }
    }
}

@Composable
private fun PlainField(value: String, onChange: (String) -> Unit, placeholder: String, monospace: Boolean = false) {
    val style = ElementTheme.typography.fontBodyLgRegular.let { if (monospace) it.copy(fontFamily = FontFamily.Monospace) else it }
    Box(modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp)) {
        if (value.isEmpty()) Text(placeholder, style = style, color = ElementTheme.colors.textSecondary)
        BasicTextField(
            value = value,
            onValueChange = onChange,
            textStyle = style.copy(color = ElementTheme.colors.textPrimary),
            cursorBrush = SolidColor(LoRaColors.Accent),
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

// endregion

// region lists

/** „Mimo dosahu“ (mockup 02b). */
@Composable
internal fun LoRaOutOfRangeView(
    state: LoRaOutOfRangeState,
    onBackClick: () -> Unit,
    onOpen: (String) -> Unit,
    onCleanup: () -> Unit,
    modifier: Modifier = Modifier,
) {
    LoRaScreenScaffold(title = stringResource(R.string.gsec_lora_out_of_range_title), onBackClick = onBackClick, modifier = modifier) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding),
        ) {
            item {
                Text(
                    stringResource(R.string.gsec_lora_out_of_range_body),
                    modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
                    style = ElementTheme.typography.fontBodyMdRegular,
                    color = ElementTheme.colors.textSecondary,
                )
            }
            items(state.rows, key = { it.id }) { row -> LoRaContactRow(row, onClick = { onOpen(row.id) }) }
            if (state.cleanupKeys.isNotEmpty()) {
                item {
                    LoRaSection(footer = stringResource(R.string.gsec_lora_cleanup_hint)) {
                        LoRaSectionRow(
                            stringResource(R.string.gsec_lora_cleanup_action, state.cleanupKeys.size),
                            titleColor = LoRaColors.Red,
                            onClick = onCleanup,
                        )
                    }
                }
            }
        }
    }
}

/** Older network nodes (more than 24 h). */
@Composable
internal fun LoRaNetworkListView(rows: List<LoRaNetworkRowState>, onBackClick: () -> Unit, modifier: Modifier = Modifier) {
    LoRaScreenScaffold(title = stringResource(R.string.gsec_lora_network_older_title), onBackClick = onBackClick, modifier = modifier) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding),
        ) {
            items(rows, key = { it.id }) { LoRaNetworkRow(it) }
        }
    }
}

/** "New conversation": saved people. */
@Composable
internal fun LoRaContactPickerView(rows: List<LoRaContactRowState>, onBackClick: () -> Unit, onPick: (String) -> Unit, modifier: Modifier = Modifier) {
    LoRaScreenScaffold(title = stringResource(R.string.gsec_lora_new_conversation), onBackClick = onBackClick, modifier = modifier) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding),
        ) {
            if (rows.isEmpty()) item { LoRaHint(stringResource(R.string.gsec_lora_contacts_empty)) }
            items(rows, key = { it.id }) { row -> LoRaContactRow(row, onClick = { onPick(row.id) }) }
        }
    }
}

/** "Choose from gSec contacts": encrypted one-to-one DMs. */
@Composable
internal fun LoRaGsecPickerView(
    rooms: List<LoRaGsecRoomState>?,
    onBackClick: () -> Unit,
    onPick: (LoRaGsecRoomState) -> Unit,
    modifier: Modifier = Modifier,
) {
    LoRaScreenScaffold(title = stringResource(R.string.gsec_lora_add_from_gsec), onBackClick = onBackClick, modifier = modifier) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding),
        ) {
            when {
                rooms == null -> item {
                    Box(modifier = Modifier
                        .fillMaxWidth()
                        .padding(24.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
                }
                rooms.isEmpty() -> item { LoRaHint(stringResource(R.string.gsec_lora_add_gsec_empty)) }
                else -> items(rooms, key = { it.id }) { room ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onPick(room) }
                            .padding(horizontal = 20.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(36.dp)
                                .clip(CircleShape)
                                .background(ElementTheme.colors.bgSubtlePrimary),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(room.name.take(1).uppercase(), style = ElementTheme.typography.fontBodyLgMedium, color = ElementTheme.colors.textPrimary)
                        }
                        Text(room.name, style = ElementTheme.typography.fontBodyLgRegular, color = ElementTheme.colors.textPrimary)
                    }
                }
            }
        }
    }
}

// endregion

// region QR (§5)

/** A QR code with a caption and "Copy link". */
@Composable
internal fun LoRaQrView(title: String, link: String, onBackClick: () -> Unit, modifier: Modifier = Modifier, showCode: Boolean = true) {
    val clipboard = LocalClipboard.current
    val scope = rememberCoroutineScope()
    LoRaScreenScaffold(title = "", onBackClick = onBackClick, modifier = modifier) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding)
                .verticalScroll(rememberScrollState())
                .padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            Text(title, style = ElementTheme.typography.fontHeadingMdBold, color = ElementTheme.colors.textPrimary, textAlign = TextAlign.Center)
            Box(
                modifier = Modifier
                    .size(292.dp)
                    .clip(RoundedCornerShape(20.dp))
                    .background(Color.White)
                    .padding(16.dp),
                contentAlignment = Alignment.Center,
            ) {
                if (showCode) QrCodeImage(data = link, modifier = Modifier.fillMaxSize(), forceMaxBrightness = false)
            }
            Text(
                link,
                style = ElementTheme.typography.fontBodySmRegular.copy(fontFamily = FontFamily.Monospace),
                color = ElementTheme.colors.textSecondary,
                textAlign = TextAlign.Center,
            )
            Text(
                stringResource(R.string.gsec_lora_group_copy_link),
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .clickable { scope.launch { clipboard.setClipEntry(ClipData.newPlainText("LoRa", link).toClipEntry()) } }
                    .padding(8.dp),
                style = ElementTheme.typography.fontBodyLgMedium,
                color = LoRaColors.Accent,
            )
        }
    }
}

// endregion

// region previews

@PreviewsDayNight
@Composable
internal fun LoRaProfileViewPreview() = ElementPreview {
    LoRaProfileView(
        state = LoRaPreviewData.profile,
        routeMessage = null,
        isFindingRoute = false,
        onBackClick = {},
        onWriteLoRa = {},
        onWriteInternet = {},
        onShareQr = {},
        onRename = {},
        onFindRoute = {},
        onRemove = {},
    )
}

@PreviewsDayNight
@Composable
internal fun LoRaDeviceViewPreview() = ElementPreview {
    LoRaDeviceView(
        state = LoRaPreviewData.device,
        statusText = "Connected via Bluetooth",
        onBackClick = {},
        onDetails = {},
        onRename = {},
        onChooseOther = {},
        onConnect = {},
        onDisconnect = {},
        onForget = {},
    )
}

@PreviewsDayNight
@Composable
internal fun LoRaDeviceConnectingPreview() = ElementPreview {
    LoRaDeviceView(
        state = LoRaDeviceState(name = LoRaPreviewData.DEVICE, phase = LoRaDevicePhase.Connecting),
        statusText = "Connecting…",
        onBackClick = {},
        onDetails = {},
        onRename = {},
        onChooseOther = {},
        onConnect = {},
        onDisconnect = {},
        onForget = {},
    )
}

@PreviewsDayNight
@Composable
internal fun LoRaDeviceDetailsViewPreview() = ElementPreview {
    LoRaDeviceDetailsView(state = LoRaPreviewData.device, onBackClick = {})
}

@PreviewsDayNight
@Composable
internal fun LoRaScanViewPreview() = ElementPreview {
    LoRaScanView(devices = LoRaPreviewData.foundDevices, problem = null, onBackClick = {}, onSelect = {})
}

@PreviewsDayNight
@Composable
internal fun LoRaAddViewPreview() = ElementPreview {
    LoRaAddView(
        state = LoRaPreviewData.add,
        onBackClick = {},
        onScanQr = {},
        onFromGsec = {},
        onManual = {},
        onAddHeard = {},
        onShareMine = {},
        onAnnounce = {},
    )
}

@PreviewsDayNight
@Composable
internal fun LoRaManualAddViewPreview() = ElementPreview {
    LoRaManualAddView(
        publicKey = "a1b2c3",
        name = "Tomas",
        error = "The public key must have 64 hexadecimal characters.",
        onPublicKeyChange = {},
        onNameChange = {},
        onBackClick = {},
        onAdd = {},
    )
}

@PreviewsDayNight
@Composable
internal fun LoRaOutOfRangeViewPreview() = ElementPreview {
    LoRaOutOfRangeView(state = LoRaPreviewData.outOfRange, onBackClick = {}, onOpen = {}, onCleanup = {})
}

@PreviewsDayNight
@Composable
internal fun LoRaNetworkListViewPreview() = ElementPreview {
    LoRaNetworkListView(rows = LoRaPreviewData.networkDay + LoRaPreviewData.networkHour, onBackClick = {})
}

@PreviewsDayNight
@Composable
internal fun LoRaContactPickerViewPreview() = ElementPreview {
    LoRaContactPickerView(rows = LoRaPreviewData.contacts, onBackClick = {}, onPick = {})
}

@PreviewsDayNight
@Composable
internal fun LoRaGsecPickerViewPreview() = ElementPreview {
    LoRaGsecPickerView(rooms = LoRaPreviewData.gsecRooms, onBackClick = {}, onPick = {})
}

@PreviewsDayNight
@Composable
internal fun LoRaQrViewPreview() = ElementPreview {
    LoRaQrView(title = "Jano", link = LoRaPreviewData.add.ownContactLink.orEmpty(), onBackClick = {})
}

// endregion
