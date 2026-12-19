/*
 * GSEC (LORA-PHASE2): the LoRa brain, shared rules with iOS. Owns no Android code: give it a [LoRaStore] and attach a
 * [LoRaRadio] when a board is connected.
 *  - connect sequence §1.4 steps 2–12 ([attach]);
 *  - pushes §1.3 / §4 (heard time, F3 contact fetch, 0x81 route refresh, 0x82 acks, 0x88 advert hops, 0x8F, 0x90);
 *  - received messages: prefix resolution (§2.2), dedup (§3.4), display time (§3.5), p:<prefix> conversations;
 *  - send state machine §3.2 (one 1:1 in flight, attempts 0–3, RESET_PATH before attempt 2, due_ms in the store,
 *    restart rules) and groups §3.3;
 *  - contacts / favourites / full board / cleanup §4.3, route discovery §4.4 (F9), groups §6, self advert §7,
 *    gsec key cards §8.
 * Everything runs on one mutex ([ops]) so the store is never written by two flows at once; the radio itself keeps
 * one command in flight.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.security.SecureRandom
import java.util.UUID

data class LoRaEngineStatus(
    val attached: Boolean = false,
    val ready: Boolean = false,
    val boardKey: String? = null,
    val selfInfo: SelfInfo? = null,
    val deviceInfo: DeviceInfo? = null,
    val batteryMilliVolts: Int? = null,
    val lastSnr: Float? = null,
    val lastRssi: Int? = null,
    /** Phone clock of [lastSnr] (§12.10: "Radio reception" uses the last 60 s). */
    val lastSnrAtMs: Long? = null,
    /** 0x90 or ERR 3 while writing a contact; cleared by a successful write or removal. */
    val boardFull: Boolean = false,
    val connectedAtMs: Long? = null,
)

sealed interface LoRaEngineEvent {
    /** A new received message (after dedup) — for notifications. [title] = contact or group name; [sender] only in groups. */
    data class Incoming(val conversationId: String, val messageId: String, val title: String, val sender: String?, val text: String) : LoRaEngineEvent
}

sealed interface AddContactResult {
    data object Added : AddContactResult

    /** type ≠ 1: stored for "Network" only. */
    data object IsInfrastructure : AddContactResult

    data object BoardFull : AddContactResult

    data object Invalid : AddContactResult
}

sealed interface GroupResult {
    data class Added(val secretHex: String) : GroupResult

    data class NoFreeSlot(val maxChannels: Int) : GroupResult

    data object NotConnected : GroupResult

    data object Invalid : GroupResult

    /** D178: a Public / #hashtag group — gsec LoRa has no public groups. */
    data object PublicNotAllowed : GroupResult
}

sealed interface PathResult {
    data class Found(val route: LoRaRoute) : PathResult

    data object NotFound : PathResult

    data object NotConnected : PathResult
}

enum class AdvertResult { Sent, TooSoon, NotConnected, Failed }

class LoRaEngine(
    private val store: LoRaStore,
    private val scope: CoroutineScope,
    private val clock: () -> Long = System::currentTimeMillis,
    private val log: (String) -> Unit = {},
    private val sleep: suspend (Long) -> Unit = { delay(it) },
    /** False in tests: the queue then only moves on [step]. */
    private val autoWorker: Boolean = true,
) {
    private val ops = Mutex()
    private val _status = MutableStateFlow(LoRaEngineStatus())
    val status: StateFlow<LoRaEngineStatus> = _status.asStateFlow()
    private val _events = MutableSharedFlow<LoRaEngineEvent>(extraBufferCapacity = 64)
    val events: SharedFlow<LoRaEngineEvent> = _events.asSharedFlow()

    private var radio: LoRaRadio? = null
    private var pushJob: Job? = null
    private var workerJob: Job? = null
    private val kicks = Channel<Unit>(Channel.CONFLATED)
    private var skewSeconds = 0L
    private var drainAgain = false
    private var draining = false
    private var lastManualAdvertMs = 0L
    private val recentAdverts = HashMap<String, Pair<Long, Int>>() // key → (time, min hops in the 30 s window)
    private val recentAdvertSnr = HashMap<String, Float>()
    private var pathWaiter: Pair<String, CompletableDeferred<Frame.PathDiscoveryResponse>>? = null

    /** The conversation on screen: incoming messages there are not counted as unread. */
    @Volatile var openConversationId: String? = null

    private val json = Json { ignoreUnknownKeys = true }

    init {
        // §3.2 step 9: after a restart nothing is "sending", and nothing ever turns into failed by itself
        store.transaction {
            store.pendingOutgoing().filter { it.state == LoRaMessageState.Sending }.forEach {
                store.updateMessage(it.copy(state = LoRaMessageState.Queued))
            }
        }
    }

    private fun now() = clock()

    private val boardKey: String? get() = _status.value.boardKey

    // region connect

    /** §1.4 steps 2–12. Returns true when the board is ready. */
    suspend fun attach(radio: LoRaRadio): Boolean {
        detach()
        this.radio = radio
        _status.value = LoRaEngineStatus(attached = true)
        pushJob = scope.launch(start = CoroutineStart.UNDISPATCHED) { radio.pushes.collect { onPush(it) } }
        val ok = ops.withLock { connectSequence(radio) }
        if (!ok) return false
        _status.update { it.copy(ready = true, connectedAtMs = now()) }
        log("ready")
        drain()
        ops.withLock { afterReady(radio) }
        if (autoWorker) workerJob = scope.launch { runWorker() }
        kick()
        return true
    }

    fun detach() {
        pushJob?.cancel()
        workerJob?.cancel()
        pushJob = null
        workerJob = null
        radio = null
        pathWaiter?.second?.cancel()
        pathWaiter = null
        _status.update { LoRaEngineStatus(boardKey = it.boardKey, selfInfo = it.selfInfo, deviceInfo = it.deviceInfo, batteryMilliVolts = it.batteryMilliVolts) }
        // anything that was on its way to the board goes back to the queue
        store.transaction {
            store.pendingOutgoing().filter { it.state == LoRaMessageState.Sending }.forEach { store.updateMessage(it.copy(state = LoRaMessageState.Queued)) }
        }
    }

    private suspend fun connectSequence(radio: LoRaRadio): Boolean {
        val self = radio.appStart() ?: return false
        val key = self.publicKeyHex
        _status.update { it.copy(selfInfo = self, boardKey = key) }
        store.setMeta(MetaKeys.LAST_BOARD_KEY, key)
        val device = radio.deviceQuery()
        _status.update { it.copy(deviceInfo = device) }
        var board = store.board(key) ?: BoardRow(boardKey = key, name = self.name)
        board = board.copy(
            name = self.name,
            maxContacts = device?.maxContacts ?: board.maxContacts,
            maxChannels = device?.maxChannels ?: board.maxChannels,
            lastSeenMs = now(),
        )
        store.upsertBoard(board)
        if (!SlovakPreset.matches(self.radio)) {
            if (radio.setRadioParams(SlovakPreset.params).isOk) _status.update { it.copy(selfInfo = self.copy(radio = SlovakPreset.params)) }
        }
        // step 5: people are added by the board itself, infrastructure only reported (F2)
        if (self.manualAddContacts != 1) radio.setOtherParamsManualAdd()
        val autoadd = radio.getAutoaddConfig()
        if (autoadd != GSecCoreProtocol.AUTOADD_CONFIG_GSEC) radio.setAutoaddConfig(GSecCoreProtocol.AUTOADD_CONFIG_GSEC)
        // step 6
        val boardNow = radio.getDeviceTime()
        skewSeconds = if (boardNow != null && boardNow > 0) now() / 1000 - boardNow else 0
        // step 7
        syncContacts(radio, key)
        // step 8: ERR 6 (board ahead) is fine, the skew handles it
        radio.setDeviceTime(now() / 1000)
        // step 9
        refreshSlots(radio, key, board.maxChannels)
        // step 10
        radio.getBatteryMilliVolts()?.let { mv -> _status.update { it.copy(batteryMilliVolts = mv) } }
        return true
    }

    private suspend fun syncContacts(radio: LoRaRadio, key: String) {
        val board = store.board(key) ?: return
        val known = store.boardContacts(key)
        var since = board.sinceLastmod
        var result = radio.getContacts(since) ?: return
        var full = since == 0L
        if (since > 0 && result.count != known.size.toLong()) {
            result = radio.getContacts(0) ?: return
            since = 0
            full = true
        }
        val nowMs = now()
        store.transaction {
            val byKey = known.associateBy { it.publicKey }
            result.contacts.forEach { rc -> applyBoardRecord(key, rc, byKey[rc.publicKeyHex], nowMs, heardFromLastmod = true) }
            if (full) {
                val onBoard = result.contacts.map { it.publicKeyHex }.toSet()
                known.filter { it.publicKey !in onBoard }.forEach { store.deleteBoardContact(key, it.publicKey) }
            }
            store.upsertBoard(board.copy(sinceLastmod = maxOf(since, result.mostRecentLastMod, board.sinceLastmod.takeIf { !full } ?: 0)))
            resolvePrefixConversations()
        }
    }

    /** One record of the board (GET_CONTACTS / GET_CONTACT_BY_KEY) into contact + board_contact. */
    private fun applyBoardRecord(key: String, rc: RadioContact, stored: BoardContactRow?, nowMs: Long, heardFromLastmod: Boolean) {
        val pk = rc.publicKeyHex
        val existing = store.contact(pk)
        var heard = existing?.heardAtMs
        if (heardFromLastmod && rc.lastMod > (stored?.lastmod ?: 0)) {
            heard = LoRaTime.heardFromLastmod(heard, rc.lastMod, skewSeconds, nowMs)
        }
        val base = existing ?: ContactRow(publicKey = pk, type = rc.type, name = rc.name, createdMs = nowMs)
        store.upsertContact(
            base.copy(
                type = rc.type,
                name = rc.name.ifBlank { base.name },
                isSaved = base.isSaved || rc.type == LoRaNodeType.Chat.value,
                heardAtMs = heard?.let { minOf(it, nowMs) },
                outPathLen = rc.outPathLen,
                outPath = rc.outPath,
            )
        )
        store.upsertBoardContact(BoardContactRow(key, pk, rc.lastMod, rc.lastAdvert, rc.flags))
    }

    private suspend fun refreshSlots(radio: LoRaRadio, key: String, maxChannels: Int) {
        val slots = mutableListOf<BoardSlotRow>()
        val max = maxChannels.takeIf { it > 0 } ?: 8
        for (i in 0 until max) {
            val slot = radio.getChannel(i) ?: break
            if (!slot.isEmpty) slots += BoardSlotRow(key, i, Hex.encode(slot.secret))
            // a private group the board had before (phase 1 or another app) shows up in Skupiny; D178: Public and
            // #hashtag slots stay on the board (firmware re-creates Public in slot 0) but are never taken over
            if (!slot.isEmpty && GsecChannels.kind(slot) == ChannelKind.Private && !GsecChannels.isPublic(slot.name, Hex.encode(slot.secret))) {
                val secret = Hex.encode(slot.secret)
                if (store.groups().none { it.secretHex == secret } && secret !in removedGroups() && secret !in pendingGroupRemovals()) {
                    store.upsertGroup(GroupRow(secret, slot.name, LoRaGroupKind.Private, createdMs = now()))
                }
            }
        }
        store.transaction {
            store.replaceBoardSlots(key, slots)
            // phase-1 messages of "ch:idxN" (§9)
            slots.forEach { s ->
                if (store.conversation("p:slot${s.slot}") != null) moveConversation("p:slot${s.slot}", ConversationId.group(s.secretHex))
            }
        }
    }

    private suspend fun afterReady(radio: LoRaRadio) {
        val key = boardKey ?: return
        // pending removals done while disconnected
        val removals = stringList(MetaKeys.PENDING_REMOVALS)
        removals.forEach { pk -> if (store.boardContacts(key).any { it.publicKey == pk }) radio.removeContact(Hex.decode(pk)) }
        if (removals.isNotEmpty()) {
            removals.forEach { store.deleteBoardContact(key, it) }
            store.setMeta(MetaKeys.PENDING_REMOVALS, null)
        }
        // §18 D2: slots of groups removed without a board are emptied before missing groups are written
        applyPendingGroupRemovals(radio, key)
        // §4.3: contacts the user wants and groups that are missing on this board
        favouriteWorthy().forEach { pk -> ensureOnBoard(radio, key, pk) }
        visibleGroups().forEach { g -> ensureSlot(radio, key, g.secretHex, g.name) }
        // §7: auto advert to the neighbourhood at most once an hour
        val last = store.meta(MetaKeys.LAST_SELF_ADVERT_MS)?.toLongOrNull() ?: 0
        if (now() - last >= LoRaTime.HOUR_MS) {
            if (radio.sendSelfAdvert(flood = false).isOk) store.setMeta(MetaKeys.LAST_SELF_ADVERT_MS, now().toString())
        }
    }

    // endregion

    // region favourites / board contacts

    private fun stringList(key: String): List<String> =
        store.meta(key)?.let { runCatching { json.decodeFromString<List<String>>(it) }.getOrNull() }.orEmpty()

    private fun setStringList(key: String, list: Collection<String>) {
        store.setMeta(key, if (list.isEmpty()) null else json.encodeToString(list.distinct()))
    }

    private fun removedGroups(): List<String> = stringList(MetaKeys.REMOVED_GROUPS)

    private fun pendingGroupRemovals(): List<String> = stringList(MetaKeys.PENDING_GROUP_REMOVALS)

    private fun dropPendingGroupRemoval(secretHex: String) {
        setStringList(MetaKeys.PENDING_GROUP_REMOVALS, pendingGroupRemovals() - secretHex)
    }

    /**
     * §18 D2: a removed group's slot is emptied on every ready board, so the group does not come back. A removal is
     * done once the board has no slot with that secret; after a failed SET_CHANNEL it stays for the next connection.
     */
    private suspend fun applyPendingGroupRemovals(radio: LoRaRadio, key: String) {
        for (secret in pendingGroupRemovals()) {
            val slot = store.boardSlots(key).firstOrNull { it.secretHex == secret }
            if (slot == null) {
                dropPendingGroupRemoval(secret)
                continue
            }
            if (radio.setChannel(slot.slot, "", ByteArray(GSecCoreProtocol.CHANNEL_SECRET_SIZE)).isOk) {
                store.replaceBoardSlots(key, store.boardSlots(key).filterNot { it.slot == slot.slot })
                dropPendingGroupRemoval(secret)
            }
        }
    }

    /** Groups in „Skupiny“: not removed and, D178, never a Public / #hashtag group (old rows stay in the DB, hidden). */
    fun visibleGroups(): List<GroupRow> {
        val removed = removedGroups().toSet()
        return store.groups().filter { it.secretHex !in removed && !it.isPublic }
    }

    /** Contacts that must be favourites on the board: pinned (hand / QR / gsec) or with a conversation. */
    private fun favouriteWorthy(): Set<String> {
        val pinned = stringList(MetaKeys.PINNED_CONTACTS)
        val withConversation = store.conversations().mapNotNull { ConversationId.contactKey(it.id) }
        return (pinned + withConversation).filter { store.contact(it)?.let { c -> c.isSaved && c.type == LoRaNodeType.Chat.value } == true }.toSet()
    }

    private fun pin(pk: String) = setStringList(MetaKeys.PINNED_CONTACTS, stringList(MetaKeys.PINNED_CONTACTS) + pk)

    private fun unpin(pk: String) = setStringList(MetaKeys.PINNED_CONTACTS, stringList(MetaKeys.PINNED_CONTACTS) - pk)

    /**
     * §4.3: a new contact is written with flags 0x01, unknown route, last_advert 0, lastmod 1; an existing one gets
     * flags |= 1 by echoing the board's own record (lastmod stays, §4.2 rule 3). Result: OK / ERR / no response.
     */
    private suspend fun ensureOnBoard(radio: LoRaRadio, key: String, pk: String): CmdResult {
        val existing = store.boardContacts(key).firstOrNull { it.publicKey == pk }
        val pkBytes = Hex.decode(pk)
        if (existing != null) {
            if (existing.isFavourite) return CmdResult.Ok
            val record = radio.getContactByKey(pkBytes) ?: return CmdResult.NoResponse
            val r = radio.addUpdateContact(Commands.updateContact(record, flags = record.flags or GSecCoreProtocol.FLAG_FAVOURITE))
            if (r.isOk) store.upsertBoardContact(existing.copy(flags = record.flags or GSecCoreProtocol.FLAG_FAVOURITE, lastmod = record.lastMod))
            return r
        }
        val contact = store.contact(pk) ?: return CmdResult.Err(-1)
        val r = radio.addUpdateContact(
            Commands.addUpdateContact(
                publicKey = pkBytes,
                name = contact.name.ifBlank { contact.displayName },
                lastAdvert = 0,
                type = contact.type,
                flags = GSecCoreProtocol.FLAG_FAVOURITE,
                outPathLen = GSecCoreProtocol.OUT_PATH_UNKNOWN,
                latLonLastMod = Triple(0, 0, 1L),
            )
        )
        when {
            r.isOk -> {
                store.upsertBoardContact(BoardContactRow(key, pk, lastmod = 1, lastAdvert = 0, flags = GSecCoreProtocol.FLAG_FAVOURITE))
                _status.update { it.copy(boardFull = false) }
            }
            r == CmdResult.Err(ErrCode.TABLE_FULL) -> _status.update { it.copy(boardFull = true) }
        }
        return r
    }

    // endregion

    // region pushes

    private suspend fun onPush(frame: Frame) {
        when (frame) {
            Frame.MsgWaiting -> scope.launch { drain() }
            is Frame.SendConfirmed -> ops.withLock { onAck(frame.ack, frame.roundTripMs) }
            is Frame.LogRxData -> onRawPacket(frame)
            is Frame.PathDiscoveryResponse -> {
                val w = pathWaiter
                if (w != null && w.first.startsWith(frame.pubKeyPrefixHex)) w.second.complete(frame)
            }
            else -> ops.withLock { onContactPush(frame) }
        }
    }

    private fun onRawPacket(frame: Frame.LogRxData) {
        _status.update { it.copy(lastSnr = frame.snr, lastRssi = frame.rssi, lastSnrAtMs = now()) }
        val heard = AdvertPacket.parse(frame.raw) ?: return
        val nowMs = now()
        val prev = recentAdverts[heard.publicKeyHex]
        val hops = if (prev != null && nowMs - prev.first <= ADVERT_WINDOW_MS) minOf(prev.second, heard.hops) else heard.hops
        recentAdverts[heard.publicKeyHex] = (prev?.first?.takeIf { nowMs - it <= ADVERT_WINDOW_MS } ?: nowMs) to hops
        if (hops == heard.hops) recentAdvertSnr[heard.publicKeyHex] = frame.snr
        store.contact(heard.publicKeyHex)?.let { c ->
            store.upsertContact(c.copy(heardAtMs = nowMs, advertHops = hops, advertSnr = recentAdvertSnr[heard.publicKeyHex]?.toDouble()))
        }
    }

    private fun withRecentAdvert(c: ContactRow): ContactRow {
        val r = recentAdverts[c.publicKey] ?: return c
        if (now() - r.first > ADVERT_WINDOW_MS) return c
        return c.copy(advertHops = r.second, advertSnr = recentAdvertSnr[c.publicKey]?.toDouble())
    }

    private suspend fun onContactPush(frame: Frame) {
        val radio = radio ?: return
        val key = boardKey ?: return
        val nowMs = now()
        when (frame) {
            is Frame.Advert -> {
                val pk = Hex.encode(frame.publicKey)
                if (store.boardContacts(key).none { it.publicKey == pk } || store.contact(pk) == null) {
                    // F3: the board added it by itself and only told us the key
                    radio.getContactByKey(frame.publicKey)?.let { rc ->
                        store.transaction {
                            applyBoardRecord(key, rc, null, nowMs, heardFromLastmod = false)
                            resolvePrefixConversations()
                        }
                    }
                }
                store.contact(pk)?.let { store.upsertContact(withRecentAdvert(it).copy(heardAtMs = nowMs)) }
            }
            is Frame.PathUpdated -> {
                val pk = Hex.encode(frame.publicKey)
                val stored = store.boardContacts(key).firstOrNull { it.publicKey == pk }
                radio.getContactByKey(frame.publicKey)?.let { rc -> applyBoardRecord(key, rc, stored, nowMs, heardFromLastmod = false) }
                store.contact(pk)?.let { store.upsertContact(it.copy(heardAtMs = nowMs)) }
            }
            is Frame.NewAdvert -> {
                // an advert the board did NOT store: infrastructure, or a person when the board is full
                val rc = frame.contact
                val existing = store.contact(rc.publicKeyHex)
                val base = existing ?: ContactRow(publicKey = rc.publicKeyHex, type = rc.type, name = rc.name, createdMs = nowMs)
                store.transaction {
                    store.upsertContact(
                        withRecentAdvert(base).copy(
                            type = rc.type,
                            name = rc.name.ifBlank { base.name },
                            heardAtMs = nowMs,
                            outPathLen = if (existing == null) rc.outPathLen else existing.outPathLen,
                        )
                    )
                    resolvePrefixConversations()
                }
            }
            is Frame.ContactDeleted -> store.deleteBoardContact(key, Hex.encode(frame.publicKey))
            Frame.ContactsFull -> _status.update { it.copy(boardFull = true) }
            else -> Unit
        }
    }

    // endregion

    // region receiving

    /** SYNC_NEXT_MESSAGE until NO_MORE_MESSAGES; a call while draining makes the running loop go on. */
    suspend fun drain() {
        val radio = radio ?: return
        synchronized(this) {
            drainAgain = true
            if (draining) return
            draining = true
        }
        try {
            while (true) {
                synchronized(this) {
                    if (!drainAgain) {
                        draining = false
                        return
                    }
                    drainAgain = false
                }
                var guard = 0
                while (guard++ < MAX_DRAIN) {
                    val f = radio.syncNextMessage() ?: break
                    if (f == Frame.NoMoreMessages) break
                    ops.withLock {
                        when (f) {
                            is Frame.ContactMessage -> onDirectMessage(radio, f)
                            is Frame.ChannelMessage -> onGroupMessage(f)
                            else -> Unit
                        }
                    }
                }
            }
        } finally {
            synchronized(this) { draining = false }
        }
    }

    /** Full key of a 6-byte prefix; contacts on the current board first. */
    private fun resolvePrefix(prefix12: String): String? {
        val key = boardKey
        val onBoard = key?.let { store.boardContacts(it).map { bc -> bc.publicKey } }.orEmpty()
        return onBoard.firstOrNull { it.startsWith(prefix12) } ?: store.contacts().firstOrNull { it.publicKey.startsWith(prefix12) }?.publicKey
    }

    private suspend fun onDirectMessage(radio: LoRaRadio, f: Frame.ContactMessage) {
        val nowMs = now()
        val prefix = f.pubKeyPrefixHex
        var pk = resolvePrefix(prefix)
        if (pk == null) {
            boardKey?.let { syncContacts(radio, it) }
            pk = resolvePrefix(prefix)
        }
        val conv = if (pk != null) ConversationId.contact(pk) else ConversationId.prefix(prefix)
        val id = UUID.randomUUID().toString()
        val inserted = store.transaction {
            val ok = store.insertMessage(
                MessageRow(
                    id = id,
                    conversationId = conv,
                    outgoing = false,
                    senderKey = pk ?: prefix,
                    text = f.text,
                    radioTs = f.senderTimestamp,
                    displayMs = LoRaTime.displayMs(f.senderTimestamp, nowMs),
                    seq = store.nextSeq(),
                    state = LoRaMessageState.Received,
                    snr = f.snr?.toDouble(),
                    pathLen = f.pathLen,
                    dedupKey = LoRaDedup.direct(prefix, f.senderTimestamp, f.text),
                )
            )
            if (ok) touchConversation(conv, LoRaTime.displayMs(f.senderTimestamp, nowMs), incoming = true)
            if (pk != null) {
                store.contact(pk)?.let { c -> store.upsertContact(c.copy(heardAtMs = nowMs, lastMsgSnr = f.snr?.toDouble() ?: c.lastMsgSnr, isSaved = true)) }
            }
            ok
        }
        if (!inserted) return
        if (pk != null) boardKey?.let { ensureOnBoard(radio, it, pk) }
        val name = pk?.let { store.contact(it)?.displayName } ?: prefix.take(8)
        _events.tryEmit(LoRaEngineEvent.Incoming(conv, id, name, null, f.text))
    }

    private fun onGroupMessage(f: Frame.ChannelMessage) {
        val key = boardKey ?: return
        val secret = store.boardSlots(key).firstOrNull { it.slot == f.channelIndex }?.secretHex ?: return
        // D178: Public (slot 0) and #hashtag messages are drained from the queue but not stored, notified or counted
        if (secret == GsecChannels.PUBLIC_SECRET_HEX || store.groups().any { it.secretHex == secret && it.isPublic }) {
            log("public group message (slot ${f.channelIndex}): dropped")
            return
        }
        val group = visibleGroups().firstOrNull { it.secretHex == secret }
        if (group == null) {
            log("group message for a group not in Skupiny (slot ${f.channelIndex}): dropped")
            return
        }
        val nowMs = now()
        val parts = ChannelText.split(f.text)
        val conv = ConversationId.group(secret)
        val id = UUID.randomUUID().toString()
        val inserted = store.transaction {
            val ok = store.insertMessage(
                MessageRow(
                    id = id,
                    conversationId = conv,
                    outgoing = false,
                    senderName = parts.senderName,
                    text = parts.text,
                    radioTs = f.senderTimestamp,
                    displayMs = LoRaTime.displayMs(f.senderTimestamp, nowMs),
                    seq = store.nextSeq(),
                    state = LoRaMessageState.Received,
                    snr = f.snr?.toDouble(),
                    pathLen = f.pathLen,
                    dedupKey = LoRaDedup.group(secret, f.senderTimestamp, f.text),
                )
            )
            if (ok) touchConversation(conv, LoRaTime.displayMs(f.senderTimestamp, nowMs), incoming = true)
            ok
        }
        if (inserted) _events.tryEmit(LoRaEngineEvent.Incoming(conv, id, group.name, parts.senderName, parts.text))
    }

    private fun touchConversation(id: String, atMs: Long, incoming: Boolean) {
        val c = store.conversation(id) ?: ConversationRow(id)
        val isOpen = openConversationId == id
        store.upsertConversation(
            c.copy(
                lastMessageMs = maxOf(c.lastMessageMs, atMs),
                unread = if (incoming && !isOpen) c.unread + 1 else c.unread,
                lastReadMs = if (isOpen) now() else c.lastReadMs,
            )
        )
    }

    private fun moveConversation(from: String, to: String) {
        val src = store.conversation(from) ?: return
        val dst = store.conversation(to) ?: ConversationRow(to)
        store.moveMessages(from, to)
        store.upsertConversation(
            dst.copy(lastMessageMs = maxOf(dst.lastMessageMs, src.lastMessageMs), unread = dst.unread + src.unread, lastReadMs = maxOf(dst.lastReadMs, src.lastReadMs))
        )
        store.deleteConversation(from)
    }

    /** p:<prefix12> conversations whose sender became known move to c:<pubkey>. */
    private fun resolvePrefixConversations() {
        store.conversations().forEach { c ->
            val prefix = ConversationId.unresolvedPrefix(c.id) ?: return@forEach
            val pk = resolvePrefix(prefix) ?: return@forEach
            moveConversation(c.id, ConversationId.contact(pk))
            store.contact(pk)?.let { store.upsertContact(it.copy(isSaved = true)) }
        }
    }

    // endregion

    // region sending

    fun kick() {
        kicks.trySend(Unit)
    }

    /** §3.2 step 1. Returns the message id, null when the text does not fit or the conversation cannot be sent to. */
    suspend fun sendText(conversationId: String, text: String): String? = ops.withLock {
        val nodeName = _status.value.selfInfo?.name
        val isGroup = conversationId.startsWith("g:")
        if (!isGroup && ConversationId.contactKey(conversationId) == null) return@withLock null
        // D178: nothing is sent to a Public / #hashtag group
        ConversationId.groupSecret(conversationId)?.let { secret ->
            if (secret == GsecChannels.PUBLIC_SECRET_HEX || store.groups().any { it.secretHex == secret && it.isPublic }) return@withLock null
        }
        if (!LoRaTextLimit.canSend(text, if (isGroup) nodeName.orEmpty() else null)) return@withLock null
        val nowMs = now()
        val lastTs = store.messages(conversationId).filter { it.outgoing }.maxOfOrNull { it.radioTs } ?: 0
        val id = UUID.randomUUID().toString()
        store.transaction {
            store.insertMessage(
                MessageRow(
                    id = id,
                    conversationId = conversationId,
                    outgoing = true,
                    text = text,
                    radioTs = maxOf(nowMs / 1000, lastTs + 1),
                    displayMs = nowMs,
                    seq = store.nextSeq(),
                    state = LoRaMessageState.Queued,
                )
            )
            touchConversation(conversationId, nowMs, incoming = false)
            ConversationId.contactKey(conversationId)?.let { pk -> store.contact(pk)?.let { store.upsertContact(it.copy(isSaved = true)) } }
        }
        kick()
        id
    }

    /** §3.2 step 7: same radio_ts, ack codes kept, attempt 0. */
    suspend fun retry(messageId: String) {
        ops.withLock {
            val m = store.message(messageId) ?: return@withLock
            if (m.state != LoRaMessageState.Unconfirmed && m.state != LoRaMessageState.Failed) return@withLock
            store.updateMessage(m.copy(state = LoRaMessageState.Queued, attempt = 0, dueMs = null))
        }
        kick()
    }

    private suspend fun runWorker() {
        while (true) {
            val wait = ops.withLock { step() }
            withTimeoutOrNull(wait) { kicks.receive() }
        }
    }

    /** One pass of the queue; returns how long to wait before the next pass (unless kicked). */
    internal suspend fun step(): Long {
        val radio = radio ?: return IDLE_MS
        val key = boardKey ?: return IDLE_MS
        if (!_status.value.ready) return IDLE_MS
        val pending = store.pendingOutgoing()
        // groups: no ack, no automatic retry
        pending.filter { it.conversationId.startsWith("g:") && it.state == LoRaMessageState.Queued }.forEach { sendGroup(radio, key, it) }
        val direct = pending.filter { it.conversationId.startsWith("c:") }
        val nowMs = now()
        val waiting = direct.filter { it.state == LoRaMessageState.AwaitingAck }
        // timeouts first (also those from before a restart)
        waiting.filter { (it.dueMs ?: 0) <= nowMs }.forEach { onTimeout(radio, key, it) }
        val stillWaiting = store.pendingOutgoing().filter { it.conversationId.startsWith("c:") && it.state == LoRaMessageState.AwaitingAck }
        if (stillWaiting.isNotEmpty()) {
            // F6: one 1:1 in flight
            val next = stillWaiting.minOf { it.dueMs ?: nowMs } - now()
            return next.coerceIn(MIN_WAIT_MS, IDLE_MS)
        }
        val queued = store.pendingOutgoing().firstOrNull { it.conversationId.startsWith("c:") && it.state == LoRaMessageState.Queued }
            ?: return IDLE_MS
        attempt(radio, key, queued)
        return MIN_WAIT_MS
    }

    private suspend fun onTimeout(radio: LoRaRadio, key: String, m: MessageRow) {
        if (m.attempt >= GSecCoreProtocol.MAX_ATTEMPT) {
            store.updateMessage(m.copy(state = LoRaMessageState.Unconfirmed, dueMs = null))
            return
        }
        val next = m.copy(attempt = m.attempt + 1)
        if (next.attempt == 2 && !m.lastFlood) {
            ConversationId.contactKey(m.conversationId)?.let { radio.resetPath(Hex.decode(it)) }
        }
        store.updateMessage(next)
        attempt(radio, key, next)
    }

    /** §3.2 steps 3–4 for the current [MessageRow.attempt]. */
    private suspend fun attempt(radio: LoRaRadio, key: String, m: MessageRow) {
        val pk = ConversationId.contactKey(m.conversationId) ?: return
        if (store.boardContacts(key).none { it.publicKey == pk }) {
            when (val r = ensureOnBoard(radio, key, pk)) {
                CmdResult.Ok -> Unit
                CmdResult.NoResponse -> return
                is CmdResult.Err -> {
                    store.updateMessage(m.copy(state = LoRaMessageState.Failed, dueMs = null))
                    log("contact could not be written (ERR ${r.code}): message failed")
                    return
                }
            }
        } else {
            ensureOnBoard(radio, key, pk)
        }
        store.updateMessage(m.copy(state = LoRaMessageState.Sending))
        val prefix = Hex.decode(pk).copyOf(GSecCoreProtocol.PUB_KEY_PREFIX_SIZE)
        var rewritten = false
        var busy = 0
        while (true) {
            when (val r = radio.sendText(prefix, m.text, m.radioTs, m.attempt)) {
                is SendResult.Sent -> {
                    val ack = GSecCoreClient.ackHex(r.expectedAck)
                    val cur = store.message(m.id) ?: m
                    if (cur.state == LoRaMessageState.Delivered) return
                    store.updateMessage(
                        cur.copy(
                            state = LoRaMessageState.AwaitingAck,
                            attempt = m.attempt,
                            ackCodes = (cur.ackCodes + ack).distinct(),
                            lastFlood = r.flood,
                            dueMs = LoRaTime.dueAfter(r.estTimeoutMs, now()),
                        )
                    )
                    return
                }
                is SendResult.Err -> when {
                    r.code == ErrCode.NOT_FOUND && !rewritten -> {
                        rewritten = true
                        store.deleteBoardContact(key, pk)
                        if (ensureOnBoard(radio, key, pk) != CmdResult.Ok) {
                            store.updateMessage(m.copy(state = LoRaMessageState.Failed))
                            return
                        }
                    }
                    r.code == ErrCode.TABLE_FULL && busy < 3 -> {
                        busy++
                        sleep(BUSY_RETRY_MS)
                    }
                    else -> {
                        // like a timeout: the next pass moves to the next attempt
                        store.updateMessage(m.copy(state = LoRaMessageState.AwaitingAck, dueMs = now()))
                        return
                    }
                }
                SendResult.NoResponse -> {
                    store.updateMessage(m.copy(state = LoRaMessageState.Queued))
                    return
                }
            }
        }
    }

    private suspend fun sendGroup(radio: LoRaRadio, key: String, m: MessageRow) {
        val secret = ConversationId.groupSecret(m.conversationId) ?: return
        store.updateMessage(m.copy(state = LoRaMessageState.Sending))
        var slot = store.boardSlots(key).firstOrNull { it.secretHex == secret }?.slot
        if (slot == null) slot = ensureSlot(radio, key, secret, store.groups().firstOrNull { it.secretHex == secret }?.name.orEmpty())
        if (slot == null) {
            store.updateMessage(m.copy(state = LoRaMessageState.Failed))
            return
        }
        var r = radio.sendChannelText(slot, m.text, m.radioTs)
        if (r == CmdResult.Err(ErrCode.NOT_FOUND)) {
            store.replaceBoardSlots(key, store.boardSlots(key).filterNot { it.slot == slot })
            val again = ensureSlot(radio, key, secret, store.groups().firstOrNull { it.secretHex == secret }?.name.orEmpty())
            r = if (again != null) radio.sendChannelText(again, m.text, m.radioTs) else r
        }
        store.updateMessage(
            m.copy(
                state = when (r) {
                    CmdResult.Ok -> LoRaMessageState.SentGroup
                    CmdResult.NoResponse -> LoRaMessageState.Queued
                    is CmdResult.Err -> LoRaMessageState.Failed
                }
            )
        )
    }

    private fun onAck(ack: Long, rttMs: Long) {
        val m = store.messageByAck(GSecCoreClient.ackHex(ack)) ?: return
        if (m.state == LoRaMessageState.Delivered) return
        store.updateMessage(m.copy(state = LoRaMessageState.Delivered, rttMs = rttMs, dueMs = null))
        log("delivered after attempt ${m.attempt} rtt=$rttMs ms")
        kick()
    }

    // endregion

    // region groups

    /** Slot of [secret] on the board (written to the first free slot when missing). Null = no free slot / error. */
    private suspend fun ensureSlot(radio: LoRaRadio, key: String, secret: String, name: String): Int? {
        val slots = store.boardSlots(key)
        slots.firstOrNull { it.secretHex == secret }?.let { return it.slot }
        val max = store.board(key)?.maxChannels?.takeIf { it > 0 } ?: 8
        val used = slots.map { it.slot }.toSet()
        val free = (0 until max).firstOrNull { it !in used } ?: return null
        if (!radio.setChannel(free, Utf8.truncate(name, GSecCoreProtocol.MAX_NAME_BYTES), Hex.decode(secret)).isOk) return null
        store.replaceBoardSlots(key, slots + BoardSlotRow(key, free, secret))
        return free
    }

    /** §6: private (random 16 B) or a QR group. D178: Public and #hashtag groups are refused. */
    suspend fun addGroup(name: String, kind: LoRaGroupKind, secretHex: String? = null): GroupResult = ops.withLock {
        if (kind != LoRaGroupKind.Private) return@withLock GroupResult.PublicNotAllowed
        if (secretHex != null && GsecChannels.isPublic(name, secretHex)) return@withLock GroupResult.PublicNotAllowed
        val groupName = Utf8.truncate(name.trim(), GSecCoreProtocol.MAX_NAME_BYTES).ifBlank { return@withLock GroupResult.Invalid }
        val secret = secretHex?.lowercase() ?: Hex.encode(ByteArray(GSecCoreProtocol.CHANNEL_SECRET_SIZE).also { SecureRandom().nextBytes(it) })
        val radio = radio
        val key = boardKey
        if (radio != null && key != null && _status.value.ready) {
            if (ensureSlot(radio, key, secret, groupName) == null) {
                return@withLock GroupResult.NoFreeSlot(store.board(key)?.maxChannels ?: 0)
            }
        }
        val existing = store.groups().firstOrNull { it.secretHex == secret }
        store.transaction {
            store.upsertGroup(existing ?: GroupRow(secret, groupName, kind, createdMs = now()))
            setStringList(MetaKeys.REMOVED_GROUPS, removedGroups() - secret)
            dropPendingGroupRemoval(secret)
        }
        GroupResult.Added(secret)
    }

    /**
     * §6: SET_CHANNEL slot "" 0×16; the grp row and messages stay. §18 D2: the removal is pending until the slot is
     * emptied — now when a board is ready, otherwise on the next ready board.
     */
    suspend fun removeGroup(secretHex: String) = ops.withLock {
        store.transaction {
            setStringList(MetaKeys.REMOVED_GROUPS, removedGroups() + secretHex)
            setStringList(MetaKeys.PENDING_GROUP_REMOVALS, pendingGroupRemovals() + secretHex)
        }
        val radio = radio
        val key = boardKey
        if (radio != null && key != null && _status.value.ready) applyPendingGroupRemovals(radio, key)
    }

    // endregion

    // region contacts

    /** Hand / QR / gsec: type 1 is saved, pinned and written to the board; others only go to "Network". */
    suspend fun addContact(publicKeyHex: String, name: String, type: Int = LoRaNodeType.Chat.value): AddContactResult = ops.withLock {
        val pk = publicKeyHex.lowercase()
        if (!Hex.isLowerHex(pk, 64)) return@withLock AddContactResult.Invalid
        if (pk == boardKey) return@withLock AddContactResult.Invalid
        val existing = store.contact(pk)
        val base = existing ?: ContactRow(publicKey = pk, type = type, name = Utf8.truncate(name.trim(), GSecCoreProtocol.MAX_NAME_BYTES), createdMs = now())
        if (type != LoRaNodeType.Chat.value) {
            store.upsertContact(base.copy(type = type))
            return@withLock AddContactResult.IsInfrastructure
        }
        store.transaction {
            store.upsertContact(base.copy(isSaved = true, name = base.name.ifBlank { Utf8.truncate(name.trim(), GSecCoreProtocol.MAX_NAME_BYTES) }))
            pin(pk)
            setStringList(MetaKeys.PENDING_REMOVALS, stringList(MetaKeys.PENDING_REMOVALS) - pk)
        }
        val radio = radio
        val key = boardKey
        if (radio != null && key != null && _status.value.ready) {
            if (ensureOnBoard(radio, key, pk) == CmdResult.Err(ErrCode.TABLE_FULL)) return@withLock AddContactResult.BoardFull
        }
        AddContactResult.Added
    }

    /** "Save" of someone heard nearby. */
    suspend fun saveHeard(publicKeyHex: String): AddContactResult {
        val c = store.contact(publicKeyHex) ?: return AddContactResult.Invalid
        return addContact(c.publicKey, c.name, c.type)
    }

    /** §4.3 "Remove LoRa contact": REMOVE_CONTACT + is_saved = 0; the conversation stays. */
    suspend fun removeContact(publicKeyHex: String) = ops.withLock {
        val c = store.contact(publicKeyHex) ?: return@withLock
        unpin(c.publicKey)
        store.upsertContact(c.copy(isSaved = false))
        removeFromBoard(listOf(c.publicKey))
    }

    private suspend fun removeFromBoard(keys: List<String>) {
        val radio = radio
        val key = boardKey
        if (radio == null || key == null || !_status.value.ready) {
            setStringList(MetaKeys.PENDING_REMOVALS, stringList(MetaKeys.PENDING_REMOVALS) + keys)
            return
        }
        keys.forEach { pk ->
            if (store.boardContacts(key).any { it.publicKey == pk } && radio.removeContact(Hex.decode(pk)).isOk) {
                store.deleteBoardContact(key, pk)
                _status.update { it.copy(boardFull = false) }
            }
        }
    }

    fun rename(publicKeyHex: String, alias: String?) {
        store.contact(publicKeyHex)?.let { store.upsertContact(it.copy(alias = alias?.trim()?.takeIf { a -> a.isNotEmpty() })) }
    }

    /** §4.3 cleanup proposal: type 1, not heard for 30 days, no conversation, on the current board. */
    fun cleanupCandidates(): List<ContactRow> {
        val key = boardKey ?: store.meta(MetaKeys.LAST_BOARD_KEY) ?: return emptyList()
        val onBoard = store.boardContacts(key).map { it.publicKey }.toSet()
        val withConversation = store.conversations().mapNotNull { ConversationId.contactKey(it.id) }.toSet()
        val nowMs = now()
        return store.contacts().filter {
            it.type == LoRaNodeType.Chat.value && it.publicKey in onBoard && it.publicKey !in withConversation &&
                (it.heardAtMs == null || nowMs - it.heardAtMs > LoRaTime.THIRTY_DAYS_MS)
        }
    }

    suspend fun cleanup(): Int = ops.withLock {
        val candidates = cleanupCandidates()
        candidates.forEach { store.upsertContact(it.copy(isSaved = false)) }
        candidates.forEach { unpin(it.publicKey) }
        removeFromBoard(candidates.map { it.publicKey })
        candidates.size
    }

    /** Opens (creates) the conversation with a contact: "Message via LoRa". */
    suspend fun openContactConversation(publicKeyHex: String): String = ops.withLock {
        val id = ConversationId.contact(publicKeyHex)
        if (store.conversation(id) == null) store.upsertConversation(ConversationRow(id, lastMessageMs = 0, lastReadMs = now()))
        store.contact(publicKeyHex)?.let { if (!it.isSaved) store.upsertContact(it.copy(isSaved = true)) }
        val radio = radio
        val key = boardKey
        if (radio != null && key != null && _status.value.ready) ensureOnBoard(radio, key, publicKeyHex)
        id
    }

    fun markRead(conversationId: String) {
        val c = store.conversation(conversationId) ?: return
        if (c.unread != 0 || c.lastReadMs < c.lastMessageMs) store.upsertConversation(c.copy(unread = 0, lastReadMs = now()))
    }

    fun deleteConversation(conversationId: String) {
        store.deleteConversation(conversationId)
    }

    /** §4.4 "Find the route again" (F9: the found route is written back by us). */
    suspend fun rediscoverPath(publicKeyHex: String): PathResult {
        val radio = radio ?: return PathResult.NotConnected
        val key = boardKey ?: return PathResult.NotConnected
        val pkBytes = Hex.decode(publicKeyHex)
        val waiter = CompletableDeferred<Frame.PathDiscoveryResponse>()
        val sent = ops.withLock {
            ensureOnBoard(radio, key, publicKeyHex)
            radio.resetPath(pkBytes)
            pathWaiter = publicKeyHex to waiter
            radio.sendPathDiscovery(pkBytes)
        }
        if (sent !is SendResult.Sent) {
            pathWaiter = null
            return PathResult.NotFound
        }
        val waitMs = maxOf(sent.estTimeoutMs * 1000 / 800, 10_000L)
        val response = withTimeoutOrNull(waitMs) { waiter.await() }
        pathWaiter = null
        if (response == null) {
            ops.withLock { radio.getContactByKey(pkBytes)?.let { applyBoardRecord(key, it, null, now(), heardFromLastmod = false) } }
            return PathResult.NotFound
        }
        return ops.withLock {
            val record = radio.getContactByKey(pkBytes)
            if (record != null) {
                val r = radio.addUpdateContact(Commands.updateContact(record, outPathLen = response.outPathLen, outPath = response.outPath))
                if (r.isOk) {
                    applyBoardRecord(key, record.copy(outPathLen = response.outPathLen, outPath = response.outPath), null, now(), heardFromLastmod = false)
                }
            }
            store.contact(publicKeyHex)?.let { store.upsertContact(it.copy(heardAtMs = now())) }
            PathResult.Found(LoRaRoute.of(response.outPathLen))
        }
    }

    /** §8 point 2 result (the Matrix checks are done by the caller). */
    suspend fun acceptCard(publicKeyHex: String, name: String, gsecUserId: String, roomId: String, originServerTs: Long): Boolean = ops.withLock {
        val pk = publicKeyHex.lowercase()
        if (!Hex.isLowerHex(pk, 64) || pk == boardKey) return@withLock false
        val existing = store.contact(pk)
        if (existing?.gsecCardTs != null && originServerTs <= existing.gsecCardTs) return@withLock false
        val base = existing ?: ContactRow(publicKey = pk, type = LoRaNodeType.Chat.value, name = Utf8.truncate(name, GSecCoreProtocol.MAX_NAME_BYTES), createdMs = now())
        store.transaction {
            store.upsertContact(
                base.copy(
                    isSaved = true,
                    name = base.name.ifBlank { name },
                    gsecUserId = gsecUserId,
                    gsecRoomId = roomId,
                    gsecCardTs = originServerTs,
                )
            )
            pin(pk)
        }
        val radio = radio
        val key = boardKey
        if (radio != null && key != null && _status.value.ready) ensureOnBoard(radio, key, pk)
        true
    }

    fun cardsSent(): Map<String, String> = store.meta(MetaKeys.CARDS_SENT)?.let { s ->
        runCatching { json.parseToJsonElement(s).jsonObject.mapValues { it.value.jsonPrimitive.content } }.getOrNull()
    }.orEmpty()

    fun markCardSent(roomId: String, pubkeyHex: String) {
        val m = cardsSent() + (roomId to pubkeyHex)
        store.setMeta(MetaKeys.CARDS_SENT, buildJsonObject { m.forEach { (k, v) -> put(k, JsonPrimitive(v)) } }.toString())
    }

    // endregion

    // region self advert / device

    /** §7 manual: flood, at most once per 5 min. */
    suspend fun advertManually(): AdvertResult {
        val radio = radio ?: return AdvertResult.NotConnected
        if (!_status.value.ready) return AdvertResult.NotConnected
        if (now() - lastManualAdvertMs < MANUAL_ADVERT_MS) return AdvertResult.TooSoon
        val r = ops.withLock { radio.sendSelfAdvert(flood = true) }
        if (!r.isOk) return AdvertResult.Failed
        lastManualAdvertMs = now()
        store.setMeta(MetaKeys.LAST_SELF_ADVERT_MS, now().toString())
        return AdvertResult.Sent
    }

    /** SET_ADVERT_NAME, then `07` to the neighbourhood (§7). */
    suspend fun setNodeName(name: String): Boolean {
        val radio = radio ?: return false
        val n = Utf8.truncate(name.trim(), GSecCoreProtocol.MAX_NAME_BYTES).ifBlank { return false }
        return ops.withLock {
            if (!radio.setAdvertName(n).isOk) return@withLock false
            _status.update { s -> s.copy(selfInfo = s.selfInfo?.copy(name = n)) }
            boardKey?.let { k -> store.board(k)?.let { store.upsertBoard(it.copy(name = n)) } }
            if (radio.sendSelfAdvert(flood = false).isOk) store.setMeta(MetaKeys.LAST_SELF_ADVERT_MS, now().toString())
            true
        }
    }

    /** A signed advert from a `meshcore://<hex>` QR (§5). */
    suspend fun importAdvert(raw: ByteArray): Boolean {
        val radio = radio ?: return false
        return ops.withLock { radio.importContact(raw).isOk }
    }

    suspend fun refreshBattery() {
        val radio = radio ?: return
        ops.withLock { radio.getBatteryMilliVolts() }?.let { mv -> _status.update { it.copy(batteryMilliVolts = mv) } }
    }

    // endregion

    companion object {
        const val ADVERT_WINDOW_MS = 30_000L
        const val MANUAL_ADVERT_MS = 5 * 60_000L
        const val BUSY_RETRY_MS = 2_000L
        const val IDLE_MS = 30_000L
        const val MIN_WAIT_MS = 50L
        private const val MAX_DRAIN = 500
    }
}
