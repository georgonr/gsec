/*
 * GSEC (R-2612, L2-12): see GsecNoForwardService.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.impl.organize

import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.SingleIn
import io.element.android.features.gsecl2a.api.GsecNoForwardService
import io.element.android.libraries.di.SessionScope
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.room.gsec.l2a.GsecL2aMatrixService
import io.element.android.libraries.gsecl2a.GsecNoForwardContent
import io.element.android.libraries.gsecl2a.GsecOrganizeEventType
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.withTimeoutOrNull

private const val REFRESH_TIMEOUT_MS = 2_000L

@SingleIn(SessionScope::class)
@ContributesBinding(SessionScope::class)
class DefaultGsecNoForwardService(
    private val matrixService: GsecL2aMatrixService,
) : GsecNoForwardService {
    override fun isEnabledFlow(roomId: RoomId): Flow<Boolean> =
        matrixService.stateContentFlow(roomId, GsecOrganizeEventType.NO_FORWARD)
            .map { GsecNoForwardContent.isEnabled(it) }
            .distinctUntilChanged()

    override fun isEnabled(roomId: RoomId): Boolean =
        GsecNoForwardContent.isEnabled(matrixService.cachedStateContent(roomId, GsecOrganizeEventType.NO_FORWARD))

    override suspend fun isEnabledNow(roomId: RoomId): Boolean =
        GsecNoForwardContent.isEnabled(
            withTimeoutOrNull(REFRESH_TIMEOUT_MS) { matrixService.refreshStateContent(roomId, GsecOrganizeEventType.NO_FORWARD) }
                ?: matrixService.cachedStateContent(roomId, GsecOrganizeEventType.NO_FORWARD)
        )

    override suspend fun setEnabled(roomId: RoomId, enabled: Boolean): Result<Unit> =
        matrixService.sendState(roomId, GsecOrganizeEventType.NO_FORWARD, GsecNoForwardContent.json(enabled))
}
