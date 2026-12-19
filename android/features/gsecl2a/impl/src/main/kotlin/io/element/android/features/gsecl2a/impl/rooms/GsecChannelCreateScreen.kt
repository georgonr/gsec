/*
 * GSEC (R-2612, L2-02): the "New channel" screen.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.impl.rooms

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.bumble.appyx.core.modality.BuildContext
import com.bumble.appyx.core.node.Node
import com.bumble.appyx.core.plugin.Plugin
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Assisted
import dev.zacsweers.metro.AssistedInject
import dev.zacsweers.metro.ContributesBinding
import io.element.android.annotations.ContributesNode
import io.element.android.compound.theme.ElementTheme
import io.element.android.features.gsecl2a.api.GsecChannelCreateEntryPoint
import io.element.android.features.gsecl2a.api.R
import io.element.android.features.gsecl2a.impl.GsecFooter
import io.element.android.features.gsecl2a.impl.GsecSectionHeader
import io.element.android.libraries.architecture.callback
import io.element.android.libraries.architecture.createNode
import io.element.android.libraries.designsystem.components.list.ListItemContent
import io.element.android.libraries.designsystem.theme.components.Button
import io.element.android.libraries.designsystem.theme.components.ListItem
import io.element.android.libraries.designsystem.theme.components.Text
import io.element.android.libraries.designsystem.theme.components.TextButton
import io.element.android.libraries.designsystem.theme.components.TextField
import io.element.android.libraries.di.SessionScope
import io.element.android.libraries.matrix.api.MatrixClient
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.permalink.GsecPermalinks
import io.element.android.libraries.matrix.api.room.gsec.l2a.GsecL2aMatrixService
import io.element.android.libraries.gsecl2a.GsecChannelAccess
import io.element.android.libraries.gsecl2a.GsecChannelCreationRequest
import io.element.android.libraries.gsecl2a.GsecChannelSpecs
import io.element.android.libraries.ui.strings.CommonStrings
import io.element.android.services.toolbox.api.strings.StringProvider
import kotlinx.coroutines.launch

@ContributesBinding(AppScope::class)
class DefaultGsecChannelCreateEntryPoint : GsecChannelCreateEntryPoint {
    override fun createNode(
        parentNode: Node,
        buildContext: BuildContext,
        callback: GsecChannelCreateEntryPoint.Callback,
        communitySpaceId: RoomId?,
    ): Node = parentNode.createNode<GsecChannelCreateNode>(buildContext, listOf(callback, GsecChannelCreateEntryPoint.Inputs(communitySpaceId)))
}

@ContributesNode(SessionScope::class)
@AssistedInject
class GsecChannelCreateNode(
    @Assisted buildContext: BuildContext,
    @Assisted plugins: List<Plugin>,
    private val matrixClient: MatrixClient,
    private val service: GsecL2aMatrixService,
    private val stringProvider: StringProvider,
) : Node(buildContext, plugins = plugins) {
    private val callback: GsecChannelCreateEntryPoint.Callback = callback()

    // GSEC (R-2701): created in a community
    private val communitySpaceId = plugins.filterIsInstance<GsecChannelCreateEntryPoint.Inputs>().firstOrNull()?.communitySpaceId

    @Composable
    override fun View(modifier: Modifier) {
        GsecChannelCreateView(
            ownUserId = matrixClient.sessionId.value,
            communitySpaceId = communitySpaceId?.value,
            create = { request ->
                GsecChannelCreationFlow.create(
                    request = request,
                    service = service,
                    discussionName = stringProvider.getString(R.string.gsec_channel_discussion_room_name, request.trimmedName),
                    discussionTopic = stringProvider.getString(R.string.gsec_channel_discussion_room_topic, request.trimmedName),
                )
            },
            onCreated = { callback.onChannelCreated(it) },
            onCancel = { callback.onCancel() },
            modifier = modifier,
        )
    }
}

@Composable
internal fun GsecChannelCreateView(
    ownUserId: String,
    communitySpaceId: String? = null,
    create: suspend (GsecChannelCreationRequest) -> GsecChannelCreationResult,
    onCreated: (io.element.android.libraries.matrix.api.core.RoomId) -> Unit,
    onCancel: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val scope = rememberCoroutineScope()
    var name by remember { mutableStateOf("") }
    var topic by remember { mutableStateOf("") }
    var access by remember { mutableStateOf(GsecChannelAccess.PUBLIC_LINK) }
    var alias by remember { mutableStateOf("") }
    var aliasEdited by remember { mutableStateOf(false) }
    var isCreating by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Int?>(null) }
    val request = GsecChannelCreationRequest(
        name = name,
        topic = topic,
        access = access,
        aliasLocalPart = if (access == GsecChannelAccess.PUBLIC_LINK) alias else "",
        creatorUserID = ownUserId,
        communitySpaceID = communitySpaceId,
    )
    val errors = GsecChannelSpecs.validate(request)
    Column(
        modifier = modifier
            .fillMaxSize()
            .systemBarsPadding()
            .imePadding()
            .verticalScroll(rememberScrollState())
            .padding(16.dp)
    ) {
        Text(
            text = stringResource(R.string.gsec_channel_create_title),
            style = ElementTheme.typography.fontHeadingMdBold,
            color = ElementTheme.colors.textPrimary,
        )
        GsecFooter(stringResource(R.string.gsec_channel_create_intro))
        TextField(
            value = name,
            onValueChange = {
                name = it
                if (!aliasEdited) alias = GsecChannelSpecs.suggestedAlias(it)
            },
            label = stringResource(R.string.gsec_channel_create_name),
            singleLine = true,
            modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
        )
        TextField(
            value = topic,
            onValueChange = { topic = it },
            label = stringResource(R.string.gsec_channel_create_topic),
            modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
        )
        GsecSectionHeader(stringResource(R.string.gsec_channel_create_access))
        ListItem(
            content = { Text(stringResource(R.string.gsec_channel_access_public)) },
            leadingContent = ListItemContent.RadioButton(selected = access == GsecChannelAccess.PUBLIC_LINK),
            onClick = { access = GsecChannelAccess.PUBLIC_LINK },
        )
        ListItem(
            content = {
                Text(stringResource(if (communitySpaceId != null) R.string.gsec_channel_access_community else R.string.gsec_channel_access_invite))
            },
            leadingContent = ListItemContent.RadioButton(selected = access == GsecChannelAccess.INVITE_ONLY),
            onClick = { access = GsecChannelAccess.INVITE_ONLY },
        )
        GsecFooter(
            stringResource(
                when {
                    access == GsecChannelAccess.PUBLIC_LINK -> R.string.gsec_channel_access_public_footer
                    communitySpaceId != null -> R.string.gsec_channel_access_community_footer
                    else -> R.string.gsec_channel_access_invite_footer
                }
            )
        )
        if (access == GsecChannelAccess.PUBLIC_LINK) {
            TextField(
                value = alias,
                onValueChange = {
                    aliasEdited = true
                    alias = it
                },
                label = stringResource(R.string.gsec_channel_create_alias),
                singleLine = true,
                supportingText = if (errors.contains(io.element.android.libraries.gsecl2a.GsecChannelValidationError.INVALID_ALIAS)) {
                    stringResource(R.string.gsec_channel_create_alias_invalid)
                } else {
                    request.normalizedAlias?.let { GsecPermalinks.roomAlias("#$it:${request.serverName}") }
                        ?: stringResource(R.string.gsec_channel_create_link_by_id)
                },
                modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
            )
        }
        GsecFooter("🔒 " + stringResource(R.string.gsec_channel_create_e2ee))
        GsecFooter(stringResource(R.string.gsec_channel_create_how_footer))
        error?.let {
            Text(text = stringResource(it), color = ElementTheme.colors.textCriticalPrimary, modifier = Modifier.padding(vertical = 8.dp))
        }
        Button(
            text = stringResource(R.string.gsec_channel_create_action),
            enabled = errors.isEmpty() && !isCreating,
            showProgress = isCreating,
            modifier = Modifier.fillMaxWidth().padding(top = 16.dp),
            onClick = {
                isCreating = true
                error = null
                scope.launch {
                    when (val result = create(request)) {
                        is GsecChannelCreationResult.Created -> onCreated(result.channelRoomId)
                        is GsecChannelCreationResult.Invalid -> error = R.string.gsec_channel_create_invalid
                        GsecChannelCreationResult.ChannelRoomFailed -> error = R.string.gsec_channel_create_failed_alias
                        GsecChannelCreationResult.DiscussionRoomFailed,
                        GsecChannelCreationResult.LinkingFailed -> error = R.string.gsec_channel_create_failed_link
                    }
                    isCreating = false
                }
            },
        )
        TextButton(
            text = stringResource(CommonStrings.action_cancel),
            onClick = onCancel,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}
