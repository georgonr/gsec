/*
 * GSEC (R-2612, L2-19): keeps the custom names in sync with the private encrypted room — port of iOS
 * GsecContacts/Store/GsecNicknameStore.swift + Sync/GsecNicknameSync.swift.
 *
 * - The local copy is used at once (also offline and on a fresh device whose keys have not arrived yet).
 * - A snapshot from the room is merged entry by entry; when this device knows something the snapshot lacks, it
 *   publishes the merged map. Publishing never deletes anything (absent ≠ restored), so a partial map is always safe.
 * - A room whose messages can't be decrypted yet is retried later; nothing is overwritten meanwhile.
 * - The room is created only on the first edit, after re-reading the account data from the server. If two devices
 *   create one at the same time, both keep the oldest (GsecPrivateStoreRecord.winner).
 * - Nothing is ever sent to a room that is not end-to-end encrypted or has another member (backend.state).
 * - The private room is recognised by its ID from the account data (never by its name), so gsec lab and gsec share it.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gsecl2b.contacts

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

sealed interface GsecPointerFetch {
    data class Content(val json: String) : GsecPointerFetch
    data object NotSet : GsecPointerFetch
    data object Failed : GsecPointerFetch
}

enum class GsecPrivateRoomState {
    /** Joined, encrypted, only me: safe to read and write. */
    USABLE,

    /** Not known yet (not synced to this device, encryption state unknown): wait, don't replace it. */
    UNKNOWN,

    /** Left, banned, unencrypted or has other members: never write there; a new room may be created. */
    UNUSABLE,
}

sealed interface GsecSnapshotLoad {
    /** Decrypted snapshot contents (event or content JSON) sent by the user. */
    data class Loaded(val contents: List<String>) : GsecSnapshotLoad

    /** Only undecryptable messages were found (keys not here yet). */
    data object Undecryptable : GsecSnapshotLoad

    /** The room's timeline could not be read. */
    data object Failed : GsecSnapshotLoad
}

/** What the sync needs from Matrix (the app's glue, a fake in tests). */
interface GsecPrivateStoreBackend {
    val ownUserId: String

    /** Server copy of the account data (GET …/account_data/eu.geopot.gsec.private_store). */
    suspend fun fetchPointer(): GsecPointerFetch

    /** The synced local copy of the account data (null = none). */
    suspend fun localPointer(): String?
    suspend fun writePointer(contentJson: String): Boolean

    /** Creates a private room, E2EE from creation, no other members; returns its ID. */
    suspend fun createPrivateRoom(name: String, topic: String): String?
    suspend fun state(roomId: String): GsecPrivateRoomState
    suspend fun loadSnapshots(roomId: String): GsecSnapshotLoad
    suspend fun send(roomId: String, contentJson: String): Boolean

    /** Starts delivering new snapshots (content or event JSON) to [onSnapshot]; call close() on the result to stop. */
    fun observe(roomId: String, onSnapshot: (String) -> Unit): AutoCloseable?
}

enum class GsecNicknameSyncStatus { IDLE, SYNCING, SYNCED, PENDING, WAITING_FOR_KEYS, FAILED }

/** The texts the sync writes (localised by the app; "gsec", never "gsec lab"). */
data class GsecPrivateStoreTexts(val roomName: String, val roomTopic: String, val noticeBody: String)

/** The custom names in effect on this device (thread-safe; persisted through [persist]). */
class GsecNicknameStore(
    initial: GsecNicknameLocalCopy = GsecNicknameLocalCopy(),
    private val persist: (GsecNicknameLocalCopy) -> Unit = {},
) {
    private val state = MutableStateFlow(initial)
    val copy: StateFlow<GsecNicknameLocalCopy> = state.asStateFlow()

    /** Original (non-custom) names seen by the app's hooks, for the profile screen. */
    private val originals = java.util.concurrent.ConcurrentHashMap<String, String>()

    val map: GsecNicknameMap get() = state.value.map
    val localCopy: GsecNicknameLocalCopy get() = state.value

    fun nickname(userId: String): String? = map.nickname(userId)

    /** Hook for every place that shows a person's name: the custom name if set, else [original]. */
    fun displayName(userId: String, original: String?): String? {
        val nickname = nickname(userId) ?: return original
        if (!original.isNullOrEmpty()) originals[userId] = original
        return nickname
    }

    fun noteOriginal(name: String, userId: String) {
        originals[userId] = name
    }

    fun originalName(userId: String): String? = originals[userId]

    fun isPrivateStoreRoom(roomId: String): Boolean = state.value.roomId == roomId

    @Synchronized
    fun setLocal(name: String?, userId: String, now: Long): GsecNicknameMap {
        val next = state.value.copy(map = state.value.map.set(name, userId, now), needsPublish = true)
        update(next)
        return next.map
    }

    @Synchronized
    fun merge(remote: GsecNicknameMap): GsecNicknameMap {
        val before = state.value
        val merged = before.map.merged(remote)
        if (merged != before.map) update(before.copy(map = merged))
        return merged
    }

    @Synchronized
    fun setNeedsPublish(value: Boolean) {
        if (state.value.needsPublish != value) update(state.value.copy(needsPublish = value))
    }

    @Synchronized
    fun setRoomId(roomId: String?) {
        if (state.value.roomId != roomId) update(state.value.copy(roomId = roomId))
    }

    @Synchronized
    fun replace(copy: GsecNicknameLocalCopy) {
        originals.clear()
        state.value = copy
    }

    private fun update(next: GsecNicknameLocalCopy) {
        state.value = next
        persist(next)
    }
}

class GsecNicknameSync(
    val store: GsecNicknameStore,
    private val texts: GsecPrivateStoreTexts,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private val statusFlow = MutableStateFlow(GsecNicknameSyncStatus.IDLE)
    val status: StateFlow<GsecNicknameSyncStatus> = statusFlow.asStateFlow()

    private var backend: GsecPrivateStoreBackend? = null
    private var record: GsecPrivateStoreRecord? = null
    private var observation: AutoCloseable? = null
    private var observedRoomId: String? = null
    private val mutex = Mutex()

    /** Everything the room is known to contain: the yardstick for "do I know something the room doesn't". */
    private var remoteKnown = GsecNicknameMap.EMPTY

    val roomId: String? get() = record?.roomId

    /** Attaches a backend (a new session); call [refresh] afterwards. */
    fun attach(backend: GsecPrivateStoreBackend) {
        detach()
        this.backend = backend
        remoteKnown = GsecNicknameMap.EMPTY
        statusFlow.value = if (store.localCopy.needsPublish) GsecNicknameSyncStatus.PENDING else GsecNicknameSyncStatus.IDLE
    }

    fun detach() {
        observation?.close()
        observation = null
        observedRoomId = null
        record = null
        backend = null
    }

    /** Re-reads the room (foreground, timer, after keys arrived) and publishes pending local edits. */
    suspend fun refresh() = mutex.withLock { performRefresh() }

    /** Sets (name) or restores (null / blank) a custom name. */
    suspend fun setNickname(name: String?, userId: String) {
        store.setLocal(name, userId, clock())
        statusFlow.value = GsecNicknameSyncStatus.PENDING
        mutex.withLock { performPublish(create = true) }
    }

    /** Live snapshot from the room (another device edited). Returns true when a publish should follow. */
    suspend fun receive(json: String) {
        val backend = backend ?: return
        val remote = GsecNicknameCodec.decode(json, backend.ownUserId) ?: return
        val needsPublish = mutex.withLock {
            store.merge(remote)
            remoteKnown = remoteKnown.merged(remote)
            if (status.value in setOf(GsecNicknameSyncStatus.WAITING_FOR_KEYS, GsecNicknameSyncStatus.IDLE, GsecNicknameSyncStatus.FAILED)) {
                statusFlow.value = GsecNicknameSyncStatus.SYNCED
            }
            store.map.hasNews(remoteKnown)
        }
        if (needsPublish) mutex.withLock { performPublish(create = false) }
    }

    private suspend fun performRefresh() {
        if (backend == null) return
        if (status.value != GsecNicknameSyncStatus.PENDING) statusFlow.value = GsecNicknameSyncStatus.SYNCING
        val roomId = resolveRoom(create = false)
        if (roomId == null) {
            statusFlow.value = when {
                store.localCopy.needsPublish -> GsecNicknameSyncStatus.PENDING
                status.value == GsecNicknameSyncStatus.SYNCING -> GsecNicknameSyncStatus.IDLE
                else -> status.value
            }
            return
        }
        val remote = load(roomId)
        if (store.localCopy.needsPublish || (remote != null && store.map.hasNews(remoteKnown))) {
            performPublish(create = false)
        }
    }

    private suspend fun load(roomId: String): GsecNicknameMap? {
        val backend = backend ?: return null
        return when (val result = backend.loadSnapshots(roomId)) {
            is GsecSnapshotLoad.Loaded -> {
                val remote = result.contents.mapNotNull { GsecNicknameCodec.decode(it, backend.ownUserId) }
                    .fold(GsecNicknameMap.EMPTY) { acc, map -> acc.merged(map) }
                store.merge(remote)
                remoteKnown = remoteKnown.merged(remote)
                statusFlow.value = if (store.localCopy.needsPublish) GsecNicknameSyncStatus.PENDING else GsecNicknameSyncStatus.SYNCED
                remote
            }
            GsecSnapshotLoad.Undecryptable -> {
                statusFlow.value = GsecNicknameSyncStatus.WAITING_FOR_KEYS
                null
            }
            GsecSnapshotLoad.Failed -> {
                statusFlow.value = if (store.localCopy.needsPublish) GsecNicknameSyncStatus.PENDING else GsecNicknameSyncStatus.FAILED
                null
            }
        }
    }

    private suspend fun performPublish(create: Boolean) {
        val backend = backend ?: return
        val roomId = resolveRoom(create)
        if (roomId == null) {
            statusFlow.value = GsecNicknameSyncStatus.PENDING
            return
        }
        // A fresh device that can't read the room yet still publishes its own edits: merging is additive.
        val map = store.map
        if (backend.send(roomId, GsecNicknameCodec.messageContentJson(map, texts.noticeBody))) {
            remoteKnown = remoteKnown.merged(map)
            store.setNeedsPublish(false)
            if (status.value != GsecNicknameSyncStatus.WAITING_FOR_KEYS) statusFlow.value = GsecNicknameSyncStatus.SYNCED
        } else {
            statusFlow.value = GsecNicknameSyncStatus.PENDING
        }
    }

    private suspend fun resolveRoom(create: Boolean): String? {
        val backend = backend ?: return null
        record?.let { known ->
            if (backend.state(known.roomId) == GsecPrivateRoomState.USABLE) {
                startObserving(known.roomId)
                return known.roomId
            }
        }
        var serverRecord: GsecPrivateStoreRecord?
        var serverKnown = true
        when (val fetch = backend.fetchPointer()) {
            is GsecPointerFetch.Content -> serverRecord = GsecPrivateStoreRecord.decode(fetch.json)
            GsecPointerFetch.NotSet -> serverRecord = null
            GsecPointerFetch.Failed -> {
                serverKnown = false
                serverRecord = GsecPrivateStoreRecord.decode(backend.localPointer())
            }
        }
        if (serverRecord != null) {
            when (backend.state(serverRecord.roomId)) {
                GsecPrivateRoomState.USABLE -> {
                    adopt(serverRecord)
                    return serverRecord.roomId
                }
                GsecPrivateRoomState.UNKNOWN -> {
                    // Not synced here yet (fresh device) — never replace a room we can't see yet.
                    store.setRoomId(serverRecord.roomId)
                    return null
                }
                GsecPrivateRoomState.UNUSABLE -> Unit
            }
        }
        // Without a reliable server answer a new room could duplicate one that exists: wait.
        if (!create || !serverKnown) return null
        val created = backend.createPrivateRoom(texts.roomName, texts.roomTopic)?.let { GsecPrivateStoreRecord(it, clock()) } ?: return null

        // Race check: another device may have written its room in the meantime — the oldest wins everywhere.
        var winner = created
        val again = backend.fetchPointer()
        if (again is GsecPointerFetch.Content) {
            val other = GsecPrivateStoreRecord.decode(again.json)
            if (other != null && other.roomId != created.roomId && backend.state(other.roomId) != GsecPrivateRoomState.UNUSABLE) {
                winner = GsecPrivateStoreRecord.winner(other, created)
            }
        }
        if (winner == created) backend.writePointer(created.encoded())
        if (backend.state(winner.roomId) == GsecPrivateRoomState.USABLE) {
            adopt(winner)
            return winner.roomId
        }
        store.setRoomId(winner.roomId)
        return null
    }

    private fun adopt(record: GsecPrivateStoreRecord) {
        if (this.record?.roomId != record.roomId) remoteKnown = GsecNicknameMap.EMPTY
        this.record = record
        store.setRoomId(record.roomId)
        startObserving(record.roomId)
    }

    /** Snapshots observed live are handed to [onLiveSnapshot] (the app re-enters [receive] on its own scope). */
    var onLiveSnapshot: ((String) -> Unit)? = null

    private fun startObserving(roomId: String) {
        val backend = backend ?: return
        if (observedRoomId == roomId) return
        observation?.close()
        observedRoomId = roomId
        observation = backend.observe(roomId) { json -> onLiveSnapshot?.invoke(json) }
    }
}
