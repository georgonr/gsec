/*
 * GSEC (LORA-CORE): small rules shared with iOS (lora-work/SPEC.md §2, §4, §5, §7): Slovak preset, public / hashtag
 * channel keys, channel slot choice, battery %, "name: text" of channel messages, sender lookup by key prefix.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import java.security.MessageDigest
import kotlin.math.abs

/** §2: 869.618 MHz, BW 62.5 kHz, SF 7, CR 5. */
object SlovakPreset {
    val params = RadioParams(freqKhz = 869_618, bwHz = 62_500, sf = 7, cr = 5)

    /**
     * True when the radio already uses the preset. The firmware keeps the frequency as a float in MHz and reports
     * `(uint32)(freq * 1000)`, so 869.618 can come back as 869617: ±1 kHz / ±1 Hz is tolerated.
     */
    fun matches(p: RadioParams): Boolean =
        abs(p.freqKhz - params.freqKhz) <= 1 && abs(p.bwHz - params.bwHz) <= 1 && p.sf == params.sf && p.cr == params.cr
}

enum class ChannelKind { Empty, Public, Hashtag, Private }

sealed interface SlotChoice {
    /** The secret is already in this slot: reuse it. */
    data class Existing(val index: Int) : SlotChoice

    data class Free(val index: Int) : SlotChoice

    data object NoFreeSlot : SlotChoice
}

object GsecChannels {
    const val PUBLIC_NAME = "Public"
    const val PUBLIC_SECRET_HEX = "8b3387e9c5cdea6ac9e5edbaa115cd72"
    val publicSecret: ByteArray get() = Hex.decode(PUBLIC_SECRET_HEX)

    /** "#Test", "test", " #test " → "#test"; null when nothing usable is left. */
    fun normalizeHashtag(input: String): String? {
        val core = input.trim().removePrefix("#").trim().lowercase()
        if (core.isEmpty() || core.any { it.isWhitespace() || it == '#' }) return null
        return Utf8.truncate("#$core", GSecCoreProtocol.MAX_NAME_BYTES)
    }

    /** First 16 bytes of SHA-256("#name") of the lowercase name with '#'. */
    fun hashtagSecret(name: String): ByteArray {
        val normalized = normalizeHashtag(name) ?: error("invalid hashtag")
        return MessageDigest.getInstance("SHA-256").digest(normalized.toByteArray(Charsets.UTF_8)).copyOf(GSecCoreProtocol.CHANNEL_SECRET_SIZE)
    }

    fun kind(slot: ChannelSlot): ChannelKind = when {
        slot.isEmpty -> ChannelKind.Empty
        slot.secret.contentEquals(publicSecret) -> ChannelKind.Public
        slot.name.startsWith("#") && normalizeHashtag(slot.name)?.let { hashtagSecret(it).contentEquals(slot.secret) } == true -> ChannelKind.Hashtag
        else -> ChannelKind.Private
    }

    /**
     * D178: gsec LoRa has no public groups. True for the Public secret and for a #hashtag secret: the first 16 B of
     * SHA-256("#name"), checked for [name] as given, lower-cased and normalised, each with and without a leading
     * '#' (same as iOS). Such a group is never shown, added, stored or notified.
     */
    fun isPublic(name: String, secretHex: String): Boolean {
        val secret = secretHex.lowercase()
        if (secret == PUBLIC_SECRET_HEX) return true
        val candidates = listOfNotNull(name, name.lowercase(), normalizeHashtag(name))
            .flatMap { listOf(it, it.removePrefix("#")) }
            .filter { it.isNotEmpty() && it != "#" }
            .toSet()
        val sha = MessageDigest.getInstance("SHA-256")
        return candidates.any { Hex.encode(sha.digest(it.toByteArray(Charsets.UTF_8)).copyOf(GSecCoreProtocol.CHANNEL_SECRET_SIZE)) == secret }
    }

    /** §5: reuse a slot that already has [secret], else the first free slot (empty name + zero secret). */
    fun chooseSlot(slots: List<ChannelSlot>, secret: ByteArray): SlotChoice {
        slots.firstOrNull { !it.isEmpty && it.secret.contentEquals(secret) }?.let { return SlotChoice.Existing(it.index) }
        slots.filter { it.isEmpty }.minByOrNull { it.index }?.let { return SlotChoice.Free(it.index) }
        return SlotChoice.NoFreeSlot
    }

}

object Battery {
    const val EMPTY_MV = 3300
    const val FULL_MV = 4200

    /** Linear estimate 3.3 V → 0 %, 4.2 V → 100 %; null when the radio reports no voltage. */
    fun percent(milliVolts: Int): Int? {
        if (milliVolts <= 0) return null
        return ((milliVolts - EMPTY_MV) * 100 / (FULL_MV - EMPTY_MV)).coerceIn(0, 100)
    }
}

object ChannelText {
    data class Parts(val senderName: String?, val text: String)

    /** "<node name>: <text>" (BaseChatMesh::sendGroupMessage) split at the first ": ". */
    fun split(raw: String): Parts {
        val i = raw.indexOf(": ")
        if (i <= 0) return Parts(null, raw)
        return Parts(raw.substring(0, i), raw.substring(i + 2))
    }

    /** Bytes a channel text may have: MAX_TEXT_LEN minus the "<name>: " prefix the radio adds. */
    fun maxTextBytes(nodeName: String): Int = GSecCoreProtocol.MAX_TEXT_LEN - Utf8.byteLength(nodeName) - 2
}

