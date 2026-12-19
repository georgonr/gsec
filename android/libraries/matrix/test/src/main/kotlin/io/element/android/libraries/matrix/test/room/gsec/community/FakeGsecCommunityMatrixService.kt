/*
 * GSEC (R-2701)
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.matrix.test.room.gsec.community

import io.element.android.libraries.matrix.api.core.EventId
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.room.gsec.community.GsecCommunityMatrixService
import io.element.android.libraries.matrix.api.room.gsec.community.GsecRawEvent
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.map

class FakeGsecCommunityMatrixService(
    override val ownUserId: String = "@me:geopot.eu",
    var failingRooms: Set<RoomId> = emptySet(),
) : GsecCommunityMatrixService {
    /** (room, type, state key) → content */
    val state = mutableMapOf<Triple<RoomId, String, String>, String>()
    val createdRooms = mutableListOf<String>()
    val sentStates = mutableListOf<Pair<RoomId, Triple<String, String, String>>>()
    val sentEvents = mutableListOf<Triple<RoomId, String, String>>()
    val kicks = mutableListOf<Triple<RoomId, String, String?>>()
    val live = MutableSharedFlow<Pair<RoomId, Pair<String, GsecRawEvent>>>(extraBufferCapacity = 16)
    val members = MutableStateFlow<Map<RoomId, List<GsecRawEvent>>>(emptyMap())
    val timestamps = mutableMapOf<EventId, Long>()
    private var counter = 0

    private fun failure(roomId: RoomId) = Result.failure<Nothing>(IllegalStateException("forbidden in $roomId"))

    override suspend fun createRoom(bodyJson: String): Result<RoomId> {
        createdRooms += bodyJson
        return Result.success(RoomId("!space${createdRooms.size}:geopot.eu"))
    }

    override suspend fun sendState(roomId: RoomId, eventType: String, stateKey: String, contentJson: String): Result<Unit> {
        if (roomId in failingRooms) return failure(roomId)
        sentStates += roomId to Triple(eventType, stateKey, contentJson)
        state[Triple(roomId, eventType, stateKey)] = contentJson
        return Result.success(Unit)
    }

    override suspend fun fetchState(roomId: RoomId, eventType: String, stateKey: String): Result<String?> =
        Result.success(state[Triple(roomId, eventType, stateKey)])

    override suspend fun fetchAllState(roomId: RoomId): Result<List<GsecRawEvent>> = Result.success(
        state.filterKeys { it.first == roomId }.map { (key, content) -> GsecRawEvent("\$s${key.hashCode()}", key.second, ownUserId, key.third, 0, content) }
    )

    override suspend fun kick(roomId: RoomId, userId: String, reason: String?): Result<Unit> {
        if (roomId in failingRooms) return failure(roomId)
        kicks += Triple(roomId, userId, reason)
        return Result.success(Unit)
    }

    override suspend fun sendEvent(roomId: RoomId, eventType: String, contentJson: String): Result<EventId> {
        if (roomId in failingRooms) return failure(roomId)
        sentEvents += Triple(roomId, eventType, contentJson)
        return Result.success(EventId("\$ev${++counter}"))
    }

    override fun liveEvents(roomId: RoomId, eventType: String): Flow<GsecRawEvent> =
        live.filter { it.first == roomId && it.second.first == eventType }.map { it.second.second }

    override fun memberEvents(roomId: RoomId): Flow<List<GsecRawEvent>> = members.map { it[roomId].orEmpty() }

    override suspend fun eventTimestamp(roomId: RoomId, eventId: EventId): Long? = timestamps[eventId]
}
