/*
 * GSEC (LORA-PHASE2): small pure rules of the spec, shared with iOS: dedup keys (§3.4), display time (§3.5), the byte
 * limit and its counter (§3.6), heard time (§4.2), out of range / cleanup (§4.3), signal words (§4.4), the raw advert
 * parser for PUSH 0x88 (§4.5) and the network sections (§4.5).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import java.security.MessageDigest

object LoRaDedup {
    private fun sha16(text: String): String =
        Hex.encode(MessageDigest.getInstance("SHA-256").digest(text.toByteArray(Charsets.UTF_8))).take(16)

    /** `c|prefix12|sender_ts|sha256hex(text)[0..16]`. */
    fun direct(prefix12: String, senderTs: Long, text: String): String = "c|${prefix12.lowercase()}|$senderTs|${sha16(text)}"

    /** `g|secret32|sender_ts|sha256hex(full text incl. "name: ")[0..16]`. */
    fun group(secret32: String, senderTs: Long, fullText: String): String = "g|${secret32.lowercase()}|$senderTs|${sha16(fullText)}"
}

object LoRaTime {
    const val SEVEN_DAYS_MS = 7L * 24 * 3600 * 1000
    const val FIVE_MIN_MS = 5L * 60 * 1000
    const val HOUR_MS = 3600L * 1000
    const val DAY_MS = 24 * HOUR_MS
    const val THIRTY_DAYS_MS = 30 * DAY_MS

    /** §3.5: sender_ts × 1000 when within ⟨now − 7 d; now + 5 min⟩, else the phone time; never after now. */
    fun displayMs(senderTs: Long, nowMs: Long): Long {
        val sent = senderTs * 1000
        val ms = if (sent >= nowMs - SEVEN_DAYS_MS && sent <= nowMs + FIVE_MIN_MS) sent else nowMs
        return minOf(ms, nowMs)
    }

    /** §4.2 rule 2: heard = max(heard, min((lastmod + skew) × 1000, now)). */
    fun heardFromLastmod(currentHeardMs: Long?, lastmod: Long, skewSeconds: Long, nowMs: Long): Long {
        val candidate = minOf((lastmod + skewSeconds) * 1000, nowMs)
        return maxOf(currentHeardMs ?: 0, candidate)
    }

    /** Out of range = never heard or heard more than 24 h ago. */
    fun isOutOfRange(heardAtMs: Long?, nowMs: Long): Boolean = heardAtMs == null || nowMs - heardAtMs > DAY_MS

    /** §3.2 step 4: due = now + clamp(timeout × 1.2; 5 000; 60 000). */
    fun dueAfter(estTimeoutMs: Long, nowMs: Long): Long = nowMs + (estTimeoutMs * 6 / 5).coerceIn(5_000L, 60_000L)
}

/** §3.6: 1:1 utf8(text) ≤ 160; group utf8(nodeName) + 2 + utf8(text) ≤ 160. Counter shown when ≤ 40 left. */
object LoRaTextLimit {
    const val SHOW_BELOW = 40

    fun limit(groupNodeName: String?): Int =
        if (groupNodeName == null) GSecCoreProtocol.MAX_TEXT_LEN else GSecCoreProtocol.MAX_TEXT_LEN - Utf8.byteLength(groupNodeName) - 2

    /** Bytes left (negative = over the limit). */
    fun remaining(text: String, groupNodeName: String?): Int = limit(groupNodeName) - Utf8.byteLength(text)

    fun shouldShow(remaining: Int): Boolean = remaining <= SHOW_BELOW

    fun canSend(text: String, groupNodeName: String?): Boolean = text.isNotBlank() && remaining(text, groupNodeName) >= 0
}

enum class LoRaSignal { Strong, Good, Weak }

object LoRaSignals {
    /** §4.4: ≥ 5 dB strong, 0 … < 5 good, < 0 weak. */
    fun of(snr: Double): LoRaSignal = when {
        snr >= 5.0 -> LoRaSignal.Strong
        snr >= 0.0 -> LoRaSignal.Good
        else -> LoRaSignal.Weak
    }
}

/** §4.5: the advert inside a raw packet of PUSH 0x88. */
object AdvertPacket {
    data class Heard(val publicKeyHex: String, val hops: Int)

    fun parse(raw: ByteArray): Heard? {
        if (raw.isEmpty()) return null
        val header = raw[0].toInt() and 0xFF
        if ((header shr 2) and 0x0F != GSecCoreProtocol.PAYLOAD_TYPE_ADVERT) return null
        var i = 1
        if (header and 3 == 0 || header and 3 == 3) i += 4
        if (i >= raw.size) return null
        val pl = raw[i].toInt() and 0xFF
        val hops = pl and 63
        i += 1 + hops * ((pl shr 6) + 1)
        if (i + GSecCoreProtocol.PUB_KEY_SIZE > raw.size) return null
        return Heard(Hex.encode(raw.copyOfRange(i, i + GSecCoreProtocol.PUB_KEY_SIZE)), hops)
    }
}

enum class NetworkSection { LastHour, LastDay, Older }

object LoRaNetwork {
    fun section(heardAtMs: Long?, nowMs: Long): NetworkSection = when {
        heardAtMs != null && nowMs - heardAtMs <= LoRaTime.HOUR_MS -> NetworkSection.LastHour
        heardAtMs != null && nowMs - heardAtMs <= LoRaTime.DAY_MS -> NetworkSection.LastDay
        else -> NetworkSection.Older
    }
}
