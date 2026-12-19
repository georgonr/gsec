/*
 * GSEC (LORA-PHASE2): a LoRa conversation (mockup 04, §12.6): header with the route, the „Len cez LoRa“ banner, bubbles
 * with the send state, "Retry", and the composer with the byte counter (§3.6). Text only. Same as the iPhone
 * (GSecCoreUI/LoRaConversationViews.swift).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.ui

import android.content.ClipData
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.toClipEntry
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.element.android.compound.theme.ElementTheme
import io.element.android.compound.tokens.generated.CompoundIcons
import io.element.android.features.lora.impl.R
import io.element.android.libraries.designsystem.preview.ElementPreview
import io.element.android.libraries.designsystem.preview.PreviewsDayNight
import io.element.android.libraries.designsystem.theme.components.DropdownMenu
import io.element.android.libraries.designsystem.theme.components.DropdownMenuItem
import io.element.android.libraries.designsystem.theme.components.Icon
import io.element.android.libraries.designsystem.theme.components.IconButton
import io.element.android.libraries.designsystem.theme.components.Text
import io.element.android.libraries.gseccore.Utf8
import kotlinx.coroutines.launch

@Composable
internal fun LoRaConversationView(
    state: LoRaConversationScreenState,
    counterText: (Int) -> String,
    onBackClick: () -> Unit,
    onSend: (String) -> Unit,
    onRetry: (String) -> Unit,
    onDelete: (String) -> Unit,
    onInfo: () -> Unit,
    modifier: Modifier = Modifier,
    initialText: String = "",
) {
    var text by remember(state.id) { mutableStateOf(initialText) }
    LoRaScreenScaffold(
        title = state.title,
        onBackClick = onBackClick,
        modifier = modifier,
        titleContent = {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                LoRaAvatar(state.title, state.avatar, size = 36.dp)
                Column {
                    Text(state.title, style = ElementTheme.typography.fontBodyLgMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(
                        state.subtitle,
                        style = ElementTheme.typography.fontBodySmRegular,
                        color = ElementTheme.colors.textSecondary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        },
        actions = {
            IconButton(onClick = onInfo) { Icon(CompoundIcons.Info(), stringResource(R.string.gsec_lora_profile_section_range), tint = LoRaColors.Accent) }
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding)
                .imePadding(),
        ) {
            Text(
                stringResource(R.string.gsec_lora_conv_banner),
                modifier = Modifier
                    .fillMaxWidth()
                    .background(LoRaColors.AccentSoft)
                    .padding(horizontal = 20.dp, vertical = 10.dp),
                style = ElementTheme.typography.fontBodyMdRegular,
                color = LoRaColors.AccentDark,
            )
            val listState = rememberLazyListState()
            LaunchedEffect(state.bubbles.size) {
                if (state.bubbles.isNotEmpty()) listState.animateScrollToItem(state.bubbles.size - 1)
            }
            LazyColumn(
                state = listState,
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
                contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 12.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                items(state.bubbles, key = { it.id }) { bubble ->
                    Column(modifier = Modifier.fillMaxWidth()) {
                        bubble.dayHeader?.let {
                            Text(
                                it,
                                modifier = Modifier
                                    .align(Alignment.CenterHorizontally)
                                    .padding(vertical = 8.dp),
                                style = ElementTheme.typography.fontBodySmMedium,
                                color = ElementTheme.colors.textSecondary,
                            )
                        }
                        LoRaBubble(bubble, onRetry = { onRetry(bubble.id) }, onDelete = { onDelete(bubble.id) })
                    }
                }
            }
            if (state.isWritable) {
                LoRaComposer(
                    text = text,
                    onTextChange = { text = it },
                    limit = state.limit,
                    counterText = counterText,
                    onSend = {
                        onSend(text)
                        text = ""
                    },
                )
            } else {
                Text(
                    stringResource(R.string.gsec_lora_conv_read_only),
                    modifier = Modifier.padding(16.dp),
                    style = ElementTheme.typography.fontBodySmRegular,
                    color = ElementTheme.colors.textSecondary,
                )
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun LoRaBubble(bubble: LoRaBubbleState, onRetry: () -> Unit, onDelete: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val clipboard = LocalClipboard.current
    val scope = rememberCoroutineScope()
    val background = when {
        bubble.isOutgoing && bubble.isError -> LoRaColors.ErrorBubble
        bubble.isOutgoing -> LoRaColors.Accent
        else -> ElementTheme.colors.bgSubtlePrimary
    }
    val foreground = when {
        bubble.isOutgoing && bubble.isError -> LoRaColors.ErrorBubbleText
        bubble.isOutgoing -> Color.White
        else -> ElementTheme.colors.textPrimary
    }
    Column(
        modifier = Modifier.fillMaxWidth(),
        horizontalAlignment = if (bubble.isOutgoing) Alignment.End else Alignment.Start,
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (bubble.senderName != null && !bubble.isOutgoing) {
            Text(
                bubble.senderName,
                modifier = Modifier.padding(horizontal = 14.dp),
                style = ElementTheme.typography.fontBodySmMedium,
                color = ElementTheme.colors.textSecondary,
            )
        }
        Box {
            Text(
                bubble.text,
                modifier = Modifier
                    .widthIn(max = 300.dp)
                    .clip(RoundedCornerShape(20.dp))
                    .background(background)
                    .combinedClickable(onClick = {}, onLongClick = { menu = true })
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                style = ElementTheme.typography.fontBodyLgRegular,
                color = foreground,
            )
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.gsec_lora_copy)) },
                    onClick = {
                        menu = false
                        scope.launch { clipboard.setClipEntry(ClipData.newPlainText("LoRa", bubble.text).toClipEntry()) }
                    },
                )
                if (bubble.isError) {
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.gsec_lora_retry)) },
                        onClick = {
                            menu = false
                            onRetry()
                        },
                    )
                }
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.gsec_lora_delete), color = ElementTheme.colors.textCriticalPrimary) },
                    onClick = {
                        menu = false
                        onDelete()
                    },
                )
            }
        }
        Row(
            modifier = Modifier.padding(horizontal = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (bubble.isError) {
                Text(bubble.status.orEmpty(), style = ElementTheme.typography.fontBodySmRegular, color = LoRaColors.Red)
                Text(
                    stringResource(R.string.gsec_lora_retry),
                    modifier = Modifier.clickable(onClick = onRetry),
                    style = ElementTheme.typography.fontBodySmMedium,
                    color = LoRaColors.Accent,
                )
            } else {
                Text(
                    listOfNotNull(bubble.time, bubble.status).filter { it.isNotEmpty() }.joinToString(" · "),
                    style = ElementTheme.typography.fontBodySmRegular,
                    color = ElementTheme.colors.textSecondary,
                )
            }
        }
    }
}

/** The composer: text, the orange send button and "N characters left" / "Shorten the message by N characters". */
@Composable
private fun LoRaComposer(text: String, onTextChange: (String) -> Unit, limit: Int, counterText: (Int) -> String, onSend: () -> Unit) {
    val remaining = limit - Utf8.byteLength(text)
    val canSend = remaining >= 0 && text.isNotBlank()
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(ElementTheme.colors.bgCanvasDefault)
            .padding(horizontal = 12.dp, vertical = 8.dp),
        horizontalAlignment = Alignment.End,
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(
                modifier = Modifier
                    .weight(1f)
                    .loraField(stroke = ElementTheme.colors.borderInteractivePrimary)
                    .padding(horizontal = 16.dp, vertical = 10.dp),
            ) {
                if (text.isEmpty()) {
                    Text(stringResource(R.string.gsec_lora_composer_placeholder), style = ElementTheme.typography.fontBodyLgRegular, color = ElementTheme.colors.textSecondary)
                }
                BasicTextField(
                    value = text,
                    onValueChange = onTextChange,
                    maxLines = 5,
                    textStyle = ElementTheme.typography.fontBodyLgRegular.copy(color = ElementTheme.colors.textPrimary),
                    cursorBrush = SolidColor(LoRaColors.Accent),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .clip(CircleShape)
                    .background(if (canSend) LoRaColors.Accent else ElementTheme.colors.textSecondary.copy(alpha = 0.4f))
                    .clickable(enabled = canSend, onClick = onSend),
                contentAlignment = Alignment.Center,
            ) {
                Icon(CompoundIcons.SendSolid(), stringResource(R.string.gsec_lora_send), tint = Color.White, modifier = Modifier.size(20.dp))
            }
        }
        if (text.isNotEmpty() && remaining <= 40) {
            Text(
                counterText(remaining),
                modifier = Modifier.padding(end = 56.dp),
                style = ElementTheme.typography.fontBodySmRegular,
                color = if (remaining < 0) LoRaColors.Red else ElementTheme.colors.textSecondary,
            )
        }
    }
}

@PreviewsDayNight
@Composable
internal fun LoRaConversationViewPreview() = ElementPreview {
    LoRaConversationView(
        state = LoRaPreviewData.conversation,
        counterText = { "$it characters left" },
        onBackClick = {},
        onSend = {},
        onRetry = {},
        onDelete = {},
        onInfo = {},
        initialText = "See you at the cable car at eight, bring a warm jacket, it will be cold and windy up there",
    )
}

@PreviewsDayNight
@Composable
internal fun LoRaGroupConversationViewPreview() = ElementPreview {
    LoRaConversationView(
        state = LoRaPreviewData.groupConversation,
        counterText = { "$it characters left" },
        onBackClick = {},
        onSend = {},
        onRetry = {},
        onDelete = {},
        onInfo = {},
    )
}
