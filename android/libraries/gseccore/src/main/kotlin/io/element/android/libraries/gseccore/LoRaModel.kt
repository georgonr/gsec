/*
 * GSEC (LORA-PHASE2): the shared data model (spec §2.2 / §2.3, same names as iOS) and the store the engine writes to.
 * The Android app keeps it in SQLite (SQLDelight, features/lora/impl); tests and previews use [InMemoryLoRaStore].
 * Every key is lower-case hex: contacts by the full 64-hex public key, groups by the 32-hex secret.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

enum class LoRaNodeType(val value: Int) {
    Chat(1),
    Repeater(2),
    Room(3),
    Sensor(4);

    companion object {
        fun of(value: Int): LoRaNodeType = entries.firstOrNull { it.value == value } ?: Chat
    }
}

enum class LoRaMessageState(val value: Int) {
    Queued(0),
    Sending(1),
    AwaitingAck(2),
    Delivered(3),
    Unconfirmed(4),
    Failed(5),
    Received(6),
    SentGroup(7);

    companion object {
        fun of(value: Int): LoRaMessageState = entries.firstOrNull { it.value == value } ?: Unconfirmed
    }
}

enum class LoRaGroupKind(val value: Int) {
    Private(0),
    Public(1),
    Hashtag(2);

    companion object {
        fun of(value: Int): LoRaGroupKind = entries.firstOrNull { it.value == value } ?: Private
    }
}

/** From `out_path_len`: 0 → direct, 0xFF → unknown, else hops(len & 63). */
sealed interface LoRaRoute {
    data object Direct : LoRaRoute

    data class Hops(val count: Int) : LoRaRoute

    data object Unknown : LoRaRoute

    companion object {
        fun of(outPathLen: Int): LoRaRoute = when {
            outPathLen == GSecCoreProtocol.OUT_PATH_UNKNOWN || outPathLen < 0 -> Unknown
            PathBytes.hops(outPathLen) == 0 -> Direct
            else -> Hops(PathBytes.hops(outPathLen))
        }
    }
}

data class BoardRow(
    val boardKey: String,
    val name: String,
    val sinceLastmod: Long = 0,
    val maxContacts: Int = 0,
    val maxChannels: Int = 0,
    val lastSeenMs: Long = 0,
)

data class ContactRow(
    val publicKey: String,
    val type: Int,
    val name: String,
    val alias: String? = null,
    val isSaved: Boolean = false,
    val heardAtMs: Long? = null,
    val outPathLen: Int = GSecCoreProtocol.OUT_PATH_UNKNOWN,
    val outPath: ByteArray? = null,
    val advertHops: Int? = null,
    val advertSnr: Double? = null,
    val lastMsgSnr: Double? = null,
    val gsecUserId: String? = null,
    val gsecRoomId: String? = null,
    val gsecCardTs: Long? = null,
    val createdMs: Long,
) {
    val displayName: String get() = alias?.takeIf { it.isNotBlank() } ?: name.ifBlank { publicKey.take(8) }
    val route: LoRaRoute get() = LoRaRoute.of(outPathLen)

    override fun equals(other: Any?): Boolean = other is ContactRow && other.publicKey == publicKey && other.type == type && other.name == name &&
        other.alias == alias && other.isSaved == isSaved && other.heardAtMs == heardAtMs && other.outPathLen == outPathLen &&
        (other.outPath ?: ByteArray(0)).contentEquals(outPath ?: ByteArray(0)) && other.advertHops == advertHops && other.advertSnr == advertSnr &&
        other.lastMsgSnr == lastMsgSnr && other.gsecUserId == gsecUserId && other.gsecRoomId == gsecRoomId && other.gsecCardTs == gsecCardTs &&
        other.createdMs == createdMs

    override fun hashCode(): Int = publicKey.hashCode()
}

data class BoardContactRow(
    val boardKey: String,
    val publicKey: String,
    val lastmod: Long,
    val lastAdvert: Long,
    val flags: Int,
) {
    val isFavourite: Boolean get() = flags and GSecCoreProtocol.FLAG_FAVOURITE != 0
}

data class GroupRow(
    val secretHex: String,
    val name: String,
    val kind: LoRaGroupKind,
    val publicAck: Boolean = false,
    val createdMs: Long,
) {
    /** D178: a Public / #hashtag group (stored before D178 or by kind / secret) stays in the DB but is hidden. */
    val isPublic: Boolean get() = kind != LoRaGroupKind.Private || GsecChannels.isPublic(name, secretHex)
}

data class BoardSlotRow(val boardKey: String, val slot: Int, val secretHex: String)

data class ConversationRow(
    val id: String,
    val lastMessageMs: Long = 0,
    val lastReadMs: Long = 0,
    val unread: Int = 0,
)

data class MessageRow(
    val id: String,
    val conversationId: String,
    val outgoing: Boolean,
    val senderKey: String? = null,
    val senderName: String? = null,
    val text: String,
    val radioTs: Long,
    val displayMs: Long,
    val seq: Long,
    val state: LoRaMessageState,
    val attempt: Int = 0,
    val ackCodes: List<String> = emptyList(),
    val lastFlood: Boolean = false,
    val dueMs: Long? = null,
    val rttMs: Long? = null,
    val snr: Double? = null,
    val pathLen: Int? = null,
    val dedupKey: String? = null,
)

/** Conversation ids (spec §2.2). */
object ConversationId {
    fun contact(publicKey: String) = "c:${publicKey.lowercase()}"

    fun group(secretHex: String) = "g:${secretHex.lowercase()}"

    fun prefix(prefix12: String) = "p:${prefix12.lowercase()}"

    fun contactKey(id: String): String? = id.removePrefix("c:").takeIf { id.startsWith("c:") }

    fun groupSecret(id: String): String? = id.removePrefix("g:").takeIf { id.startsWith("g:") }

    fun unresolvedPrefix(id: String): String? = id.removePrefix("p:").takeIf { id.startsWith("p:") && it.length == 12 && Hex.isLowerHex(it, 12) }
}

object MetaKeys {
    const val MIGRATED_FROM = "migrated_from"
    const val LAST_SELF_ADVERT_MS = "last_self_advert_ms"

    /** JSON map roomId → own pubkey of the card sent into that DM (§8 point 3). */
    const val CARDS_SENT = "cards_sent"

    /** JSON list: contacts added by hand / QR / gsec card that must be favourites on every board (Android deviations). */
    const val PINNED_CONTACTS = "pinned_contacts"

    /** JSON list: secrets of removed groups (the grp row stays, §6). */
    const val REMOVED_GROUPS = "removed_groups"

    /** JSON list: secrets of removed groups whose slot is still to be emptied on the next ready board (§18 D2). */
    const val PENDING_GROUP_REMOVALS = "pending_group_removals"

    /** JSON list: contacts removed while no board was connected (REMOVE_CONTACT on the next ready). */
    const val PENDING_REMOVALS = "pending_removals"

    /** Name of the last connected board (shown while disconnected). */
    const val LAST_BOARD_KEY = "last_board_key"
}

/** Synchronous store (the engine calls it off the main thread). [changes] ticks after every write. */
interface LoRaStore {
    val changes: StateFlow<Long>

    fun <T> transaction(block: () -> T): T

    fun meta(key: String): String?

    fun setMeta(key: String, value: String?)

    fun board(boardKey: String): BoardRow?

    fun upsertBoard(row: BoardRow)

    fun contact(publicKey: String): ContactRow?

    fun contacts(): List<ContactRow>

    fun upsertContact(row: ContactRow)

    fun boardContacts(boardKey: String): List<BoardContactRow>

    fun upsertBoardContact(row: BoardContactRow)

    fun deleteBoardContact(boardKey: String, publicKey: String)

    fun groups(): List<GroupRow>

    fun upsertGroup(row: GroupRow)

    fun boardSlots(boardKey: String): List<BoardSlotRow>

    fun replaceBoardSlots(boardKey: String, slots: List<BoardSlotRow>)

    fun conversations(): List<ConversationRow>

    fun conversation(id: String): ConversationRow?

    fun upsertConversation(row: ConversationRow)

    fun deleteConversation(id: String)

    /** Local delete of one message ("Delete", §12.6). */
    fun deleteMessage(id: String)

    fun messages(conversationId: String): List<MessageRow>

    fun message(id: String): MessageRow?

    /** False when [MessageRow.dedupKey] is already there (nothing is written). */
    fun insertMessage(row: MessageRow): Boolean

    fun updateMessage(row: MessageRow)

    /** Outgoing messages in queued / sending / awaitingAck, by seq. */
    fun pendingOutgoing(): List<MessageRow>

    /** The outgoing message whose ack_codes contain [ackHex]. */
    fun messageByAck(ackHex: String): MessageRow?

    fun moveMessages(fromConversation: String, toConversation: String)

    fun nextSeq(): Long

    fun bump()
}

class InMemoryLoRaStore : LoRaStore {
    private val _changes = MutableStateFlow(0L)
    override val changes: StateFlow<Long> = _changes.asStateFlow()
    private val meta = HashMap<String, String>()
    private val boards = HashMap<String, BoardRow>()
    private val contacts = LinkedHashMap<String, ContactRow>()
    private val boardContacts = LinkedHashMap<Pair<String, String>, BoardContactRow>()
    private val groups = LinkedHashMap<String, GroupRow>()
    private val slots = HashMap<String, List<BoardSlotRow>>()
    private val conversations = LinkedHashMap<String, ConversationRow>()
    private val messages = LinkedHashMap<String, MessageRow>()
    private var seq = 0L
    private var depth = 0

    override fun bump() {
        if (depth == 0) _changes.value += 1
    }

    @Synchronized
    override fun <T> transaction(block: () -> T): T {
        depth++
        try {
            return block()
        } finally {
            depth--
            bump()
        }
    }

    override fun meta(key: String): String? = meta[key]

    override fun setMeta(key: String, value: String?) {
        if (value == null) meta.remove(key) else meta[key] = value
        bump()
    }

    override fun board(boardKey: String): BoardRow? = boards[boardKey]

    override fun upsertBoard(row: BoardRow) {
        boards[row.boardKey] = row
        bump()
    }

    override fun contact(publicKey: String): ContactRow? = contacts[publicKey]

    override fun contacts(): List<ContactRow> = contacts.values.toList()

    override fun upsertContact(row: ContactRow) {
        contacts[row.publicKey] = row
        bump()
    }

    override fun boardContacts(boardKey: String): List<BoardContactRow> = boardContacts.values.filter { it.boardKey == boardKey }

    override fun upsertBoardContact(row: BoardContactRow) {
        boardContacts[row.boardKey to row.publicKey] = row
        bump()
    }

    override fun deleteBoardContact(boardKey: String, publicKey: String) {
        boardContacts.remove(boardKey to publicKey)
        bump()
    }

    override fun groups(): List<GroupRow> = groups.values.toList()

    override fun upsertGroup(row: GroupRow) {
        groups[row.secretHex] = row
        bump()
    }

    override fun boardSlots(boardKey: String): List<BoardSlotRow> = slots[boardKey].orEmpty()

    override fun replaceBoardSlots(boardKey: String, slots: List<BoardSlotRow>) {
        this.slots[boardKey] = slots
        bump()
    }

    override fun conversations(): List<ConversationRow> = conversations.values.toList()

    override fun conversation(id: String): ConversationRow? = conversations[id]

    override fun upsertConversation(row: ConversationRow) {
        conversations[row.id] = row
        bump()
    }

    override fun deleteConversation(id: String) {
        conversations.remove(id)
        messages.values.removeAll { it.conversationId == id }
        bump()
    }

    override fun deleteMessage(id: String) {
        messages.remove(id)
        bump()
    }

    override fun messages(conversationId: String): List<MessageRow> =
        messages.values.filter { it.conversationId == conversationId }.sortedWith(compareBy({ it.displayMs }, { it.seq }))

    override fun message(id: String): MessageRow? = messages[id]

    override fun insertMessage(row: MessageRow): Boolean {
        if (row.dedupKey != null && messages.values.any { it.dedupKey == row.dedupKey }) return false
        messages[row.id] = row
        bump()
        return true
    }

    override fun updateMessage(row: MessageRow) {
        messages[row.id] = row
        bump()
    }

    override fun pendingOutgoing(): List<MessageRow> = messages.values
        .filter { it.outgoing && it.state in PENDING }
        .sortedBy { it.seq }

    override fun messageByAck(ackHex: String): MessageRow? = messages.values.firstOrNull { it.outgoing && ackHex in it.ackCodes }

    override fun moveMessages(fromConversation: String, toConversation: String) {
        messages.replaceAll { _, m -> if (m.conversationId == fromConversation) m.copy(conversationId = toConversation) else m }
        bump()
    }

    override fun nextSeq(): Long = ++seq

    companion object {
        val PENDING = setOf(LoRaMessageState.Queued, LoRaMessageState.Sending, LoRaMessageState.AwaitingAck)
    }
}
