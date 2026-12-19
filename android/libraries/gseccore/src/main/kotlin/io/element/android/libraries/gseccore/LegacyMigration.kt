/*
 * GSEC (LORA-PHASE2): one-time migration of the phase-1 JSON (spec §9) into the v1 store, in one transaction.
 * Conversation mapping, first rule that fits:
 *   targetPubkeyHex → c:<pk>; channelSecretHex → g:<s>; roomId with a linked contact → c:<pk>; roomId with a linked
 *   channel → g:<secret>; dm:<prefix> → c:<pk> when the prefix fits a known contact, else p:<prefix>; ch:<secret> → g:;
 *   ch:idxN → p:slotN (moved to g: of slot N after the first connection); anything else → p:room:<R> (read only).
 * States: Delivered → delivered, Received → received, everything else → unconfirmed. radio_ts = timestampMs / 1000.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject

object LegacyMigration {
    const val MIGRATED_FROM_ANDROID = "android-json-v0"

    fun conversationOf(m: StoredLoRaMessage, state: LoRaAccountState): String {
        m.targetPubkeyHex?.takeIf { Hex.isLowerHex(it.lowercase(), 64) }?.let { return ConversationId.contact(it) }
        m.channelSecretHex?.takeIf { Hex.isLowerHex(it.lowercase(), 32) }?.let { return ConversationId.group(it) }
        m.roomId?.let { roomId ->
            state.contacts.values.firstOrNull { it.roomId == roomId }?.let { return ConversationId.contact(it.pubkeyHex) }
            state.channels[roomId]?.let { return ConversationId.group(it.secretHex) }
        }
        val key = m.conversationKey
        when {
            key == null -> Unit
            key.startsWith("dm:") -> {
                val prefix = key.removePrefix("dm:").lowercase()
                val pk = state.contacts.values.firstOrNull { it.pubkeyHex.lowercase().startsWith(prefix) }?.pubkeyHex
                return if (pk != null) ConversationId.contact(pk) else ConversationId.prefix(prefix)
            }
            key.startsWith("ch:idx") -> return "p:slot${key.removePrefix("ch:idx")}"
            key.startsWith("ch:") -> return ConversationId.group(key.removePrefix("ch:"))
        }
        return "p:room:${m.roomId.orEmpty()}"
    }

    fun stateOf(status: LoRaMessageStatus): LoRaMessageState = when (status) {
        LoRaMessageStatus.Delivered -> LoRaMessageState.Delivered
        LoRaMessageStatus.Received -> LoRaMessageState.Received
        else -> LoRaMessageState.Unconfirmed
    }

    /** Writes [state] into [store] (call once, when the store is new). */
    fun migrate(state: LoRaAccountState, store: LoRaStore, nowMs: Long) {
        store.transaction {
            state.contacts.values.forEach { c ->
                val pk = c.pubkeyHex.lowercase()
                if (!Hex.isLowerHex(pk, 64)) return@forEach
                val existing = store.contact(pk)
                store.upsertContact(
                    (existing ?: ContactRow(publicKey = pk, type = LoRaNodeType.Chat.value, name = c.name, createdMs = nowMs)).copy(
                        isSaved = true,
                        gsecUserId = c.userId,
                        gsecRoomId = c.roomId,
                        gsecCardTs = c.cardTs,
                    )
                )
            }
            val pinned = state.contacts.values.map { it.pubkeyHex.lowercase() }
            if (pinned.isNotEmpty()) store.setMeta(MetaKeys.PINNED_CONTACTS, Json.encodeToString(pinned))
            state.channels.values.forEach { ch ->
                val secret = ch.secretHex.lowercase()
                if (!Hex.isLowerHex(secret, 32)) return@forEach
                val kind = when {
                    secret == GsecChannels.PUBLIC_SECRET_HEX -> LoRaGroupKind.Public
                    ch.name.startsWith("#") -> LoRaGroupKind.Hashtag
                    else -> LoRaGroupKind.Private
                }
                store.upsertGroup(GroupRow(secret, ch.name, kind, publicAck = kind == LoRaGroupKind.Public, createdMs = nowMs))
            }
            if (state.cardsSent.isNotEmpty()) {
                store.setMeta(MetaKeys.CARDS_SENT, buildJsonObject { state.cardsSent.forEach { (k, v) -> put(k, JsonPrimitive(v)) } }.toString())
            }
            val conversations = HashMap<String, ConversationRow>()
            state.messages.sortedBy { it.timestampMs }.forEach { m ->
                val conv = conversationOf(m, state)
                val newState = if (m.outgoing) stateOf(m.status) else LoRaMessageState.Received
                store.insertMessage(
                    MessageRow(
                        id = m.id,
                        conversationId = conv,
                        outgoing = m.outgoing,
                        senderKey = if (!m.outgoing) ConversationId.contactKey(conv) ?: ConversationId.unresolvedPrefix(conv) else null,
                        senderName = if (!m.outgoing && conv.startsWith("g:")) m.senderName else null,
                        text = m.text,
                        radioTs = m.timestampMs / 1000,
                        displayMs = minOf(m.timestampMs, nowMs),
                        seq = store.nextSeq(),
                        state = if (m.outgoing && newState == LoRaMessageState.Received) LoRaMessageState.Unconfirmed else newState,
                        snr = m.snr?.toDouble(),
                        pathLen = if (m.outgoing) null else (m.hops ?: GSecCoreProtocol.OUT_PATH_UNKNOWN),
                    )
                )
                val c = conversations[conv] ?: ConversationRow(conv)
                conversations[conv] = c.copy(lastMessageMs = maxOf(c.lastMessageMs, m.timestampMs), lastReadMs = nowMs)
            }
            conversations.values.forEach { store.upsertConversation(it) }
            store.setMeta(MetaKeys.MIGRATED_FROM, MIGRATED_FROM_ANDROID)
        }
    }
}
