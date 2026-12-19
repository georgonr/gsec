/*
 * GSEC (R-2612, L2-19): the custom names' private room on the Matrix session — the Android counterpart of the iOS
 * GsecContactsBackend (gsec-ios lab/telegram ElementX/Sources/Other/GsecContacts/GsecContactsGlue.swift).
 *
 *   account data  eu.geopot.gsec.private_store  {"version":1,"room_id":"!…","created_ts":…}   (only where the names are)
 *   private room  E2EE from creation, only the user; recognised by its ID from the account data, never by its name, so
 *                 gsec lab and gsec (and every platform) share one room per account.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2b.impl.contacts

import io.element.android.features.gsecl2b.impl.http.GsecHttp
import io.element.android.libraries.matrix.api.MatrixClient
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.createroom.CreateRoomParameters
import io.element.android.libraries.matrix.api.createroom.RoomPreset
import io.element.android.libraries.matrix.api.room.CurrentUserMembership
import io.element.android.libraries.matrix.api.room.JoinedRoom
import io.element.android.libraries.matrix.api.room.gsec.GsecCredentials
import io.element.android.libraries.matrix.api.roomdirectory.RoomVisibility
import io.element.android.libraries.matrix.api.timeline.MatrixTimelineItem
import io.element.android.libraries.matrix.api.timeline.Timeline
import io.element.android.libraries.matrix.api.timeline.item.event.MessageContent
import io.element.android.libraries.matrix.api.timeline.item.event.UnableToDecryptContent
import io.element.android.libraries.gsecl2b.contacts.GsecContactsEventType
import io.element.android.libraries.gsecl2b.contacts.GsecPointerFetch
import io.element.android.libraries.gsecl2b.contacts.GsecPrivateRoomState
import io.element.android.libraries.gsecl2b.contacts.GsecPrivateStoreBackend
import io.element.android.libraries.gsecl2b.contacts.GsecSnapshotLoad
import io.element.android.libraries.gsecl2b.schedule.DelayedEventsApi.segment
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.launchIn
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import timber.log.Timber
import java.util.Optional

class MatrixPrivateStoreBackend(
    private val client: MatrixClient,
    private val credentials: () -> GsecCredentials?,
    private val scope: CoroutineScope,
    /** Sends a raw (encrypted by the room) m.room.message content. */
    private val sendRaw: suspend (RoomId, String) -> Boolean,
) : GsecPrivateStoreBackend {
    override val ownUserId: String = client.sessionId.value

    /** The private room, kept open while observed (its live timeline brings the other devices' snapshots). */
    private var room: JoinedRoom? = null

    override suspend fun fetchPointer(): GsecPointerFetch {
        val session = credentials() ?: return GsecPointerFetch.Failed
        return try {
            val path = "/_matrix/client/v3/user/${segment(session.userId)}/account_data/${segment(GsecContactsEventType.PRIVATE_STORE)}"
            val response = GsecHttp.request(GsecHttp.homeserverUrl(session, path), session.accessToken)
            when (response.status) {
                200 -> response.body?.let { GsecPointerFetch.Content(it) } ?: GsecPointerFetch.Failed
                404 -> GsecPointerFetch.NotSet
                else -> GsecPointerFetch.Failed
            }
        } catch (e: Exception) {
            Timber.w(e, "GSEC: private store pointer not fetched")
            GsecPointerFetch.Failed
        }
    }

    override suspend fun localPointer(): String? = client.getAccountData(GsecContactsEventType.PRIVATE_STORE).getOrNull()

    override suspend fun writePointer(contentJson: String): Boolean =
        client.setAccountData(GsecContactsEventType.PRIVATE_STORE, contentJson).isSuccess

    override suspend fun createPrivateRoom(name: String, topic: String): String? {
        val roomId = client.createRoom(
            CreateRoomParameters(
                name = name,
                topic = topic,
                isEncrypted = true, // m.room.encryption in the initial state
                isDirect = false,
                visibility = RoomVisibility.Private,
                preset = RoomPreset.PRIVATE_CHAT,
                invite = emptyList(), // only the user
                roomAliasName = Optional.empty(),
            )
        ).getOrNull() ?: return null
        // Wait (up to ~10 s) for the sync to bring the new room, so the first names go out at once.
        repeat(20) {
            client.getJoinedRoom(roomId)?.let {
                it.destroy()
                return roomId.value
            }
            delay(500)
        }
        return roomId.value
    }

    override suspend fun state(roomId: String): GsecPrivateRoomState {
        val id = runCatching { RoomId(roomId) }.getOrNull() ?: return GsecPrivateRoomState.UNUSABLE
        val info = client.getRoomInfo(id).getOrNull() ?: return GsecPrivateRoomState.UNKNOWN
        return when (info.currentUserMembership) {
            CurrentUserMembership.LEFT, CurrentUserMembership.BANNED -> GsecPrivateRoomState.UNUSABLE
            CurrentUserMembership.INVITED, CurrentUserMembership.KNOCKED -> GsecPrivateRoomState.UNKNOWN
            CurrentUserMembership.JOINED -> when {
                // Only me (joined + invited): a room somebody else is in or invited to is not private any more.
                info.activeMembersCount > 1 -> GsecPrivateRoomState.UNUSABLE
                info.isEncrypted == true -> GsecPrivateRoomState.USABLE
                info.isEncrypted == false -> GsecPrivateRoomState.UNUSABLE
                else -> GsecPrivateRoomState.UNKNOWN
            }
        }
    }

    private suspend fun openRoom(roomId: String): JoinedRoom? {
        room?.let { if (it.roomId.value == roomId) return it else it.destroy() }
        return client.getJoinedRoom(RoomId(roomId)).also { room = it }
    }

    override suspend fun loadSnapshots(roomId: String): GsecSnapshotLoad {
        val joined = runCatching { openRoom(roomId) }.getOrNull() ?: return GsecSnapshotLoad.Failed
        val timeline = joined.liveTimeline
        var found = withTimeoutOrNull(5_000) { snapshots(timeline.timelineItems.first()) } ?: return GsecSnapshotLoad.Failed
        // Each snapshot holds the whole map, so the newest readable one is enough; page back a little if none.
        var pages = 0
        while (found.contents.isEmpty() && pages < 3) {
            pages++
            if (timeline.paginate(Timeline.PaginationDirection.BACKWARDS).isFailure) break
            delay(500)
            found = withTimeoutOrNull(5_000) { snapshots(timeline.timelineItems.first()) } ?: break
        }
        if (found.contents.isEmpty() && found.undecryptable > 0) return GsecSnapshotLoad.Undecryptable
        return GsecSnapshotLoad.Loaded(found.contents.map { it.second })
    }

    override suspend fun send(roomId: String, contentJson: String): Boolean {
        // Last line of defence: the names only ever go into an encrypted room with nobody else in it.
        if (state(roomId) != GsecPrivateRoomState.USABLE) {
            Timber.e("GSEC (L2-19): refusing to send custom names to a room that is not private and encrypted")
            return false
        }
        return sendRaw(RoomId(roomId), contentJson)
    }

    override fun observe(roomId: String, onSnapshot: (String) -> Unit): AutoCloseable? {
        val delivered = mutableSetOf<String>()
        val job = scope.launch {
            val joined = runCatching { openRoom(roomId) }.getOrNull() ?: return@launch
            joined.liveTimeline.timelineItems
                .onEach { items ->
                    for ((eventId, json) in snapshots(items).contents) {
                        if (delivered.add(eventId)) onSnapshot(json)
                    }
                }
                .launchIn(this)
        }
        return AutoCloseable {
            job.cancel()
        }
    }

    fun close() {
        room?.destroy()
        room = null
    }

    private data class Found(val contents: List<Pair<String, String>>, val undecryptable: Int)

    /** The decrypted snapshots the user sent (original event JSON) and how many of the user's messages are undecryptable. */
    private fun snapshots(items: List<MatrixTimelineItem>): Found {
        val contents = mutableListOf<Pair<String, String>>()
        var undecryptable = 0
        for (item in items) {
            val event = (item as? MatrixTimelineItem.Event)?.event ?: continue
            if (event.sender.value != ownUserId) continue
            when (event.content) {
                is UnableToDecryptContent -> undecryptable++
                is MessageContent -> {
                    val eventId = event.eventId?.value ?: continue
                    val json = runCatching { event.timelineItemDebugInfoProvider().originalJson }.getOrNull() ?: continue
                    if (json.contains(GsecContactsEventType.NICKNAMES_FIELD)) contents += eventId to json
                }
                else -> Unit
            }
        }
        return Found(contents, undecryptable)
    }
}
