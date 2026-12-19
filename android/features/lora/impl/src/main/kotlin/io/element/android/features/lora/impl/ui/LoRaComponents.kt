/*
 * GSEC (LORA-PHASE2): the LoRa look (mockups 01–09), same as the iPhone (GSecCoreUI/LoRaComponents.swift): the orange
 * accent #E8590C only inside the LoRa world, avatars with the 📡 badge, signal bars, the device chip, list rows,
 * grouped sections.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.ui

import android.Manifest
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.element.android.compound.theme.ElementTheme
import io.element.android.compound.tokens.generated.CompoundIcons
import io.element.android.features.lora.impl.R
import io.element.android.libraries.designsystem.components.button.BackButton
import io.element.android.libraries.designsystem.theme.components.Icon
import io.element.android.libraries.designsystem.theme.components.Scaffold
import io.element.android.libraries.designsystem.theme.components.Text
import io.element.android.libraries.designsystem.theme.components.TopAppBar

object LoRaColors {
    /** #E8590C. */
    val Accent = Color(0xFFE8590C)
    val AccentSoft = Accent.copy(alpha = 0.12f)
    /** Text on the light orange banner. */
    val AccentDark = Color(0xFF8C400D)
    val Direct = Color(0xFF34C759)
    val Red = Color(0xFFFF3B30)
    val Orange = Color(0xFFFF9500)
    val Gray = Color(0xFF8E8E93)
    val Blue = Color(0xFF007AFF)
    val Purple = Color(0xFFAF52DE)
    val WarningSoft = Color(0xFFFFCC00).copy(alpha = 0.18f)
    val WarningText = Color(0xFF735C0D)
    val ErrorBubble = Accent.copy(alpha = 0.22f)
    val ErrorBubbleText = Color(0xFF732E05)

    /** iOS palette of person / private group avatars (teal, brown, indigo, green, cyan, pink, blue, mint). */
    val AvatarPalette = listOf(
        Color(0xFF30B0C7),
        Color(0xFFA2845E),
        Color(0xFF5856D6),
        Color(0xFF34C759),
        Color(0xFF32ADE6),
        Color(0xFFFF2D55),
        Color(0xFF007AFF),
        Color(0xFF00C7BE),
    )
}

/** Permissions LoRa needs for a scan / connection on this Android version. */
internal fun loraScanPermissions(): List<String> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
    listOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
} else {
    listOf(Manifest.permission.ACCESS_FINE_LOCATION)
}

@Composable
internal fun antennaIcon(): ImageVector = ImageVector.vectorResource(R.drawable.ic_gsec_lora_antenna)

internal fun initials(title: String): String {
    val words = title.split(' ', '-', '_').filter { it.isNotBlank() }.take(2)
    return words.mapNotNull { it.firstOrNull()?.uppercaseChar() }.joinToString("").ifEmpty { "?" }
}

private fun avatarColor(title: String, kind: LoRaAvatarKind): Color = when (kind) {
    LoRaAvatarKind.PublicGroup, LoRaAvatarKind.Repeater -> LoRaColors.Gray
    LoRaAvatarKind.RoomServer -> LoRaColors.Purple
    LoRaAvatarKind.Sensor -> LoRaColors.Orange
    LoRaAvatarKind.Person, LoRaAvatarKind.PrivateGroup -> {
        var sum = 0
        title.forEach { sum = (sum * 31 + it.code) and 0xFFFF }
        LoRaColors.AvatarPalette[sum % LoRaColors.AvatarPalette.size]
    }
}

/** A round avatar: initials (persons, with the 📡 badge), 🔒 (private group), # (public group) or a node symbol. */
@Composable
internal fun LoRaAvatar(title: String, kind: LoRaAvatarKind, modifier: Modifier = Modifier, size: Dp = 52.dp) {
    Box(modifier = modifier.size(size)) {
        Box(
            modifier = Modifier
                .size(size)
                .clip(CircleShape)
                .background(avatarColor(title, kind)),
            contentAlignment = Alignment.Center,
        ) {
            val fontSize = (size.value * 0.36f).sp
            when (kind) {
                LoRaAvatarKind.Person -> Text(initials(title), color = Color.White, style = ElementTheme.typography.fontBodyLgRegular.copy(fontSize = fontSize, fontWeight = FontWeight.SemiBold))
                LoRaAvatarKind.PrivateGroup -> Text("🔒", style = ElementTheme.typography.fontBodyLgRegular.copy(fontSize = (size.value * 0.4f).sp))
                LoRaAvatarKind.PublicGroup -> Text("#", color = Color.White, style = ElementTheme.typography.fontBodyLgRegular.copy(fontSize = (size.value * 0.44f).sp, fontWeight = FontWeight.SemiBold))
                LoRaAvatarKind.Repeater -> Icon(CompoundIcons.Restart(), null, tint = Color.White, modifier = Modifier.size(size * 0.45f))
                LoRaAvatarKind.RoomServer -> Icon(CompoundIcons.Grid(), null, tint = Color.White, modifier = Modifier.size(size * 0.45f))
                LoRaAvatarKind.Sensor -> Icon(CompoundIcons.Info(), null, tint = Color.White, modifier = Modifier.size(size * 0.45f))
            }
        }
        if (kind == LoRaAvatarKind.Person) {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .offset(x = size * 0.06f, y = size * 0.04f)
                    .size(size * 0.42f)
                    .clip(CircleShape)
                    .background(ElementTheme.colors.bgCanvasDefault),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    modifier = Modifier
                        .size(size * 0.36f)
                        .clip(CircleShape)
                        .background(LoRaColors.Accent),
                    contentAlignment = Alignment.Center,
                ) {
                    Text("📡", style = ElementTheme.typography.fontBodyLgRegular.copy(fontSize = (size.value * 0.2f).sp))
                }
            }
        }
    }
}

/** Signal bars: 1…3 of 4 filled +1 (green; weak = orange). */
@Composable
internal fun LoRaSignalBars(bars: Int, modifier: Modifier = Modifier) {
    val filled = (bars + 1).coerceAtMost(4)
    val color = if (bars >= 2) LoRaColors.Direct else LoRaColors.Orange
    Row(modifier = modifier, horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.Bottom) {
        repeat(4) { index ->
            Box(
                modifier = Modifier
                    .width(4.dp)
                    .height((6 + index * 3).dp)
                    .clip(RoundedCornerShape(1.dp))
                    .background(if (index < filled) color else ElementTheme.colors.textSecondary.copy(alpha = 0.3f))
            )
        }
    }
}

internal fun phaseColor(phase: LoRaDevicePhase): Color = when (phase) {
    LoRaDevicePhase.Connected -> LoRaColors.Direct
    LoRaDevicePhase.Connecting -> LoRaColors.Orange
    LoRaDevicePhase.PairingFailed -> LoRaColors.Red
    else -> LoRaColors.Gray
}

/** §12.1 the device chip: dot, 📡, "Geo Blue · connected", chevron. */
@Composable
internal fun LoRaChip(text: String, phase: LoRaDevicePhase, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .clip(CircleShape)
            .background(LoRaColors.AccentSoft)
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .size(9.dp)
                .clip(CircleShape)
                .background(phaseColor(phase))
        )
        Text("📡", style = ElementTheme.typography.fontBodyLgRegular)
        Text(text, style = ElementTheme.typography.fontBodyLgRegular, color = ElementTheme.colors.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Icon(CompoundIcons.ChevronRight(), null, tint = ElementTheme.colors.iconSecondary, modifier = Modifier.size(16.dp))
    }
}

/** §12.3 a conversation / group row. */
@Composable
internal fun LoRaConversationRow(row: LoRaConversationRowState, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        LoRaAvatar(row.title, row.avatar)
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    row.title,
                    modifier = Modifier.weight(1f),
                    style = ElementTheme.typography.fontBodyLgMedium,
                    color = ElementTheme.colors.textPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                row.time?.let {
                    Spacer(Modifier.width(8.dp))
                    Text(
                        it,
                        style = ElementTheme.typography.fontBodyMdRegular,
                        color = if (row.unread > 0) LoRaColors.Accent else ElementTheme.colors.textSecondary,
                    )
                }
            }
            Row(verticalAlignment = Alignment.Top) {
                Text(
                    text = previewText(row),
                    modifier = Modifier.weight(1f),
                    style = ElementTheme.typography.fontBodyMdRegular,
                    color = ElementTheme.colors.textSecondary,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                if (row.unread > 0) {
                    Spacer(Modifier.width(8.dp))
                    Box(
                        modifier = Modifier
                            .defaultMinSize(minWidth = 24.dp, minHeight = 24.dp)
                            .clip(CircleShape)
                            .background(LoRaColors.Accent)
                            .padding(horizontal = 7.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text("${row.unread}", color = Color.White, style = ElementTheme.typography.fontBodyMdMedium)
                    }
                }
            }
            row.caption?.let {
                Text(
                    it,
                    modifier = Modifier
                        .padding(top = 4.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(LoRaColors.WarningSoft)
                        .padding(horizontal = 12.dp, vertical = 6.dp),
                    style = ElementTheme.typography.fontBodyMdRegular,
                    color = LoRaColors.WarningText,
                )
            }
        }
    }
}

@Composable
private fun previewText(row: LoRaConversationRowState) = buildAnnotatedString {
    append(row.preview.orEmpty())
    when (row.status) {
        LoRaRowStatus.None -> Unit
        LoRaRowStatus.Delivered -> append(" ✓✓")
        LoRaRowStatus.Unconfirmed -> {
            append(" · ")
            withStyle(SpanStyle(color = LoRaColors.Red)) { append(stringResource(R.string.gsec_lora_last_unconfirmed)) }
        }
        LoRaRowStatus.Waiting -> append(" · " + stringResource(R.string.gsec_lora_last_waiting))
    }
}

/** §12.4 a person row: avatar, name, „pred 3 min · priamo“ (green when direct). */
@Composable
internal fun LoRaContactRow(
    row: LoRaContactRowState,
    onClick: (() -> Unit)?,
    modifier: Modifier = Modifier,
    trailing: (@Composable RowScope.() -> Unit)? = null,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(horizontal = 20.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        LoRaAvatar(row.title, LoRaAvatarKind.Person)
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(row.title, style = ElementTheme.typography.fontBodyLgMedium, color = ElementTheme.colors.textPrimary, maxLines = 1)
            Text(
                text = buildAnnotatedString {
                    append(row.heard + " · ")
                    if (row.isDirect) withStyle(SpanStyle(color = LoRaColors.Direct)) { append(row.route) } else append(row.route)
                },
                style = ElementTheme.typography.fontBodyMdRegular,
                color = ElementTheme.colors.textSecondary,
                maxLines = 2,
            )
        }
        trailing?.invoke(this)
    }
}

/** §12.5 a network row. */
@Composable
internal fun LoRaNetworkRow(row: LoRaNetworkRowState, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        LoRaAvatar(row.title, row.avatar, size = 44.dp)
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    row.title,
                    modifier = Modifier.weight(1f),
                    style = ElementTheme.typography.fontBodyLgMedium,
                    color = ElementTheme.colors.textPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                row.time?.let { Text(it, style = ElementTheme.typography.fontBodyMdRegular, color = ElementTheme.colors.textSecondary) }
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                row.bars?.let { LoRaSignalBars(it) }
                Text(row.detail, style = ElementTheme.typography.fontBodyMdRegular, color = ElementTheme.colors.textSecondary, maxLines = 2)
            }
        }
    }
}

/** A row that opens a list („Mimo dosahu … · 4 ›“). */
@Composable
internal fun LoRaDisclosureRow(title: String, onClick: () -> Unit, modifier: Modifier = Modifier, color: Color = ElementTheme.colors.textSecondary) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, modifier = Modifier.weight(1f), style = ElementTheme.typography.fontBodyLgRegular, color = color)
        Icon(CompoundIcons.ChevronRight(), null, tint = ElementTheme.colors.iconTertiary, modifier = Modifier.size(18.dp))
    }
}

/** "In range", "Private" … (title-size section headers of the home lists). */
@Composable
internal fun LoRaListHeader(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        modifier = modifier.padding(start = 20.dp, end = 20.dp, top = 18.dp, bottom = 4.dp),
        style = ElementTheme.typography.fontHeadingSmMedium,
        color = ElementTheme.colors.textPrimary,
    )
}

@Composable
internal fun LoRaHint(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 24.dp, vertical = 24.dp),
        style = ElementTheme.typography.fontBodyMdRegular,
        color = ElementTheme.colors.textSecondary,
        textAlign = TextAlign.Center,
    )
}

/** Grouped section (iOS inset grouped list): optional header, rounded card, optional footer. */
@Composable
internal fun LoRaSection(
    modifier: Modifier = Modifier,
    header: String? = null,
    footer: String? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(modifier = modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
        header?.let {
            Text(
                it.uppercase(),
                modifier = Modifier.padding(start = 16.dp, bottom = 6.dp),
                style = ElementTheme.typography.fontBodySmRegular,
                color = ElementTheme.colors.textSecondary,
            )
        }
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(ElementTheme.colors.bgSubtleSecondary),
            content = content,
        )
        footer?.let {
            Text(
                it,
                modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 6.dp),
                style = ElementTheme.typography.fontBodySmRegular,
                color = ElementTheme.colors.textSecondary,
            )
        }
    }
}

/** A row inside LoRaSection: title (+ subtitle) and a trailing value / view. */
@Composable
internal fun LoRaSectionRow(
    title: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    value: String? = null,
    titleColor: Color = ElementTheme.colors.textPrimary,
    chevron: Boolean = false,
    onClick: (() -> Unit)? = null,
    trailing: (@Composable RowScope.() -> Unit)? = null,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = ElementTheme.typography.fontBodyLgRegular, color = titleColor)
            subtitle?.let { Text(it, style = ElementTheme.typography.fontBodyMdRegular, color = ElementTheme.colors.textSecondary) }
        }
        trailing?.invoke(this)
        value?.let { Text(it, style = ElementTheme.typography.fontBodyLgRegular, color = ElementTheme.colors.textSecondary, textAlign = TextAlign.End) }
        if (chevron) Icon(CompoundIcons.ChevronRight(), null, tint = ElementTheme.colors.iconTertiary, modifier = Modifier.size(18.dp))
    }
}

@Composable
internal fun LoRaSectionDivider() {
    Box(
        modifier = Modifier
            .padding(start = 16.dp)
            .fillMaxWidth()
            .height(0.5.dp)
            .background(ElementTheme.colors.borderInteractiveSecondary)
    )
}

/** A pushed LoRa screen: back button, title, optional actions. */
@Composable
internal fun LoRaScreenScaffold(
    title: String,
    onBackClick: (() -> Unit)?,
    modifier: Modifier = Modifier,
    titleContent: (@Composable () -> Unit)? = null,
    actions: @Composable RowScope.() -> Unit = {},
    content: @Composable (PaddingValues) -> Unit,
) {
    Scaffold(
        modifier = modifier,
        topBar = {
            if (titleContent != null) {
                TopAppBar(
                    title = titleContent,
                    navigationIcon = { if (onBackClick != null) BackButton(onClick = onBackClick) },
                    actions = actions,
                )
            } else {
                TopAppBar(
                    titleStr = title,
                    navigationIcon = { if (onBackClick != null) BackButton(onClick = onBackClick) },
                    actions = actions,
                )
            }
        },
        content = content,
    )
}

/** The orange round "+" of the LoRa title bar (mockup 01). */
@Composable
internal fun LoRaPlusButton(contentDescription: String, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Box(
        modifier = modifier
            .size(36.dp)
            .clip(CircleShape)
            .background(LoRaColors.Accent)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(CompoundIcons.Plus(), contentDescription, tint = Color.White, modifier = Modifier.size(22.dp))
    }
}

/** An outlined rounded field (search, composer). */
internal fun Modifier.loraField(radius: Dp = 22.dp, filled: Boolean = false, fill: Color = Color.Unspecified, stroke: Color = Color.Unspecified) =
    this
        .clip(RoundedCornerShape(radius))
        .then(if (filled) Modifier.background(fill) else Modifier.border(1.dp, stroke, RoundedCornerShape(radius)))
