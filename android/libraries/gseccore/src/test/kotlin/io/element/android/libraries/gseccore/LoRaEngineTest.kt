/*
 * GSEC (LORA-PHASE2): the engine against a fake board — connect sequence order (§1.4), board settings (F2),
 * heard rules (§4.2), send state machine (§3.2), dedup (§3.4), prefix conversations (§2.2), groups (§3.3, §6),
 * self advert (§7), cards (§8), cleanup (§4.3).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import com.google.common.truth.Truth.assertThat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Test

private const val NOW_S = 1_800_000_000L

class FakeBoard(var nowS: Long = NOW_S) : LoRaRadio {
    val log = mutableListOf<String>()
    val selfKey = ByteArray(32) { 0x11 }
    var manualAdd = 0
    var autoadd = 0
    val contacts = LinkedHashMap<String, RadioContact>()
    val slots = arrayOfNulls<ChannelSlot>(8)
    val queue = ArrayDeque<Frame>()
    var sendResults = ArrayDeque<SendResult>()
    var ackCounter = 0x1000L
    var addResult: CmdResult = CmdResult.Ok
    var setChannelResult: CmdResult = CmdResult.Ok
    val _pushes = MutableSharedFlow<Frame>(extraBufferCapacity = 64)
    override val pushes: SharedFlow<Frame> = _pushes

    init {
        slots[0] = ChannelSlot(0, "Public", GsecChannels.publicSecret)
    }

    override suspend fun appStart(): SelfInfo {
        log += "APP_START"
        return SelfInfo(1, 22, 30, selfKey, SlovakPreset.params, "Geo", manualAdd)
    }

    override suspend fun deviceQuery(): DeviceInfo {
        log += "DEVICE_QUERY"
        return DeviceInfo(14, 160, 8, "", "Heltec", "v1.19.0")
    }

    override suspend fun setRadioParams(params: RadioParams): CmdResult = CmdResult.Ok.also { log += "SET_RADIO_PARAMS" }

    override suspend fun setOtherParamsManualAdd(): CmdResult = CmdResult.Ok.also {
        log += "SET_OTHER_PARAMS"
        manualAdd = 1
    }

    override suspend fun getAutoaddConfig(): Int = autoadd.also { log += "GET_AUTOADD_CONFIG" }

    override suspend fun setAutoaddConfig(config: Int): CmdResult = CmdResult.Ok.also {
        log += "SET_AUTOADD_CONFIG $config"
        autoadd = config
    }

    override suspend fun getDeviceTime(): Long = nowS.also { log += "GET_DEVICE_TIME" }

    override suspend fun getContacts(since: Long): ContactsResult {
        log += "GET_CONTACTS $since"
        val list = contacts.values.filter { it.lastMod > since }
        return ContactsResult(contacts.size.toLong(), list, list.maxOfOrNull { it.lastMod } ?: 0)
    }

    override suspend fun getContactByKey(publicKey: ByteArray): RadioContact? = contacts[Hex.encode(publicKey)].also { log += "GET_CONTACT_BY_KEY" }

    override suspend fun setDeviceTime(epochSeconds: Long): CmdResult = CmdResult.Err(6).also { log += "SET_DEVICE_TIME" }

    override suspend fun getChannel(index: Int): ChannelSlot? {
        log += "GET_CHANNEL $index"
        if (index >= slots.size) return null
        return slots[index] ?: ChannelSlot(index, "", ByteArray(16))
    }

    override suspend fun getBatteryMilliVolts(): Int = 4000.also { log += "GET_BATT" }

    override suspend fun syncNextMessage(): Frame {
        log += "SYNC"
        return queue.removeFirstOrNull() ?: Frame.NoMoreMessages
    }

    override suspend fun sendText(pubKeyPrefix: ByteArray, text: String, radioTs: Long, attempt: Int): SendResult {
        log += "SEND_TXT attempt=$attempt ts=$radioTs"
        return sendResults.removeFirstOrNull() ?: SendResult.Sent(ackCounter++, 4_000, flood = attempt >= 2)
    }

    override suspend fun sendChannelText(slot: Int, text: String, radioTs: Long): CmdResult = CmdResult.Ok.also { log += "SEND_CHANNEL $slot" }

    override suspend fun addUpdateContact(frame: ByteArray): CmdResult {
        log += "ADD_UPDATE_CONTACT flags=${frame[34]} lastAdvert=${frame.copyOfRange(132, 136).sum()} size=${frame.size}"
        if (addResult != CmdResult.Ok) return addResult
        val pk = frame.copyOfRange(1, 33)
        val name = String(frame.copyOfRange(100, 132)).trimEnd('\u0000')
        contacts[Hex.encode(pk)] = RadioContact(pk, frame[33].toInt(), frame[34].toInt(), frame[35].toInt() and 0xFF, ByteArray(0), name, 0, 0, 0, nowS)
        return CmdResult.Ok
    }

    override suspend fun removeContact(publicKey: ByteArray): CmdResult = CmdResult.Ok.also {
        log += "REMOVE_CONTACT"
        contacts.remove(Hex.encode(publicKey))
    }

    override suspend fun resetPath(publicKey: ByteArray): CmdResult = CmdResult.Ok.also { log += "RESET_PATH" }

    override suspend fun setChannel(index: Int, name: String, secret: ByteArray): CmdResult {
        log += "SET_CHANNEL $index"
        if (setChannelResult != CmdResult.Ok) return setChannelResult
        slots[index] = ChannelSlot(index, name, secret)
        return CmdResult.Ok
    }

    override suspend fun sendSelfAdvert(flood: Boolean): CmdResult = CmdResult.Ok.also { log += "SELF_ADVERT flood=$flood" }

    override suspend fun setAdvertName(name: String): CmdResult = CmdResult.Ok.also { log += "SET_ADVERT_NAME" }

    override suspend fun importContact(rawAdvert: ByteArray): CmdResult = CmdResult.Ok.also { log += "IMPORT_CONTACT" }

    override suspend fun exportSelf(): ByteArray? = null

    override suspend fun sendPathDiscovery(publicKey: ByteArray): SendResult = SendResult.Sent(1, 4_000, true).also { log += "PATH_DISCOVERY" }
}

@OptIn(ExperimentalCoroutinesApi::class)
class LoRaEngineTest {
    private val jana = ByteArray(32) { 0xA0.toByte() }
    private val janaHex = Hex.encode(jana)

    private fun TestScope.engine(store: LoRaStore = InMemoryLoRaStore(), nowMs: () -> Long = { NOW_S * 1000 + testScheduler.currentTime }) =
        LoRaEngine(store, backgroundScope as CoroutineScope, clock = nowMs, sleep = {}, autoWorker = false)

    @Test
    fun `connect sequence follows spec 1_4 and configures the board`() = runTest {
        val e = engine()
        val board = FakeBoard()
        assertThat(e.attach(board)).isTrue()
        runCurrent()
        val order = board.log.filterNot { it.startsWith("GET_CHANNEL") }
        assertThat(order.take(10)).containsExactly(
            "APP_START", "DEVICE_QUERY", "SET_OTHER_PARAMS", "GET_AUTOADD_CONFIG", "SET_AUTOADD_CONFIG 3", "GET_DEVICE_TIME",
            "GET_CONTACTS 0", "SET_DEVICE_TIME", "GET_BATT", "SYNC",
        ).inOrder()
        assertThat(board.log.count { it.startsWith("GET_CHANNEL") }).isEqualTo(8)
        assertThat(board.log).contains("SELF_ADVERT flood=false")
        assertThat(e.status.value.ready).isTrue()
    }

    @Test
    fun `board already configured - no settings writes, no second advert within an hour`() = runTest {
        val store = InMemoryLoRaStore()
        store.setMeta(MetaKeys.LAST_SELF_ADVERT_MS, (NOW_S * 1000 - 10 * 60_000).toString())
        val e = engine(store)
        val board = FakeBoard().apply { manualAdd = 1; autoadd = 3 }
        e.attach(board)
        assertThat(board.log).doesNotContain("SET_OTHER_PARAMS")
        assertThat(board.log.none { it.startsWith("SET_AUTOADD") }).isTrue()
        assertThat(board.log.none { it.startsWith("SELF_ADVERT") }).isTrue()
    }

    @Test
    fun `heard time from lastmod uses the skew and never the future, own writes do not count`() = runTest {
        val store = InMemoryLoRaStore()
        val e = engine(store)
        val board = FakeBoard(nowS = NOW_S - 100) // board clock 100 s behind
        board.contacts[janaHex] = RadioContact(jana, 1, 0, 0xFF, ByteArray(0), "Jana", 5, 0, 0, NOW_S - 160)
        e.attach(board)
        val c = store.contact(janaHex)!!
        assertThat(c.isSaved).isTrue()
        assertThat(c.heardAtMs).isEqualTo((NOW_S - 60) * 1000)
        // reconnect with an unchanged lastmod: heard stays
        e.detach()
        e.attach(board)
        assertThat(store.contact(janaHex)!!.heardAtMs).isEqualTo((NOW_S - 60) * 1000)
        assertThat(board.log.last { it.startsWith("GET_CONTACTS") }).isEqualTo("GET_CONTACTS ${NOW_S - 160}")
    }

    @Test
    fun `direct message - 4 attempts, reset path before attempt 2, then unconfirmed`() = runTest {
        val store = InMemoryLoRaStore()
        var now = NOW_S * 1000
        val e = LoRaEngine(store, backgroundScope, clock = { now }, sleep = {}, autoWorker = false)
        val board = FakeBoard()
        e.attach(board)
        e.addContact(janaHex, "Jana")
        val id = e.sendText(ConversationId.contact(janaHex), "ahoj")!!
        e.step()
        var m = store.message(id)!!
        assertThat(m.state).isEqualTo(LoRaMessageState.AwaitingAck)
        assertThat(m.dueMs).isEqualTo(now + 5_000) // 4 000 × 1.2 → clamped to 5 s
        repeat(3) {
            now += 5_000
            e.step()
        }
        m = store.message(id)!!
        assertThat(m.attempt).isEqualTo(3)
        assertThat(m.ackCodes).hasSize(4)
        val sends = board.log.filter { it.startsWith("SEND_TXT") || it == "RESET_PATH" }
        assertThat(sends.map { it.substringBefore(" ts") }).containsExactly(
            "SEND_TXT attempt=0", "SEND_TXT attempt=1", "RESET_PATH", "SEND_TXT attempt=2", "SEND_TXT attempt=3",
        ).inOrder()
        // all attempts carry the same radio_ts
        assertThat(board.log.filter { it.startsWith("SEND_TXT") }.map { it.substringAfter("ts=") }.toSet()).hasSize(1)
        now += 5_000
        e.step()
        assertThat(store.message(id)!!.state).isEqualTo(LoRaMessageState.Unconfirmed)
        // a late ack of an earlier attempt still delivers
        board._pushes.emit(Frame.SendConfirmed(m.ackCodes.first().toLong(16), 3_500))
        runCurrent()
        assertThat(store.message(id)!!.state).isEqualTo(LoRaMessageState.Delivered)
        assertThat(store.message(id)!!.rttMs).isEqualTo(3_500)
    }

    @Test
    fun `contact not on the board is written as new favourite with last_advert 0, ERR 3 fails the message`() = runTest {
        val store = InMemoryLoRaStore()
        val e = engine(store)
        val board = FakeBoard()
        e.attach(board)
        board.addResult = CmdResult.Err(ErrCode.TABLE_FULL)
        e.addContact(janaHex, "Jana")
        assertThat(e.status.value.boardFull).isTrue()
        val id = e.sendText(ConversationId.contact(janaHex), "ahoj")!!
        e.step()
        assertThat(store.message(id)!!.state).isEqualTo(LoRaMessageState.Failed)
        board.addResult = CmdResult.Ok
        e.retry(id)
        e.step()
        assertThat(store.message(id)!!.state).isEqualTo(LoRaMessageState.AwaitingAck)
        assertThat(board.log).contains("ADD_UPDATE_CONTACT flags=1 lastAdvert=0 size=148")
        assertThat(e.status.value.boardFull).isFalse()
    }

    @Test
    fun `one direct message in flight at a time, restart puts sending back to queued`() = runTest {
        val store = InMemoryLoRaStore()
        val e = engine(store)
        val board = FakeBoard()
        e.attach(board)
        e.addContact(janaHex, "Jana")
        val a = e.sendText(ConversationId.contact(janaHex), "a")!!
        val b = e.sendText(ConversationId.contact(janaHex), "b")!!
        e.step()
        e.step()
        assertThat(store.message(a)!!.state).isEqualTo(LoRaMessageState.AwaitingAck)
        assertThat(store.message(b)!!.state).isEqualTo(LoRaMessageState.Queued)
        assertThat(store.message(b)!!.radioTs).isEqualTo(store.message(a)!!.radioTs + 1)
        store.updateMessage(store.message(b)!!.copy(state = LoRaMessageState.Sending))
        LoRaEngine(store, backgroundScope)
        assertThat(store.message(b)!!.state).isEqualTo(LoRaMessageState.Queued)
    }

    @Test
    fun `received messages - dedup, unknown sender goes to p prefix and moves when known`() = runTest {
        val store = InMemoryLoRaStore()
        val e = engine(store)
        val board = FakeBoard()
        val msg = Frame.ContactMessage(6f, jana.copyOf(6), 0xFF, 0, NOW_S - 30, "ahoj")
        board.queue += msg
        board.queue += msg // the second attempt of the sender
        e.attach(board)
        val p = ConversationId.prefix(janaHex.take(12))
        assertThat(store.messages(p)).hasSize(1)
        assertThat(store.messages(p).single().displayMs).isEqualTo((NOW_S - 30) * 1000)
        assertThat(store.conversation(p)!!.unread).isEqualTo(1)
        // the board adds Jana by itself and tells us the key (F3)
        board.contacts[janaHex] = RadioContact(jana, 1, 0, 0, ByteArray(0), "Jana", 1, 0, 0, NOW_S)
        board._pushes.emit(Frame.Advert(jana))
        runCurrent()
        assertThat(store.conversation(p)).isNull()
        assertThat(store.messages(ConversationId.contact(janaHex))).hasSize(1)
        assertThat(store.contact(janaHex)!!.heardAtMs).isNotNull()
    }

    @Test
    fun `group - create private writes a free slot, sends, receives with sender name`() = runTest {
        val store = InMemoryLoRaStore()
        val e = engine(store)
        val board = FakeBoard()
        e.attach(board)
        val r = e.addGroup("Tatry", LoRaGroupKind.Private) as GroupResult.Added
        assertThat(board.log).contains("SET_CHANNEL 1")
        val conv = ConversationId.group(r.secretHex)
        val id = e.sendText(conv, "ahoj")!!
        e.step()
        assertThat(store.message(id)!!.state).isEqualTo(LoRaMessageState.SentGroup)
        board.queue += Frame.ChannelMessage(2f, 1, 1, 0, NOW_S, "Jana: čau")
        e.drain()
        val got = store.messages(conv).last()
        assertThat(got.senderName).isEqualTo("Jana")
        assertThat(got.text).isEqualTo("čau")
        e.removeGroup(r.secretHex)
        assertThat(e.visibleGroups()).isEmpty()
        assertThat(board.slots[1]!!.isEmpty).isTrue()
    }

    @Test
    fun `D178 - Public and hashtag groups cannot be added, also not from a QR or link`() = runTest {
        val store = InMemoryLoRaStore()
        val e = engine(store)
        val board = FakeBoard()
        e.attach(board)
        val tatryHex = Hex.encode(GsecChannels.hashtagSecret("#tatry"))
        assertThat(e.addGroup("Public", LoRaGroupKind.Public)).isEqualTo(GroupResult.PublicNotAllowed)
        assertThat(e.addGroup("#tatry", LoRaGroupKind.Hashtag)).isEqualTo(GroupResult.PublicNotAllowed)
        listOf(
            LoRaQr.group("Public", GsecChannels.PUBLIC_SECRET_HEX),
            LoRaQr.group("Hocičo", GsecChannels.PUBLIC_SECRET_HEX),
            LoRaQr.group("#tatry", tatryHex),
            LoRaQr.group("tatry", tatryHex.uppercase()),
        ).forEach { link ->
            val qr = LoRaQr.parse(link) as LoRaQrPayload.Group
            assertThat(GsecChannels.isPublic(qr.name, qr.secretHex)).isTrue()
            assertThat(e.addGroup(qr.name, LoRaGroupKind.Private, qr.secretHex)).isEqualTo(GroupResult.PublicNotAllowed)
        }
        assertThat(board.log.filter { it.startsWith("SET_CHANNEL") }).isEmpty()
        assertThat(store.groups()).isEmpty()
        // a private group via QR still works
        val rodina = "07".repeat(16)
        assertThat(e.addGroup("Rodina", LoRaGroupKind.Private, rodina)).isEqualTo(GroupResult.Added(rodina))
    }

    @Test
    fun `D178 - Public and hashtag messages are drained but dropped, the queue goes on`() = runTest {
        val store = InMemoryLoRaStore()
        val e = engine(store)
        val tatry = GsecChannels.hashtagSecret("#tatry")
        val chopok = GsecChannels.hashtagSecret("#chopok")
        val board = FakeBoard().apply {
            slots[1] = ChannelSlot(1, "#tatry", tatry)
            slots[2] = ChannelSlot(2, "chopok", chopok) // a hashtag key under a name without '#'
        }
        // a Public row stored before D178 stays in the DB, hidden
        store.upsertGroup(GroupRow(GsecChannels.PUBLIC_SECRET_HEX, "Public", LoRaGroupKind.Public, publicAck = true, createdMs = 0))
        val incoming = mutableListOf<LoRaEngineEvent>()
        backgroundScope.launch { e.events.collect { incoming += it } }
        runCurrent()
        board.queue += Frame.ChannelMessage(2f, 0, 1, 0, NOW_S, "X: z Public")
        board.queue += Frame.ChannelMessage(2f, 1, 1, 0, NOW_S, "Y: z #tatry")
        board.queue += Frame.ContactMessage(6f, jana.copyOf(6), 0xFF, 0, NOW_S - 30, "ahoj")
        e.attach(board)
        runCurrent()
        assertThat(board.queue).isEmpty()
        assertThat(store.conversation(ConversationId.group(GsecChannels.PUBLIC_SECRET_HEX))).isNull()
        assertThat(store.messages(ConversationId.group(GsecChannels.PUBLIC_SECRET_HEX))).isEmpty()
        assertThat(store.conversation(ConversationId.group(Hex.encode(tatry)))).isNull()
        assertThat(store.messages(ConversationId.prefix(janaHex.take(12)))).hasSize(1)
        assertThat(incoming.filterIsInstance<LoRaEngineEvent.Incoming>().map { it.text }).containsExactly("ahoj")
        // the board keeps its Public / #hashtag slots, gsec neither shows nor takes them over
        assertThat(board.slots[0]!!.secret).isEqualTo(GsecChannels.publicSecret)
        assertThat(board.slots[1]!!.secret).isEqualTo(tatry)
        assertThat(board.slots[2]!!.secret).isEqualTo(chopok)
        assertThat(e.visibleGroups()).isEmpty()
        assertThat(store.groups().map { it.name }).containsExactly("Public")
        // nothing can be sent there either
        assertThat(e.sendText(ConversationId.group(GsecChannels.PUBLIC_SECRET_HEX), "ahoj")).isNull()
    }

    @Test
    fun `a group removed while disconnected does not come back (spec 18 D2)`() = runTest {
        val store = InMemoryLoRaStore()
        val secret = ByteArray(16) { 7 }
        val hex = Hex.encode(secret)
        val board = FakeBoard().apply { slots[2] = ChannelSlot(2, "Rodina", secret) }
        val e = engine(store)
        e.attach(board)
        assertThat(e.visibleGroups().map { it.name }).contains("Rodina")
        e.detach()
        e.removeGroup(hex)
        assertThat(e.visibleGroups().map { it.name }).doesNotContain("Rodina")
        assertThat(store.meta(MetaKeys.PENDING_GROUP_REMOVALS)).contains(hex)
        // the pending removal survives an app restart
        val e2 = engine(store)
        e2.attach(board)
        assertThat(board.slots[2]!!.isEmpty).isTrue()
        assertThat(e2.visibleGroups().map { it.name }).doesNotContain("Rodina")
        assertThat(store.meta(MetaKeys.PENDING_GROUP_REMOVALS)).isNull()
        e2.detach()
        e2.attach(board)
        assertThat(e2.visibleGroups().map { it.name }).doesNotContain("Rodina")
    }

    @Test
    fun `a removed group on another board is emptied there too, a failed SET_CHANNEL keeps the removal`() = runTest {
        val store = InMemoryLoRaStore()
        val secret = ByteArray(16) { 7 }
        val hex = Hex.encode(secret)
        val e = engine(store)
        val first = FakeBoard().apply { slots[2] = ChannelSlot(2, "Rodina", secret) }
        e.attach(first)
        e.detach()
        e.removeGroup(hex)
        val failing = FakeBoard().apply {
            slots[3] = ChannelSlot(3, "Rodina", secret)
            setChannelResult = CmdResult.Err(1)
        }
        e.attach(failing)
        assertThat(store.meta(MetaKeys.PENDING_GROUP_REMOVALS)).contains(hex)
        assertThat(e.visibleGroups().map { it.name }).doesNotContain("Rodina")
        e.detach()
        e.attach(first)
        assertThat(first.slots[2]!!.isEmpty).isTrue()
        assertThat(store.meta(MetaKeys.PENDING_GROUP_REMOVALS)).isNull()
    }

    @Test
    fun `adding a removed group again cancels the pending removal (spec 18 D2)`() = runTest {
        val store = InMemoryLoRaStore()
        val secret = ByteArray(16) { 7 }
        val hex = Hex.encode(secret)
        val board = FakeBoard().apply { slots[2] = ChannelSlot(2, "Rodina", secret) }
        val e = engine(store)
        e.attach(board)
        e.detach()
        e.removeGroup(hex)
        assertThat(e.addGroup("Rodina", LoRaGroupKind.Private, hex)).isEqualTo(GroupResult.Added(hex))
        assertThat(store.meta(MetaKeys.PENDING_GROUP_REMOVALS)).isNull()
        e.attach(board)
        assertThat(board.slots[2]!!.name).isEqualTo("Rodina")
        assertThat(e.visibleGroups().map { it.name }).contains("Rodina")
    }

    @Test
    fun `manual advert is flood and limited to once per 5 minutes`() = runTest {
        var now = NOW_S * 1000
        val e = LoRaEngine(InMemoryLoRaStore(), backgroundScope, clock = { now }, sleep = {}, autoWorker = false)
        val board = FakeBoard()
        e.attach(board)
        assertThat(e.advertManually()).isEqualTo(AdvertResult.Sent)
        assertThat(board.log).contains("SELF_ADVERT flood=true")
        now += 60_000
        assertThat(e.advertManually()).isEqualTo(AdvertResult.TooSoon)
        now += 5 * 60_000
        assertThat(e.advertManually()).isEqualTo(AdvertResult.Sent)
    }

    @Test
    fun `cards - newer wins, contact is saved and pinned`() = runTest {
        val store = InMemoryLoRaStore()
        val e = engine(store)
        assertThat(e.acceptCard(janaHex, "Jana", "@jana:geopot.eu", "!dm", 100)).isTrue()
        assertThat(e.acceptCard(janaHex, "Jana", "@jana:geopot.eu", "!dm", 100)).isFalse()
        assertThat(e.acceptCard(janaHex, "Jana", "@jana:geopot.eu", "!dm2", 200)).isTrue()
        val c = store.contact(janaHex)!!
        assertThat(c.isSaved).isTrue()
        assertThat(c.gsecRoomId).isEqualTo("!dm2")
        // written to the board as a favourite on the next connection
        val board = FakeBoard()
        e.attach(board)
        assertThat(board.contacts[janaHex]!!.flags).isEqualTo(1)
    }

    @Test
    fun `cleanup proposes contacts not heard for 30 days without conversation`() = runTest {
        val store = InMemoryLoRaStore()
        val e = engine(store)
        val board = FakeBoard()
        board.contacts[janaHex] = RadioContact(jana, 1, 0, 0xFF, ByteArray(0), "Jana", 0, 0, 0, 1)
        e.attach(board)
        assertThat(e.cleanupCandidates().map { it.publicKey }).containsExactly(janaHex)
        assertThat(e.cleanup()).isEqualTo(1)
        assertThat(store.contact(janaHex)!!.isSaved).isFalse()
        assertThat(board.contacts).isEmpty()
    }

    @Test
    fun `advert hops from 0x88 keep the smallest in 30 s`() = runTest {
        val store = InMemoryLoRaStore()
        val e = engine(store)
        val board = FakeBoard()
        board.contacts[janaHex] = RadioContact(jana, 2, 0, 0xFF, ByteArray(0), "Rep", 0, 0, 0, 1)
        e.attach(board)
        fun advert(hops: Int) = byteArrayOf((4 shl 2 or 1).toByte(), hops.toByte()) + ByteArray(hops) + jana + ByteArray(10)
        board._pushes.emit(Frame.LogRxData(3f, -90, advert(2)))
        board._pushes.emit(Frame.LogRxData(7f, -80, advert(0)))
        board._pushes.emit(Frame.LogRxData(1f, -99, advert(3)))
        runCurrent()
        val c = store.contact(janaHex)!!
        assertThat(c.advertHops).isEqualTo(0)
        assertThat(c.advertSnr).isEqualTo(7.0)
    }
}
