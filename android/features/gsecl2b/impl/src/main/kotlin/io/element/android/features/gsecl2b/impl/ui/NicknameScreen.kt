/*
 * GSEC (R-2612, L2-19): a person's custom name — original name, Matrix ID, edit, "Restore original name", sync status.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2b.impl.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.element.android.features.gsecl2b.api.R
import io.element.android.features.gsecl2b.impl.DefaultGsecL2bService
import io.element.android.libraries.matrix.api.core.UserId
import io.element.android.libraries.gsecl2b.contacts.GsecNicknameSyncStatus
import io.element.android.libraries.gsecl2b.contacts.GsecNicknameValidation

@Composable
internal fun NicknameScreen(service: DefaultGsecL2bService, userId: UserId, onClose: () -> Unit) {
    val copy by service.nicknameStore.copy.collectAsState()
    val status by service.nicknameSync.status.collectAsState()
    val current = copy.map.nickname(userId.value)
    var text by remember { mutableStateOf(current.orEmpty()) }
    val original by produceState(service.nicknameStore.originalName(userId.value), userId) {
        // The profile name the person chose (never my custom name).
        service.client.getProfile(userId).getOrNull()?.displayName?.let { value = it }
    }
    val tooLong = GsecNicknameValidation.isTooLong(text)

    GsecScreenScaffold(title = stringResource(R.string.gsec_l2_contacts_section_title), onClose = onClose) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Labeled(stringResource(R.string.gsec_l2_contacts_original_name), original ?: stringResource(R.string.gsec_l2_contacts_original_name_none))
            Labeled(stringResource(R.string.gsec_l2_contacts_user_id), userId.value)
            current?.let { Labeled(stringResource(R.string.gsec_l2_contacts_custom_name), it) }
            OutlinedTextField(
                value = text,
                onValueChange = { text = it },
                modifier = Modifier.fillMaxWidth(),
                singleLine = true,
                label = { Text(stringResource(R.string.gsec_l2_contacts_custom_name)) },
                placeholder = { Text(stringResource(R.string.gsec_l2_contacts_editor_placeholder)) },
                isError = tooLong,
                supportingText = {
                    Text(
                        if (tooLong) stringResource(R.string.gsec_l2_contacts_too_long, GsecNicknameValidation.MAX_LENGTH)
                        else stringResource(R.string.gsec_l2_contacts_editor_hint)
                    )
                },
            )
            statusText(status)?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
            Text(stringResource(R.string.gsec_l2_contacts_section_footer), style = MaterialTheme.typography.bodySmall)
        }
        Button(
            onClick = {
                service.launchInSession { service.nicknameSync.setNickname(text.takeIf { it.isNotBlank() }, userId.value) }
                onClose()
            },
            enabled = !tooLong,
            modifier = Modifier.fillMaxWidth(),
        ) { Text(stringResource(R.string.gsec_l2_save)) }
        if (current != null) {
            OutlinedButton(
                onClick = {
                    service.launchInSession { service.nicknameSync.setNickname(null, userId.value) }
                    onClose()
                },
                modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp),
            ) { Text(stringResource(R.string.gsec_l2_contacts_restore_name)) }
        }
    }
}

@Composable
private fun statusText(status: GsecNicknameSyncStatus): String? = when (status) {
    GsecNicknameSyncStatus.SYNCING -> stringResource(R.string.gsec_l2_contacts_status_syncing)
    GsecNicknameSyncStatus.PENDING -> stringResource(R.string.gsec_l2_contacts_status_pending)
    GsecNicknameSyncStatus.WAITING_FOR_KEYS -> stringResource(R.string.gsec_l2_contacts_status_waiting_for_keys)
    GsecNicknameSyncStatus.FAILED -> stringResource(R.string.gsec_l2_contacts_status_failed)
    GsecNicknameSyncStatus.IDLE, GsecNicknameSyncStatus.SYNCED -> null
}

@Composable
internal fun Labeled(label: String, value: String) {
    Column {
        Text(label, style = MaterialTheme.typography.labelMedium)
        Text(value, style = MaterialTheme.typography.bodyLarge)
    }
}
