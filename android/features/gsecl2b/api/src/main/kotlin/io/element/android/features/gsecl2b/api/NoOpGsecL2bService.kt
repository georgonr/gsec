/*
 * GSEC (R-2612): a GsecL2bService that changes nothing (tests and previews of the screens that use it).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2b.api

import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.core.UserId
import io.element.android.libraries.matrix.api.room.RoomInfo
import io.element.android.libraries.matrix.api.timeline.MatrixTimelineItem
import io.element.android.libraries.gsecl2b.history.HistoryClearedMarker
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow

object NoOpGsecL2bService : GsecL2bService {
    override val changes: Flow<Unit> = emptyFlow()
    override fun nickname(userId: UserId): String? = null
    override fun personName(userId: UserId, original: String?): String? = original
    override fun roomName(roomInfo: RoomInfo): String? = roomInfo.name
    override fun isHiddenRoom(roomId: RoomId): Boolean = false
    override fun historyCutoff(roomId: RoomId): HistoryClearedMarker? = null
    override fun roomListPreviewOverride(roomId: RoomId, latestEventTimestamp: Long?): CharSequence? = null
    override fun transformTimeline(roomId: RoomId, roomName: () -> String?, items: Flow<List<MatrixTimelineItem>>) = items
    override fun isBackPaginationBlocked(roomId: RoomId): Boolean = false
    override suspend fun runWhileVisible() = Unit
}
