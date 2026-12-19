/*
 * GSEC (R-2612, L2-10): Saved messages — the personal end-to-end encrypted room whose ID is kept in the account data
 * `eu.geopot.gsec.saved_messages` {version, room_id, created_ts}. Created only on an explicit user action (tap on the
 * pinned row, "Save to Saved"). Two devices creating one at the same time: every device keeps the record with the
 * oldest created_ts (then the smaller room ID) — GsecSavedMessagesResolution, same as iOS.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.impl.organize

import android.content.Context
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.SingleIn
import io.element.android.features.gsecl2a.api.GsecNoForwardService
import io.element.android.features.gsecl2a.api.GsecSaveRequest
import io.element.android.features.gsecl2a.api.GsecSavedMessagesService
import io.element.android.features.gsecl2a.api.R
import io.element.android.libraries.di.SessionScope
import io.element.android.libraries.di.annotations.ApplicationContext
import io.element.android.libraries.matrix.api.MatrixClient
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.createroom.CreateRoomParameters
import io.element.android.libraries.matrix.api.createroom.RoomPreset
import io.element.android.libraries.matrix.api.room.CurrentUserMembership
import io.element.android.libraries.matrix.api.room.gsec.l2a.GsecL2aMatrixService
import io.element.android.libraries.matrix.api.roomdirectory.RoomVisibility
import io.element.android.libraries.gsecl2a.GsecOrganizeEventType
import io.element.android.libraries.gsecl2a.GsecSavedMessageContent
import io.element.android.libraries.gsecl2a.GsecSavedMessageSource
import io.element.android.libraries.gsecl2a.GsecSavedMessagesRecord
import io.element.android.libraries.gsecl2a.GsecSavedMessagesResolution
import io.element.android.services.toolbox.api.strings.StringProvider
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.text.DateFormat
import java.util.Date

/** The parts of the SDK the Saved logic needs (tested with a fake). */
interface GsecSavedBackend {
    suspend fun localRecordJson(): String?
    suspend fun fetchRecordJson(): Result<String?>
    suspend fun writeRecordJson(json: String): Result<Unit>
    suspend fun isJoined(roomId: RoomId): Boolean
    suspend fun createRoom(): Result<RoomId>
    suspend fun sendMessage(roomId: RoomId, contentJson: String): Result<Unit>
    var createdHereJson: String?
    fun now(): Long = System.currentTimeMillis()
}

class GsecSavedMessagesLogic(
    private val backend: GsecSavedBackend,
    private val noForward: GsecNoForwardService,
    private val attribution: (GsecSavedMessageSource) -> String,
) : GsecSavedMessagesService {
    private val roomId = MutableStateFlow<RoomId?>(null)
    override val savedRoomId: StateFlow<RoomId?> = roomId.asStateFlow()
    private val mutex = Mutex()

    private var createdHere: GsecSavedMessagesRecord?
        get() = GsecSavedMessagesRecord.decode(backend.createdHereJson)
        set(value) {
            backend.createdHereJson = value?.encoded()
        }

    override suspend fun refresh() {
        if (mutex.isLocked) return // a creation is in progress; it applies the result itself
        mutex.withLock {
            val server = GsecSavedMessagesRecord.decode(backend.localRecordJson())
            // Only a room this device created and is still in may compete (a left room must never win back).
            val mine = createdHere?.takeIf { backend.isJoined(RoomId(it.roomID)) }
            apply(GsecSavedMessagesResolution.resolve(server, mine))
        }
    }

    private suspend fun apply(resolution: GsecSavedMessagesResolution) {
        if (resolution is GsecSavedMessagesResolution.UseAndWrite) {
            backend.writeRecordJson(resolution.record.encoded())
        }
        roomId.value = resolution.recordOrNull?.roomID?.let(::RoomId)
    }

    override suspend fun resolveRoom(create: Boolean): RoomId? = mutex.withLock {
        var server = backend.fetchRecordJson().fold(
            onSuccess = { GsecSavedMessagesRecord.decode(it) },
            onFailure = { GsecSavedMessagesRecord.decode(backend.localRecordJson()) },
        )
        // A recorded room the user is no longer in can't be used (a private room without members is dead).
        if (server != null && !backend.isJoined(RoomId(server.roomID))) server = null
        var mine = createdHere
        if (mine != null && !backend.isJoined(RoomId(mine.roomID))) {
            mine = null
            createdHere = null
        }
        val resolution = GsecSavedMessagesResolution.resolve(server, mine)
        if (resolution !is GsecSavedMessagesResolution.Create) {
            apply(resolution)
            return@withLock roomId.value
        }
        if (!create) return@withLock null
        val created = backend.createRoom().getOrNull() ?: return@withLock null
        val record = GsecSavedMessagesRecord(roomID = created.value, createdTimestamp = backend.now())
        createdHere = record
        // Race check: another device may have written its room in the meantime.
        // A left room in the record must not win over the new one (the user can't use it any more).
        val latest = backend.fetchRecordJson().getOrNull()?.let { GsecSavedMessagesRecord.decode(it) }
            ?.takeIf { it.roomID == record.roomID || backend.isJoined(RoomId(it.roomID)) }
        apply(GsecSavedMessagesResolution.resolve(latest, record))
        roomId.value
    }

    override suspend fun save(request: GsecSaveRequest): Result<Unit> {
        if (noForward.isEnabled(request.roomId)) return Result.failure(IllegalStateException("no forwarding in this room"))
        val target = resolveRoom(create = true) ?: return Result.failure(IllegalStateException("no Saved room"))
        val source = GsecSavedMessageSource(
            roomID = request.roomId.value,
            roomName = request.roomName,
            eventID = request.eventId?.value,
            senderID = request.senderId,
            senderName = request.senderName,
            date = request.timestampMs,
        )
        val line = attribution(source)
        val text = request.text
        return if (text != null) {
            backend.sendMessage(target, GsecSavedMessageContent.json(GsecSavedMessageContent.quote(text, source, line)))
        } else {
            // Media: the same encrypted file through Element X's forwarding path, then where it came from.
            request.forwardToRoom(target).onSuccess {
                backend.sendMessage(target, GsecSavedMessageContent.json(GsecSavedMessageContent.mediaAttribution(source, line)))
            }
        }
    }
}

@SingleIn(SessionScope::class)
@ContributesBinding(SessionScope::class)
class DefaultGsecSavedMessagesService(
    matrixClient: MatrixClient,
    matrixService: GsecL2aMatrixService,
    noForward: GsecNoForwardService,
    stringProvider: StringProvider,
    @ApplicationContext context: Context,
) : GsecSavedMessagesService by GsecSavedMessagesLogic(
    backend = SdkSavedBackend(matrixClient, matrixService, stringProvider, context),
    noForward = noForward,
    attribution = { source ->
        val date = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(source.date))
        stringProvider.getString(R.string.gsec_saved_attribution, source.displaySender, source.roomName, date)
    },
)

private class SdkSavedBackend(
    private val matrixClient: MatrixClient,
    private val matrixService: GsecL2aMatrixService,
    private val stringProvider: StringProvider,
    context: Context,
) : GsecSavedBackend {
    private val prefs = context.getSharedPreferences("gsec_saved_${matrixClient.sessionId.value.hashCode()}", Context.MODE_PRIVATE)

    override var createdHereJson: String?
        get() = prefs.getString("createdHere", null)
        set(value) {
            prefs.edit().putString("createdHere", value).apply()
        }

    override suspend fun localRecordJson(): String? = matrixService.accountData(GsecOrganizeEventType.SAVED_MESSAGES)

    override suspend fun fetchRecordJson(): Result<String?> = matrixService.fetchAccountData(GsecOrganizeEventType.SAVED_MESSAGES)

    override suspend fun writeRecordJson(json: String): Result<Unit> = matrixService.setAccountData(GsecOrganizeEventType.SAVED_MESSAGES, json)

    override suspend fun isJoined(roomId: RoomId): Boolean =
        matrixClient.getRoom(roomId)?.use { it.roomInfoFlow.value.currentUserMembership == CurrentUserMembership.JOINED } ?: false

    override suspend fun createRoom(): Result<RoomId> = matrixClient.createRoom(
        CreateRoomParameters(
            name = stringProvider.getString(R.string.gsec_saved_room_name),
            topic = stringProvider.getString(R.string.gsec_saved_room_topic),
            // m.room.encryption in the initial state; only the user is a member.
            isEncrypted = true,
            visibility = RoomVisibility.Private,
            preset = RoomPreset.PRIVATE_CHAT,
        )
    )

    override suspend fun sendMessage(roomId: RoomId, contentJson: String): Result<Unit> = matrixService.sendMessage(roomId, contentJson).map { }
}
