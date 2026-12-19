/*
 * GSEC (LORA-PHASE2): the phase-1 JSON file of one account (noBackupFilesDir/gseccore/<hash24>.json), kept only to be
 * read once by [LegacyMigration] (spec §9). Nothing writes it any more; after a successful migration the file is
 * renamed to `<hash24>.json.migrated-v1` (never deleted).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File

@Serializable
data class GsecLoRaContact(
    val userId: String,
    val pubkeyHex: String,
    val name: String,
    /** The DM in which the card was accepted (incoming direct messages of this contact go there). */
    val roomId: String,
    /** origin_server_ts of the accepted card. */
    val cardTs: Long,
)

@Serializable
data class LinkedChannel(
    val roomId: String,
    val name: String,
    val secretHex: String,
    /** True when this phone created it (and shared it into the room). */
    val createdHere: Boolean = false,
)

@Serializable
enum class LoRaMessageStatus { Sending, Sent, Delivered, NotDelivered, Received }

@Serializable
data class StoredLoRaMessage(
    val id: String,
    /** The gsec room this message belongs to; null = "Other LoRa messages" (LoRa tab). */
    val roomId: String? = null,
    /** For public / hashtag channels and unknown senders: "ch:<secret hex>" or "dm:<6-byte prefix hex>". */
    val conversationKey: String? = null,
    val outgoing: Boolean,
    val senderUserId: String? = null,
    /** The radio name of the sender (channel messages, unknown senders). */
    val senderName: String? = null,
    val text: String,
    val timestampMs: Long,
    val status: LoRaMessageStatus,
    val snr: Float? = null,
    val rssi: Int? = null,
    /** Hops of the flood path, null = direct route. */
    val hops: Int? = null,
    /** Direct message target (pubkey hex) for a manual resend. */
    val targetPubkeyHex: String? = null,
    val channelSecretHex: String? = null,
)

@Serializable
data class LoRaAccountState(
    val contacts: Map<String, GsecLoRaContact> = emptyMap(),
    /** roomId → pubkey hex of the card this phone sent there. */
    val cardsSent: Map<String, String> = emptyMap(),
    /** roomId → channel linked to that room. */
    val channels: Map<String, LinkedChannel> = emptyMap(),
    val loraOnlyRooms: Set<String> = emptySet(),
    /** Channel shares the user removed from the radio: not added again from the room timeline. */
    val removedChannelSecrets: Set<String> = emptySet(),
    val messages: List<StoredLoRaMessage> = emptyList(),
)

object LegacyLoRaFile {
    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = false
    }

    fun read(file: File): LoRaAccountState? =
        runCatching { if (file.exists()) json.decodeFromString(LoRaAccountState.serializer(), file.readText()) else null }.getOrNull()

    fun encode(state: LoRaAccountState): String = json.encodeToString(LoRaAccountState.serializer(), state)
}
