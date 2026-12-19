/*
 * GSEC (LORA-PHASE2): the companion command layer (spec §1) — one request in flight at a time (callers suspend on a
 * mutex), 5 s timeout per response frame, pushes (codes ≥ 0x80) go out on [pushes] whenever they arrive.
 * Transport-agnostic: the app gives it a `write` (one BLE write = one frame) and feeds every notification to [onFrame].
 * The connect sequence and all state live in [LoRaEngine]; this class only speaks the protocol.
 *
 * Log lines never contain message text, keys, channel secrets or the PIN (only lengths / 4-byte key prefixes).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.withTimeoutOrNull

/** Answer of a command that is acknowledged with OK / ERR. */
sealed interface CmdResult {
    data object Ok : CmdResult

    data class Err(val code: Int) : CmdResult

    /** No answer within the timeout, or the write failed (link lost). */
    data object NoResponse : CmdResult

    val isOk: Boolean get() = this == Ok
}

/** Answer of SEND_TXT_MSG / SEND_PATH_DISCOVERY_REQ. */
sealed interface SendResult {
    data class Sent(val expectedAck: Long, val estTimeoutMs: Long, val flood: Boolean) : SendResult

    data class Err(val code: Int) : SendResult

    data object NoResponse : SendResult
}

data class ContactsResult(val count: Long, val contacts: List<RadioContact>, val mostRecentLastMod: Long)

/** What [LoRaEngine] needs from a radio: one function per companion command (spec §1.1). */
interface LoRaRadio {
    /** Push frames (≥ 0x80) as they arrive. */
    val pushes: SharedFlow<Frame>

    suspend fun appStart(): SelfInfo?

    suspend fun deviceQuery(): DeviceInfo?

    suspend fun setRadioParams(params: RadioParams): CmdResult

    suspend fun setOtherParamsManualAdd(): CmdResult

    suspend fun getAutoaddConfig(): Int?

    suspend fun setAutoaddConfig(config: Int): CmdResult

    suspend fun getDeviceTime(): Long?

    suspend fun getContacts(since: Long): ContactsResult?

    suspend fun getContactByKey(publicKey: ByteArray): RadioContact?

    suspend fun setDeviceTime(epochSeconds: Long): CmdResult

    suspend fun getChannel(index: Int): ChannelSlot?

    suspend fun getBatteryMilliVolts(): Int?

    /** One SYNC_NEXT_MESSAGE: a ContactMessage / ChannelMessage, [Frame.NoMoreMessages], or null on no answer. */
    suspend fun syncNextMessage(): Frame?

    suspend fun sendText(pubKeyPrefix: ByteArray, text: String, radioTs: Long, attempt: Int): SendResult

    suspend fun sendChannelText(slot: Int, text: String, radioTs: Long): CmdResult

    suspend fun addUpdateContact(frame: ByteArray): CmdResult

    suspend fun removeContact(publicKey: ByteArray): CmdResult

    suspend fun resetPath(publicKey: ByteArray): CmdResult

    suspend fun setChannel(index: Int, name: String, secret: ByteArray): CmdResult

    suspend fun sendSelfAdvert(flood: Boolean): CmdResult

    suspend fun setAdvertName(name: String): CmdResult

    suspend fun importContact(rawAdvert: ByteArray): CmdResult

    suspend fun exportSelf(): ByteArray?

    suspend fun sendPathDiscovery(publicKey: ByteArray): SendResult
}

class GSecCoreClient(
    private val write: suspend (ByteArray) -> Boolean,
    private val responseTimeoutMs: Long = GSecCoreProtocol.RESPONSE_TIMEOUT_MS,
    private val log: (String) -> Unit = {},
) : LoRaRadio {
    private sealed interface Step<out T> {
        data class Done<T>(val value: T) : Step<T>

        data object Continue : Step<Nothing>
    }

    private val queue = Mutex()
    private val responses = Channel<Frame>(Channel.UNLIMITED)
    private val _pushes = MutableSharedFlow<Frame>(extraBufferCapacity = 256)
    override val pushes: SharedFlow<Frame> = _pushes.asSharedFlow()

    /** Every frame the radio notifies. */
    fun onFrame(bytes: ByteArray) {
        val frame = FrameDecoder.decode(bytes)
        if (frame.isPush) _pushes.tryEmit(frame) else responses.trySend(frame)
    }

    /** Link lost: drop answers that will never be matched. */
    fun reset() {
        while (responses.tryReceive().isSuccess) Unit
    }

    private suspend fun <T> exchange(name: String, command: ByteArray, step: (Frame) -> Step<T>): T? {
        queue.lock()
        try {
            // answers of an earlier request that timed out must not be taken for this one
            while (responses.tryReceive().isSuccess) Unit
            if (!write(command)) {
                log("$name: write failed")
                return null
            }
            while (true) {
                val frame = withTimeoutOrNull(responseTimeoutMs) { responses.receive() }
                if (frame == null) {
                    log("$name: no response within $responseTimeoutMs ms")
                    return null
                }
                when (val s = step(frame)) {
                    is Step.Done -> return s.value
                    Step.Continue -> Unit
                }
            }
        } finally {
            queue.unlock()
        }
    }

    private suspend fun okOrErr(name: String, command: ByteArray): CmdResult = exchange(name, command) { f ->
        when (f) {
            Frame.Ok -> Step.Done<CmdResult>(CmdResult.Ok)
            is Frame.Err -> {
                log("$name: ERR ${f.code}")
                Step.Done(CmdResult.Err(f.code))
            }
            Frame.Disabled -> Step.Done(CmdResult.Err(-1))
            else -> Step.Continue
        }
    } ?: CmdResult.NoResponse

    private suspend inline fun <reified F : Frame, T> single(name: String, command: ByteArray, crossinline map: (F) -> T): T? =
        exchange(name, command) { f ->
            when (f) {
                is F -> Step.Done(map(f))
                is Frame.Err, Frame.Disabled -> Step.Done(null)
                else -> Step.Continue
            }
        }

    override suspend fun appStart(): SelfInfo? = single<Frame.SelfInfoFrame, SelfInfo>("APP_START", Commands.appStart()) { it.info }?.also {
        log("SELF_INFO: pubkey=${it.publicKeyHex.take(8)}… nameLen=${it.name.length} freq=${it.radio.freqKhz} manualAdd=${it.manualAddContacts}")
    }

    override suspend fun deviceQuery(): DeviceInfo? = single<Frame.DeviceInfoFrame, DeviceInfo>("DEVICE_QUERY", Commands.deviceQuery()) { it.info }?.also {
        log("DEVICE_INFO: firmware=${it.firmwareVersion} ver=${it.firmwareVerCode} channels=${it.maxChannels}")
    }

    override suspend fun setRadioParams(params: RadioParams): CmdResult = okOrErr("SET_RADIO_PARAMS", Commands.setRadioParams(params))

    override suspend fun setOtherParamsManualAdd(): CmdResult = okOrErr("SET_OTHER_PARAMS", Commands.setOtherParamsManualAdd())

    override suspend fun getAutoaddConfig(): Int? = single<Frame.AutoaddConfig, Int>("GET_AUTOADD_CONFIG", Commands.getAutoaddConfig()) { it.config }

    override suspend fun setAutoaddConfig(config: Int): CmdResult = okOrErr("SET_AUTOADD_CONFIG", Commands.setAutoaddConfig(config))

    override suspend fun getDeviceTime(): Long? = single<Frame.CurrTime, Long>("GET_DEVICE_TIME", Commands.getDeviceTime()) { it.epochSeconds }

    override suspend fun getContacts(since: Long): ContactsResult? {
        var count = 0L
        val collected = mutableListOf<RadioContact>()
        return exchange("GET_CONTACTS", Commands.getContacts(since)) { f ->
            when (f) {
                is Frame.ContactsStart -> {
                    count = f.count
                    Step.Continue
                }
                is Frame.Contact -> {
                    collected += f.contact
                    Step.Continue
                }
                is Frame.EndOfContacts -> Step.Done(ContactsResult(count, collected.toList(), f.mostRecentLastMod))
                is Frame.Err -> Step.Done(null)
                else -> Step.Continue
            }
        }?.also { log("contacts: since=${since > 0} total=${it.count} records=${it.contacts.size}") }
    }

    override suspend fun getContactByKey(publicKey: ByteArray): RadioContact? =
        single<Frame.Contact, RadioContact>("GET_CONTACT_BY_KEY", Commands.getContactByKey(publicKey)) { it.contact }

    override suspend fun setDeviceTime(epochSeconds: Long): CmdResult = okOrErr("SET_DEVICE_TIME", Commands.setDeviceTime(epochSeconds))

    override suspend fun getChannel(index: Int): ChannelSlot? = single<Frame.ChannelInfo, ChannelSlot>("GET_CHANNEL", Commands.getChannel(index)) { it.slot }

    override suspend fun getBatteryMilliVolts(): Int? =
        single<Frame.BattAndStorage, Int>("GET_BATT_AND_STORAGE", Commands.getBattAndStorage()) { it.milliVolts }

    override suspend fun syncNextMessage(): Frame? = exchange("SYNC_NEXT_MESSAGE", Commands.syncNextMessage()) { f ->
        when (f) {
            is Frame.ContactMessage, is Frame.ChannelMessage, Frame.NoMoreMessages -> Step.Done(f)
            is Frame.Err -> Step.Done(Frame.NoMoreMessages)
            // e.g. raw / binary data: skip it, the caller keeps draining
            is Frame.OtherResponse -> Step.Done(f)
            else -> Step.Continue
        }
    }

    private suspend fun sent(name: String, command: ByteArray): SendResult = exchange(name, command) { f ->
        when (f) {
            is Frame.Sent -> Step.Done<SendResult>(SendResult.Sent(f.expectedAck, f.estTimeoutMs, f.flood))
            is Frame.Err -> Step.Done(SendResult.Err(f.code))
            else -> Step.Continue
        }
    } ?: SendResult.NoResponse

    override suspend fun sendText(pubKeyPrefix: ByteArray, text: String, radioTs: Long, attempt: Int): SendResult {
        val r = sent("SEND_TXT_MSG", Commands.sendTxtMsg(radioTs, pubKeyPrefix, text, attempt))
        log("SEND_TXT_MSG: to=${Hex.encode(pubKeyPrefix.copyOf(4))}… attempt=$attempt bytes=${Utf8.byteLength(text)} → ${describe(r)}")
        return r
    }

    override suspend fun sendChannelText(slot: Int, text: String, radioTs: Long): CmdResult =
        okOrErr("SEND_CHANNEL_TXT_MSG", Commands.sendChannelTxtMsg(slot, radioTs, text))

    override suspend fun addUpdateContact(frame: ByteArray): CmdResult = okOrErr("ADD_UPDATE_CONTACT", frame)

    override suspend fun removeContact(publicKey: ByteArray): CmdResult = okOrErr("REMOVE_CONTACT", Commands.removeContact(publicKey))

    override suspend fun resetPath(publicKey: ByteArray): CmdResult = okOrErr("RESET_PATH", Commands.resetPath(publicKey))

    override suspend fun setChannel(index: Int, name: String, secret: ByteArray): CmdResult =
        okOrErr("SET_CHANNEL", Commands.setChannel(index, name, secret))

    override suspend fun sendSelfAdvert(flood: Boolean): CmdResult = okOrErr("SEND_SELF_ADVERT", Commands.sendSelfAdvert(flood))

    override suspend fun setAdvertName(name: String): CmdResult = okOrErr("SET_ADVERT_NAME", Commands.setAdvertName(name))

    override suspend fun importContact(rawAdvert: ByteArray): CmdResult = okOrErr("IMPORT_CONTACT", Commands.importContact(rawAdvert))

    override suspend fun exportSelf(): ByteArray? = single<Frame.ExportContact, ByteArray>("EXPORT_CONTACT", Commands.exportContact()) { it.rawAdvert }

    override suspend fun sendPathDiscovery(publicKey: ByteArray): SendResult = sent("SEND_PATH_DISCOVERY_REQ", Commands.sendPathDiscovery(publicKey))

    companion object {
        fun ackHex(ack: Long): String = "%08x".format(ack and 0xFFFFFFFFL)

        private fun describe(r: SendResult): String = when (r) {
            is SendResult.Sent -> "SENT ack=${ackHex(r.expectedAck)} timeout=${r.estTimeoutMs} flood=${r.flood}"
            is SendResult.Err -> "ERR ${r.code}"
            SendResult.NoResponse -> "no response"
        }
    }
}
