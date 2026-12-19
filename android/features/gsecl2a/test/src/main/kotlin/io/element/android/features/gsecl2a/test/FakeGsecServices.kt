/*
 * GSEC (R-2612)
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.test

import io.element.android.features.gsecl2a.api.GsecNoForwardService
import io.element.android.features.gsecl2a.api.GsecSaveRequest
import io.element.android.features.gsecl2a.api.GsecSavedMessagesService
import io.element.android.libraries.matrix.api.core.RoomId
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.map

class FakeGsecNoForwardService(enabledRooms: Set<RoomId> = emptySet()) : GsecNoForwardService {
    val enabled = MutableStateFlow(enabledRooms)

    override fun isEnabledFlow(roomId: RoomId): Flow<Boolean> = enabled.map { roomId in it }

    override fun isEnabled(roomId: RoomId): Boolean = roomId in enabled.value

    override suspend fun setEnabled(roomId: RoomId, enabled: Boolean): Result<Unit> {
        this.enabled.value = if (enabled) this.enabled.value + roomId else this.enabled.value - roomId
        return Result.success(Unit)
    }
}

class FakeGsecSavedMessagesService(
    private val saveResult: Result<Unit> = Result.success(Unit),
) : GsecSavedMessagesService {
    override val savedRoomId: StateFlow<RoomId?> = MutableStateFlow(null)
    val savedRequests = mutableListOf<GsecSaveRequest>()

    override suspend fun refresh() = Unit

    override suspend fun resolveRoom(create: Boolean): RoomId? = null

    override suspend fun save(request: GsecSaveRequest): Result<Unit> = saveResult.onSuccess { savedRequests += request }
}
