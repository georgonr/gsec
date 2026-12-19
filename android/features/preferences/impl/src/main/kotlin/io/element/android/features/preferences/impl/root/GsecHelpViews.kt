/*
 * GSEC (R-2701-UX, C/H): "Help" and "Documentation" in the settings. The topics open
 * geopot.eu/docs/en/<slug> in the browser — the text lives on the web only.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.preferences.impl.root

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import io.element.android.compound.theme.ElementTheme
import io.element.android.compound.tokens.generated.CompoundIcons
import io.element.android.features.preferences.impl.R
import io.element.android.libraries.androidutils.system.openUrlInExternalApp
import io.element.android.libraries.designsystem.components.button.BackButton
import io.element.android.libraries.designsystem.components.list.ListItemContent
import io.element.android.libraries.designsystem.theme.components.IconSource
import io.element.android.libraries.designsystem.theme.components.ListItem
import io.element.android.libraries.designsystem.theme.components.Scaffold
import io.element.android.libraries.designsystem.theme.components.Text
import io.element.android.libraries.designsystem.theme.components.TopAppBar
import io.element.android.libraries.gsecl2a.GsecHelp

/** The two entries of the settings: the topic list and the documentation index. */
@Composable
internal fun GsecHelpItems() {
    val context = LocalContext.current
    var showTopics by remember { mutableStateOf(false) }
    ListItem(
        content = { Text(stringResource(R.string.gsec_help)) },
        leadingContent = ListItemContent.Icon(IconSource.Vector(CompoundIcons.Help())),
        onClick = { showTopics = true },
    )
    ListItem(
        content = { Text(stringResource(R.string.gsec_help_docs)) },
        leadingContent = ListItemContent.Icon(IconSource.Vector(CompoundIcons.Document())),
        onClick = { context.openUrlInExternalApp(GsecHelp.indexUrl()) },
    )
    if (showTopics) {
        Dialog(
            onDismissRequest = { showTopics = false },
            properties = DialogProperties(usePlatformDefaultWidth = false),
        ) {
            GsecHelpTopicsView(onBack = { showTopics = false })
        }
    }
}

@Composable
internal fun GsecHelpTopicsView(onBack: () -> Unit) {
    val context = LocalContext.current
    Scaffold(
        modifier = Modifier.fillMaxSize(),
        topBar = {
            TopAppBar(
                titleStr = stringResource(R.string.gsec_help),
                navigationIcon = { BackButton(onClick = onBack) },
            )
        },
    ) { padding ->
        LazyColumn(modifier = Modifier.padding(padding)) {
            item {
                Text(
                    text = stringResource(R.string.gsec_help_intro),
                    style = ElementTheme.typography.fontBodySmRegular,
                    color = ElementTheme.colors.textSecondary,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                )
            }
            items(GsecHelp.TOPICS) { slug ->
                ListItem(
                    content = { Text(stringResource(topicTitle(slug))) },
                    trailingContent = ListItemContent.Icon(IconSource.Vector(CompoundIcons.PopOut())),
                    onClick = { context.openUrlInExternalApp(GsecHelp.topicUrl(slug)) },
                )
            }
            item {
                ListItem(
                    content = { Text(stringResource(R.string.gsec_help_docs)) },
                    leadingContent = ListItemContent.Icon(IconSource.Vector(CompoundIcons.Document())),
                    onClick = { context.openUrlInExternalApp(GsecHelp.indexUrl()) },
                )
            }
        }
    }
}

private fun topicTitle(slug: String): Int = when (slug) {
    "first-steps" -> R.string.gsec_help_topic_first_steps
    "account" -> R.string.gsec_help_topic_account
    "verification" -> R.string.gsec_help_topic_verification
    "chats" -> R.string.gsec_help_topic_chats
    "groups" -> R.string.gsec_help_topic_groups
    "channels" -> R.string.gsec_help_topic_channels
    "communities" -> R.string.gsec_help_topic_communities
    "threads" -> R.string.gsec_help_topic_threads
    "calls" -> R.string.gsec_help_topic_calls
    "round-video" -> R.string.gsec_help_topic_round_video
    "screen-protection" -> R.string.gsec_help_topic_screen_protection
    "welcome" -> R.string.gsec_help_topic_welcome
    "lora" -> R.string.gsec_help_topic_lora
    "notifications" -> R.string.gsec_help_topic_notifications
    "desktop-web" -> R.string.gsec_help_topic_desktop_web
    "install" -> R.string.gsec_help_topic_install
    "privacy" -> R.string.gsec_help_topic_privacy
    "faq" -> R.string.gsec_help_topic_faq
    else -> R.string.gsec_help_topic_changelog
}
