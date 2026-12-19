/*
 * GSEC (D95, D96): "Disappearing messages" and "Screen protection" in the room details (DM and group).
 * Editable by whoever may send the state event (power levels: events[type] or state_default; in a DM both members
 * have 100), read-only otherwise.
 */
package io.element.android.features.roomdetails.impl.gsec.settings

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import dev.zacsweers.metro.Inject
import io.element.android.libraries.architecture.Presenter
import io.element.android.libraries.matrix.api.room.JoinedRoom
import io.element.android.libraries.matrix.api.room.StateEventType
import io.element.android.libraries.matrix.api.room.powerlevels.permissionsAsState
import io.element.android.libraries.matrix.api.room.gsec.GsecRoomSettingsService
import io.element.android.libraries.matrix.api.room.gsec.GsecRoomStateTypes
import kotlinx.coroutines.launch

@Immutable
data class GsecRoomSettingsState(
    /** null = off. */
    val retentionMaxLifetimeMs: Long?,
    val screenProtection: Boolean,
    val canChangeRetention: Boolean,
    val canChangeScreenProtection: Boolean,
    val isSaving: Boolean,
    val hasError: Boolean,
    val eventSink: (GsecRoomSettingsEvent) -> Unit,
)

sealed interface GsecRoomSettingsEvent {
    data class SetRetention(val maxLifetimeMs: Long?) : GsecRoomSettingsEvent
    data class SetScreenProtection(val enabled: Boolean) : GsecRoomSettingsEvent
    data object DismissError : GsecRoomSettingsEvent
}

fun aGsecRoomSettingsState(
    retentionMaxLifetimeMs: Long? = null,
    screenProtection: Boolean = false,
    canChange: Boolean = true,
) = GsecRoomSettingsState(
    retentionMaxLifetimeMs = retentionMaxLifetimeMs,
    screenProtection = screenProtection,
    canChangeRetention = canChange,
    canChangeScreenProtection = canChange,
    isSaving = false,
    hasError = false,
    eventSink = {},
)

@Inject
class GsecRoomSettingsPresenter(
    private val room: JoinedRoom,
    private val service: GsecRoomSettingsService,
) : Presenter<GsecRoomSettingsState> {
    @Composable
    override fun present(): GsecRoomSettingsState {
        val scope = rememberCoroutineScope()
        val settings by remember { service.settingsFlow(room.roomId) }.collectAsState(service.cachedSettings(room.roomId))
        val permissions by room.permissionsAsState(false to false) { perms ->
            perms.canOwnUserSendState(StateEventType.RoomRetention) to
                perms.canOwnUserSendState(StateEventType.Custom(GsecRoomStateTypes.SCREEN_PROTECTION))
        }
        var isSaving by remember { mutableStateOf(false) }
        var hasError by remember { mutableStateOf(false) }

        fun run(block: suspend () -> Result<Unit>) {
            if (isSaving) return
            isSaving = true
            scope.launch {
                block().onFailure { hasError = true }
                isSaving = false
            }
        }

        fun handleEvent(event: GsecRoomSettingsEvent) {
            when (event) {
                is GsecRoomSettingsEvent.SetRetention -> if (permissions.first) {
                    run { service.setRetention(room.roomId, event.maxLifetimeMs) }
                }
                is GsecRoomSettingsEvent.SetScreenProtection -> if (permissions.second) {
                    run { service.setScreenProtection(room.roomId, event.enabled) }
                }
                GsecRoomSettingsEvent.DismissError -> hasError = false
            }
        }

        return GsecRoomSettingsState(
            retentionMaxLifetimeMs = settings.retentionMaxLifetimeMs,
            screenProtection = settings.screenProtection,
            canChangeRetention = permissions.first,
            canChangeScreenProtection = permissions.second,
            isSaving = isSaving,
            hasError = hasError,
            eventSink = ::handleEvent,
        )
    }
}
