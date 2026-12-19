/*
 * GSEC (LORA-CORE): companion protocol frames — commands the app writes and responses / pushes the radio notifies.
 * Every layout follows the handler in examples/companion_radio/MyMesh.cpp of the gSecCore firmware (handleCmdFrame,
 * writeContactRespFrame, queueMessage, onChannelMessageRecv, processAck, logRxRaw). Over BLE one write / notification
 * is exactly one frame.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

data class RadioParams(
    /** kHz (MyMesh: `_prefs.freq * 1000`, prefs in MHz). */
    val freqKhz: Long,
    /** Hz (MyMesh: `_prefs.bw * 1000`, prefs in kHz). */
    val bwHz: Long,
    val sf: Int,
    val cr: Int,
)

data class SelfInfo(
    val advType: Int,
    val txPowerDbm: Int,
    val maxTxPowerDbm: Int,
    val publicKey: ByteArray,
    val radio: RadioParams,
    val name: String,
    /** SELF_INFO[47]: 1 = the radio adds contacts only when told (spec §1.2, §1.4 step 5). */
    val manualAddContacts: Int = 0,
) {
    val publicKeyHex: String get() = Hex.encode(publicKey)

    override fun equals(other: Any?): Boolean = other is SelfInfo && other.advType == advType && other.txPowerDbm == txPowerDbm &&
        other.maxTxPowerDbm == maxTxPowerDbm && other.publicKey.contentEquals(publicKey) && other.radio == radio && other.name == name &&
        other.manualAddContacts == manualAddContacts

    override fun hashCode(): Int = publicKey.contentHashCode() * 31 + name.hashCode()
}

/** RESP_CODE_DEVICE_INFO without the BLE PIN (bytes 4…7 are skipped on purpose and never kept). */
data class DeviceInfo(
    val firmwareVerCode: Int,
    val maxContacts: Int,
    val maxChannels: Int,
    val buildDate: String,
    val manufacturer: String,
    val firmwareVersion: String,
)

/**
 * One contact record of the radio (CONTACT 3 / PUSH 0x8A, 148 bytes with the code; spec §1.2). [outPathLen] is raw:
 * 0xFF = unknown route, else bits 0–5 = hops, bits 6–7 = hash size − 1. [lastAdvert] is the OTHER radio's clock (never
 * shown, echoed back on update), [lastMod] our radio's clock.
 */
data class RadioContact(
    val publicKey: ByteArray,
    val type: Int,
    val flags: Int,
    val outPathLen: Int,
    val outPath: ByteArray = ByteArray(0),
    val name: String,
    val lastAdvert: Long,
    val lat: Int = 0,
    val lon: Int = 0,
    val lastMod: Long,
) {
    val publicKeyHex: String get() = Hex.encode(publicKey)
    val isFavourite: Boolean get() = flags and GSecCoreProtocol.FLAG_FAVOURITE != 0

    override fun equals(other: Any?): Boolean = other is RadioContact && other.publicKey.contentEquals(publicKey) && other.type == type &&
        other.flags == flags && other.outPathLen == outPathLen && other.outPath.contentEquals(outPath) && other.name == name &&
        other.lastAdvert == lastAdvert && other.lat == lat && other.lon == lon && other.lastMod == lastMod

    override fun hashCode(): Int = publicKey.contentHashCode()
}

data class ChannelSlot(
    val index: Int,
    val name: String,
    val secret: ByteArray,
) {
    val secretHex: String get() = Hex.encode(secret)
    val isEmpty: Boolean get() = name.isEmpty() && secret.all { it == 0.toByte() }

    override fun equals(other: Any?): Boolean = other is ChannelSlot && other.index == index && other.name == name && other.secret.contentEquals(secret)

    override fun hashCode(): Int = index * 31 + secret.contentHashCode()
}

/** Commands (app → radio). */
object Commands {
    /** `01` + 7 reserved bytes + app name (MyMesh: len ≥ 8, name from byte 8). */
    fun appStart(appName: String = GSecCoreProtocol.APP_NAME): ByteArray =
        FrameWriter(Cmd.APP_START).zeros(7).bytes(appName.toByteArray(Charsets.UTF_8)).build()

    fun deviceQuery(appTargetVer: Int = GSecCoreProtocol.APP_TARGET_VER): ByteArray = FrameWriter(Cmd.DEVICE_QUERY).u8(appTargetVer).build()

    fun setDeviceTime(epochSeconds: Long): ByteArray = FrameWriter(Cmd.SET_DEVICE_TIME).u32(epochSeconds).build()

    fun getBattAndStorage(): ByteArray = FrameWriter(Cmd.GET_BATT_AND_STORAGE).build()

    /** `04` or `04 since:u32` (the radio returns records with lastmod > since). */
    fun getContacts(since: Long = 0): ByteArray =
        if (since > 0) FrameWriter(Cmd.GET_CONTACTS).u32(since).build() else FrameWriter(Cmd.GET_CONTACTS).build()

    fun getContactByKey(publicKey: ByteArray): ByteArray = FrameWriter(Cmd.GET_CONTACT_BY_KEY).bytes(publicKey).build()

    fun getDeviceTime(): ByteArray = FrameWriter(Cmd.GET_DEVICE_TIME).build()

    /** `07` = zero-hop (nearby only), `07 01` = flood (spec §1.1, §7). */
    fun sendSelfAdvert(flood: Boolean): ByteArray =
        if (flood) FrameWriter(Cmd.SEND_SELF_ADVERT).u8(1).build() else FrameWriter(Cmd.SEND_SELF_ADVERT).build()

    /** `08 utf8[≤31]`. */
    fun setAdvertName(name: String): ByteArray =
        FrameWriter(Cmd.SET_ADVERT_NAME).bytes(Utf8.truncate(name, GSecCoreProtocol.MAX_NAME_BYTES).toByteArray(Charsets.UTF_8)).build()

    fun removeContact(publicKey: ByteArray): ByteArray = FrameWriter(Cmd.REMOVE_CONTACT).bytes(publicKey).build()

    fun resetPath(publicKey: ByteArray): ByteArray = FrameWriter(Cmd.RESET_PATH).bytes(publicKey).build()

    /** `11` = own signed advert, `11 pubkey` = the stored advert of a contact. */
    fun exportContact(publicKey: ByteArray? = null): ByteArray =
        FrameWriter(Cmd.EXPORT_CONTACT).apply { if (publicKey != null) bytes(publicKey) }.build()

    /** `12` + raw advert packet (processed like a received advert). */
    fun importContact(rawAdvert: ByteArray): ByteArray = FrameWriter(Cmd.IMPORT_CONTACT).bytes(rawAdvert).build()

    /** Exactly `26 01`: only manual_add_contacts = 1 (≥ 3 bytes would overwrite telemetry / location / multi-ack). */
    fun setOtherParamsManualAdd(): ByteArray = FrameWriter(Cmd.SET_OTHER_PARAMS).u8(1).build()

    /** `3A config` (no max_hops byte). */
    fun setAutoaddConfig(config: Int = GSecCoreProtocol.AUTOADD_CONFIG_GSEC): ByteArray = FrameWriter(Cmd.SET_AUTOADD_CONFIG).u8(config).build()

    fun getAutoaddConfig(): ByteArray = FrameWriter(Cmd.GET_AUTOADD_CONFIG).build()

    /** `34 00 pubkey[32]`. */
    fun sendPathDiscovery(publicKey: ByteArray): ByteArray = FrameWriter(Cmd.SEND_PATH_DISCOVERY_REQ).u8(0).bytes(publicKey).build()

    /** `2A 00 pubkey[32]`. */
    fun getAdvertPath(publicKey: ByteArray): ByteArray = FrameWriter(Cmd.GET_ADVERT_PATH).u8(0).bytes(publicKey).build()

    fun getChannel(index: Int): ByteArray = FrameWriter(Cmd.GET_CHANNEL).u8(index).build()

    /** `20 idx name[32] secret[16]` = 50 bytes (a 66-byte frame means a 256-bit key, which the firmware refuses). */
    fun setChannel(index: Int, name: String, secret: ByteArray): ByteArray {
        require(secret.size == GSecCoreProtocol.CHANNEL_SECRET_SIZE)
        return FrameWriter(Cmd.SET_CHANNEL).u8(index).fixedString(name, GSecCoreProtocol.NAME_FIELD_SIZE).bytes(secret).build()
    }

    /** Clears a slot: empty name + zero secret. */
    fun clearChannel(index: Int): ByteArray = setChannel(index, "", ByteArray(GSecCoreProtocol.CHANNEL_SECRET_SIZE))

    fun syncNextMessage(): ByteArray = FrameWriter(Cmd.SYNC_NEXT_MESSAGE).build()

    /** `02 txt_type attempt ts[4] pubkey_prefix[6] text` (MyMesh: len ≥ 14). */
    fun sendTxtMsg(epochSeconds: Long, pubKeyPrefix: ByteArray, text: String, attempt: Int = 0): ByteArray {
        require(pubKeyPrefix.size >= GSecCoreProtocol.PUB_KEY_PREFIX_SIZE)
        return FrameWriter(Cmd.SEND_TXT_MSG)
            .u8(GSecCoreProtocol.TXT_TYPE_PLAIN)
            .u8(attempt)
            .u32(epochSeconds)
            .bytes(pubKeyPrefix.copyOf(GSecCoreProtocol.PUB_KEY_PREFIX_SIZE))
            .bytes(text.toByteArray(Charsets.UTF_8))
            .build()
    }

    /** `03 txt_type channel_idx ts[4] text` (MyMesh: len ≥ 7). */
    fun sendChannelTxtMsg(channelIndex: Int, epochSeconds: Long, text: String): ByteArray =
        FrameWriter(Cmd.SEND_CHANNEL_TXT_MSG)
            .u8(GSecCoreProtocol.TXT_TYPE_PLAIN)
            .u8(channelIndex)
            .u32(epochSeconds)
            .bytes(text.toByteArray(Charsets.UTF_8))
            .build()

    /**
     * `09 pubkey[32] type flags out_path_len out_path[64] name[32] last_advert:u32` (136 bytes) + optionally
     * `lat:i32 lon:i32 lastmod:u32` (148 bytes). Without lastmod the radio sets lastmod = its clock, so updates of an
     * existing contact always echo lat / lon / lastmod of the last record (spec §4.2 rule 3).
     */
    fun addUpdateContact(
        publicKey: ByteArray,
        name: String,
        lastAdvert: Long,
        type: Int = GSecCoreProtocol.ADV_TYPE_CHAT,
        flags: Int = 0,
        outPathLen: Int = GSecCoreProtocol.OUT_PATH_UNKNOWN,
        outPath: ByteArray = ByteArray(0),
        latLonLastMod: Triple<Int, Int, Long>? = null,
    ): ByteArray {
        require(publicKey.size == GSecCoreProtocol.PUB_KEY_SIZE)
        val w = FrameWriter(Cmd.ADD_UPDATE_CONTACT)
            .bytes(publicKey)
            .u8(type)
            .u8(flags)
            .u8(outPathLen)
            .bytes(outPath.copyOf(GSecCoreProtocol.MAX_PATH_SIZE))
            .fixedString(name, GSecCoreProtocol.NAME_FIELD_SIZE)
            .u32(lastAdvert)
        if (latLonLastMod != null) {
            w.u32(latLonLastMod.first.toLong() and 0xFFFFFFFFL).u32(latLonLastMod.second.toLong() and 0xFFFFFFFFL).u32(latLonLastMod.third)
        }
        return w.build()
    }

    /** Echo of a radio record with changes (favourite flag, route): lastmod stays as the radio had it. */
    fun updateContact(c: RadioContact, flags: Int = c.flags, outPathLen: Int = c.outPathLen, outPath: ByteArray = c.outPath): ByteArray =
        addUpdateContact(c.publicKey, c.name, c.lastAdvert, c.type, flags, outPathLen, outPath, Triple(c.lat, c.lon, c.lastMod))

    /**
     * `0B freq[4] bw[4] sf cr` = 11 bytes: freq in kHz, bw in Hz (same units as SELF_INFO). The optional repeat byte
     * is left out (= client repeat off; the firmware allows repeat only on 433 / 869.495 / 918 MHz anyway).
     */
    fun setRadioParams(params: RadioParams): ByteArray =
        FrameWriter(Cmd.SET_RADIO_PARAMS).u32(params.freqKhz).u32(params.bwHz).u8(params.sf).u8(params.cr).build()
}

/** Everything the radio sends. Codes < 0x80 answer the request in flight, codes ≥ 0x80 are pushes. */
sealed interface Frame {
    data object Ok : Frame

    data class Err(val code: Int) : Frame

    data object Disabled : Frame

    data class SelfInfoFrame(val info: SelfInfo) : Frame

    data class DeviceInfoFrame(val info: DeviceInfo) : Frame

    data class ContactsStart(val count: Long) : Frame

    data class Contact(val contact: RadioContact) : Frame

    data class EndOfContacts(val mostRecentLastMod: Long) : Frame

    data class Sent(val flood: Boolean, val expectedAck: Long, val estTimeoutMs: Long) : Frame

    data class ContactMessage(
        /** SNR in dB (V3 only). */
        val snr: Float?,
        val pubKeyPrefix: ByteArray,
        /** 0xFF = came by a direct route, else hops of the flood path (`& 63`) — spec F12. */
        val pathLen: Int,
        val txtType: Int,
        val senderTimestamp: Long,
        val text: String,
    ) : Frame {
        val pubKeyPrefixHex: String get() = Hex.encode(pubKeyPrefix)

        override fun equals(other: Any?): Boolean = other is ContactMessage && other.snr == snr && other.pubKeyPrefix.contentEquals(pubKeyPrefix) &&
            other.pathLen == pathLen && other.txtType == txtType && other.senderTimestamp == senderTimestamp && other.text == text

        override fun hashCode(): Int = pubKeyPrefix.contentHashCode() * 31 + text.hashCode()
    }

    data class ChannelMessage(
        val snr: Float?,
        val channelIndex: Int,
        val pathLen: Int,
        val txtType: Int,
        val senderTimestamp: Long,
        /** "<node name>: <text>" as sent by sendGroupMessage. */
        val text: String,
    ) : Frame

    data class CurrTime(val epochSeconds: Long) : Frame

    data object NoMoreMessages : Frame

    data class BattAndStorage(val milliVolts: Int, val usedKb: Long?, val totalKb: Long?) : Frame

    data class ChannelInfo(val slot: ChannelSlot) : Frame

    /** RESP_CODE_EXPORT_CONTACT: the raw signed advert packet. */
    class ExportContact(val rawAdvert: ByteArray) : Frame

    data class AutoaddConfig(val config: Int, val maxHops: Int) : Frame

    class AdvertPath(val receivedTs: Long, val pathLen: Int, val path: ByteArray) : Frame

    /** RESP_CODE_CHANNEL_DATA_RECV and anything else this app does not use. */
    data class OtherResponse(val code: Int) : Frame

    // pushes

    data class Advert(val publicKey: ByteArray) : Frame {
        override fun equals(other: Any?): Boolean = other is Advert && other.publicKey.contentEquals(publicKey)
        override fun hashCode(): Int = publicKey.contentHashCode()
    }

    data class PathUpdated(val publicKey: ByteArray) : Frame {
        override fun equals(other: Any?): Boolean = other is PathUpdated && other.publicKey.contentEquals(publicKey)
        override fun hashCode(): Int = publicKey.contentHashCode()
    }

    data class SendConfirmed(val ack: Long, val roundTripMs: Long) : Frame

    data object MsgWaiting : Frame

    /** Every received packet, before processing (copies included); [raw] is never logged. */
    class LogRxData(val snr: Float, val rssi: Int, val raw: ByteArray) : Frame

    /** Answer to SEND_PATH_DISCOVERY_REQ: the radio does NOT store the route (F9). Paths are raw bytes. */
    class PathDiscoveryResponse(val pubKeyPrefix: ByteArray, val outPathLen: Int, val outPath: ByteArray, val inPathLen: Int, val inPath: ByteArray) : Frame {
        val pubKeyPrefixHex: String get() = Hex.encode(pubKeyPrefix)
    }

    data class NewAdvert(val contact: RadioContact) : Frame

    data class ContactDeleted(val publicKey: ByteArray) : Frame {
        override fun equals(other: Any?): Boolean = other is ContactDeleted && other.publicKey.contentEquals(publicKey)
        override fun hashCode(): Int = publicKey.contentHashCode()
    }

    data object ContactsFull : Frame

    data class OtherPush(val code: Int) : Frame

    data class Malformed(val code: Int, val length: Int) : Frame
}

val Frame.isPush: Boolean
    get() = when (this) {
        is Frame.Advert, is Frame.PathUpdated, is Frame.SendConfirmed, Frame.MsgWaiting, is Frame.LogRxData, is Frame.NewAdvert,
        is Frame.ContactDeleted, Frame.ContactsFull, is Frame.OtherPush, is Frame.PathDiscoveryResponse -> true
        is Frame.Malformed -> code >= 0x80
        else -> false
    }

object FrameDecoder {
    fun decode(bytes: ByteArray): Frame {
        if (bytes.isEmpty()) return Frame.Malformed(-1, 0)
        val code = bytes[0].toInt() and 0xFF
        return try {
            decode(code, FrameReader(bytes, 1))
        } catch (e: IndexOutOfBoundsException) {
            Frame.Malformed(code, bytes.size)
        }
    }

    private fun decode(code: Int, r: FrameReader): Frame = when (code) {
        Resp.OK -> Frame.Ok
        Resp.ERR -> Frame.Err(if (r.remaining > 0) r.u8() else 0)
        Resp.DISABLED -> Frame.Disabled
        Resp.SELF_INFO -> Frame.SelfInfoFrame(selfInfo(r))
        Resp.DEVICE_INFO -> Frame.DeviceInfoFrame(deviceInfo(r))
        Resp.CONTACTS_START -> Frame.ContactsStart(r.u32())
        Resp.CONTACT -> Frame.Contact(contact(r))
        Resp.END_OF_CONTACTS -> Frame.EndOfContacts(if (r.remaining >= 4) r.u32() else 0)
        Resp.SENT -> Frame.Sent(flood = r.u8() == 1, expectedAck = r.u32(), estTimeoutMs = r.u32())
        Resp.CONTACT_MSG_RECV_V3 -> {
            val snr = r.i8() / 4f
            r.skip(2)
            contactMessage(r, snr)
        }
        Resp.CONTACT_MSG_RECV -> contactMessage(r, null)
        Resp.CHANNEL_MSG_RECV_V3 -> {
            val snr = r.i8() / 4f
            r.skip(2)
            channelMessage(r, snr)
        }
        Resp.CHANNEL_MSG_RECV -> channelMessage(r, null)
        Resp.CURR_TIME -> Frame.CurrTime(r.u32())
        Resp.NO_MORE_MESSAGES -> Frame.NoMoreMessages
        Resp.BATT_AND_STORAGE -> {
            val mv = r.u16()
            val used = if (r.remaining >= 4) r.u32() else null
            val total = if (r.remaining >= 4) r.u32() else null
            Frame.BattAndStorage(mv, used, total)
        }
        Resp.EXPORT_CONTACT -> Frame.ExportContact(r.bytes(r.remaining))
        Resp.AUTOADD_CONFIG -> Frame.AutoaddConfig(r.u8(), if (r.remaining > 0) r.u8() else 0)
        Resp.ADVERT_PATH -> {
            val ts = r.u32()
            val len = r.u8()
            Frame.AdvertPath(ts, len, r.bytes(minOf(r.remaining, PathBytes.of(len))))
        }
        Resp.CHANNEL_INFO -> {
            val idx = r.u8()
            val name = r.fixedString(GSecCoreProtocol.NAME_FIELD_SIZE)
            Frame.ChannelInfo(ChannelSlot(idx, name, r.bytes(GSecCoreProtocol.CHANNEL_SECRET_SIZE)))
        }
        Push.ADVERT -> Frame.Advert(r.bytes(GSecCoreProtocol.PUB_KEY_SIZE))
        Push.PATH_UPDATED -> Frame.PathUpdated(r.bytes(GSecCoreProtocol.PUB_KEY_SIZE))
        Push.SEND_CONFIRMED -> Frame.SendConfirmed(ack = r.u32(), roundTripMs = r.u32())
        Push.MSG_WAITING -> Frame.MsgWaiting
        Push.LOG_RX_DATA -> {
            val snr = r.i8() / 4f
            val rssi = r.i8()
            Frame.LogRxData(snr = snr, rssi = rssi, raw = r.bytes(r.remaining))
        }
        Push.PATH_DISCOVERY_RESPONSE -> {
            r.skip(1)
            val prefix = r.bytes(GSecCoreProtocol.PUB_KEY_PREFIX_SIZE)
            val outLen = r.u8()
            val outPath = r.bytes(PathBytes.of(outLen))
            val inLen = r.u8()
            val inPath = r.bytes(PathBytes.of(inLen))
            Frame.PathDiscoveryResponse(prefix, outLen, outPath, inLen, inPath)
        }
        Push.NEW_ADVERT -> Frame.NewAdvert(contact(r))
        Push.CONTACT_DELETED -> Frame.ContactDeleted(r.bytes(GSecCoreProtocol.PUB_KEY_SIZE))
        Push.CONTACTS_FULL -> Frame.ContactsFull
        else -> if (code >= 0x80) Frame.OtherPush(code) else Frame.OtherResponse(code)
    }

    private fun selfInfo(r: FrameReader): SelfInfo {
        val advType = r.u8()
        val tx = r.i8()
        val maxTx = r.i8()
        val pk = r.bytes(GSecCoreProtocol.PUB_KEY_SIZE)
        r.skip(4 + 4) // lat, lon
        r.skip(3) // multi_acks, advert_loc_policy, telemetry modes
        val manualAdd = r.u8() // SELF_INFO[47]
        val freq = r.u32()
        val bw = r.u32()
        val sf = r.u8()
        val cr = r.u8()
        return SelfInfo(advType, tx, maxTx, pk, RadioParams(freq, bw, sf, cr), r.restString(), manualAdd)
    }

    private fun deviceInfo(r: FrameReader): DeviceInfo {
        val ver = r.u8()
        if (r.remaining < 2) return DeviceInfo(ver, 0, 0, "", "", "")
        val maxContacts = r.u8() * 2
        val maxChannels = r.u8()
        r.skip(4) // BLE PIN: never read, kept or logged
        val date = r.fixedString(12)
        val manufacturer = r.fixedString(40)
        val version = r.fixedString(20)
        return DeviceInfo(ver, maxContacts, maxChannels, date, manufacturer, version)
    }

    private fun contact(r: FrameReader): RadioContact {
        val pk = r.bytes(GSecCoreProtocol.PUB_KEY_SIZE)
        val type = r.u8()
        val flags = r.u8()
        val outPathLen = r.u8()
        val path = r.bytes(GSecCoreProtocol.MAX_PATH_SIZE)
        val name = r.fixedString(GSecCoreProtocol.NAME_FIELD_SIZE)
        val lastAdvert = r.u32()
        var lat = 0
        var lon = 0
        var lastMod = 0L
        if (r.remaining >= 12) {
            lat = r.i32()
            lon = r.i32()
            lastMod = r.u32()
        }
        val usedPath = if (outPathLen == GSecCoreProtocol.OUT_PATH_UNKNOWN) ByteArray(0) else path.copyOf(minOf(path.size, PathBytes.of(outPathLen)))
        return RadioContact(pk, type, flags, outPathLen, usedPath, name, lastAdvert, lat, lon, lastMod)
    }

    private fun contactMessage(r: FrameReader, snr: Float?): Frame.ContactMessage {
        val prefix = r.bytes(GSecCoreProtocol.PUB_KEY_PREFIX_SIZE)
        val pathLen = r.u8()
        val txtType = r.u8()
        val ts = r.u32()
        if (txtType == GSecCoreProtocol.TXT_TYPE_SIGNED_PLAIN) r.skip(4) // 4-byte sender prefix before the text
        return Frame.ContactMessage(snr, prefix, pathLen, txtType, ts, r.restString())
    }

    private fun channelMessage(r: FrameReader, snr: Float?): Frame.ChannelMessage {
        val idx = r.u8()
        val pathLen = r.u8()
        val txtType = r.u8()
        val ts = r.u32()
        return Frame.ChannelMessage(snr, idx, pathLen, txtType, ts, r.restString())
    }
}

/** Path lengths (`Packet.h`): bits 0–5 = hops, bits 6–7 = hash size − 1; bytes = hops × hash size. */
object PathBytes {
    fun hops(len: Int): Int = len and 63

    fun of(len: Int): Int = if (len == GSecCoreProtocol.OUT_PATH_UNKNOWN) 0 else hops(len) * ((len shr 6) + 1)
}
