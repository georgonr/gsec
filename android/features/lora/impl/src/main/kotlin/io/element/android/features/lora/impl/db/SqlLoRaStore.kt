/*
 * GSEC (LORA-PHASE2): the LoRa store of one account in SQLite (SQLDelight, schema LoRa.sq = spec §2.2):
 * noBackupFilesDir/gseccore/<first 24 hex of SHA-256(userId)>.db, WAL, user_version 1, deleted on logout. The phase-1
 * JSON next to it is migrated once (spec §9) and renamed to `<hash>.json.migrated-v1`.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.db

import android.content.Context
import androidx.sqlite.db.SupportSQLiteDatabase
import app.cash.sqldelight.db.SqlDriver
import app.cash.sqldelight.driver.android.AndroidSqliteDriver
import io.element.android.libraries.gseccore.BoardContactRow
import io.element.android.libraries.gseccore.BoardRow
import io.element.android.libraries.gseccore.BoardSlotRow
import io.element.android.libraries.gseccore.ContactRow
import io.element.android.libraries.gseccore.ConversationRow
import io.element.android.libraries.gseccore.GroupRow
import io.element.android.libraries.gseccore.LegacyLoRaFile
import io.element.android.libraries.gseccore.LegacyMigration
import io.element.android.libraries.gseccore.LoRaGroupKind
import io.element.android.libraries.gseccore.LoRaMessageState
import io.element.android.libraries.gseccore.LoRaStore
import io.element.android.libraries.gseccore.MessageRow
import io.element.android.libraries.gseccore.MetaKeys
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.io.File
import java.security.MessageDigest

class SqlLoRaStore(private val driver: SqlDriver) : LoRaStore {
    private val db = LoRaDatabase(driver)
    private val q = db.loRaQueries
    private val _changes = MutableStateFlow(0L)
    override val changes: StateFlow<Long> = _changes.asStateFlow()
    private val depth = ThreadLocal.withInitial { 0 }
    private var seq: Long = -1

    override fun bump() {
        if ((depth.get() ?: 0) == 0) _changes.value += 1
    }

    override fun <T> transaction(block: () -> T): T {
        depth.set((depth.get() ?: 0) + 1)
        try {
            return q.transactionWithResult { block() }
        } finally {
            depth.set((depth.get() ?: 1) - 1)
            bump()
        }
    }

    override fun meta(key: String): String? = q.metaGet(key).executeAsOneOrNull()

    override fun setMeta(key: String, value: String?) {
        if (value == null) q.metaDelete(key) else q.metaSet(key, value)
        bump()
    }

    override fun board(boardKey: String): BoardRow? = q.boardGet(boardKey).executeAsOneOrNull()?.let {
        BoardRow(it.board_key, it.name, it.since_lastmod, it.max_contacts.toInt(), it.max_channels.toInt(), it.last_seen_ms)
    }

    override fun upsertBoard(row: BoardRow) {
        q.boardUpsert(Board(row.boardKey, row.name, row.sinceLastmod, row.maxContacts.toLong(), row.maxChannels.toLong(), row.lastSeenMs))
        bump()
    }

    private fun Contact.toRow() = ContactRow(
        publicKey = public_key,
        type = type.toInt(),
        name = name,
        alias = alias,
        isSaved = is_saved != 0L,
        heardAtMs = heard_at_ms,
        outPathLen = out_path_len.toInt(),
        outPath = out_path,
        advertHops = advert_hops?.toInt(),
        advertSnr = advert_snr,
        lastMsgSnr = last_msg_snr,
        gsecUserId = gsec_user_id,
        gsecRoomId = gsec_room_id,
        gsecCardTs = gsec_card_ts,
        createdMs = created_ms,
    )

    override fun contact(publicKey: String): ContactRow? = q.contactGet(publicKey).executeAsOneOrNull()?.toRow()

    override fun contacts(): List<ContactRow> = q.contactAll().executeAsList().map { it.toRow() }

    override fun upsertContact(row: ContactRow) {
        q.contactUpsert(
            Contact(
                public_key = row.publicKey,
                type = row.type.toLong(),
                name = row.name,
                alias = row.alias,
                is_saved = if (row.isSaved) 1 else 0,
                heard_at_ms = row.heardAtMs,
                out_path_len = row.outPathLen.toLong(),
                out_path = row.outPath,
                advert_hops = row.advertHops?.toLong(),
                advert_snr = row.advertSnr,
                last_msg_snr = row.lastMsgSnr,
                gsec_user_id = row.gsecUserId,
                gsec_room_id = row.gsecRoomId,
                gsec_card_ts = row.gsecCardTs,
                created_ms = row.createdMs,
            )
        )
        bump()
    }

    override fun boardContacts(boardKey: String): List<BoardContactRow> =
        q.boardContactAll(boardKey).executeAsList().map { BoardContactRow(it.board_key, it.public_key, it.lastmod, it.last_advert, it.flags.toInt()) }

    override fun upsertBoardContact(row: BoardContactRow) {
        q.boardContactUpsert(Board_contact(row.boardKey, row.publicKey, row.lastmod, row.lastAdvert, row.flags.toLong()))
        bump()
    }

    override fun deleteBoardContact(boardKey: String, publicKey: String) {
        q.boardContactDelete(boardKey, publicKey)
        bump()
    }

    override fun groups(): List<GroupRow> =
        q.groupAll().executeAsList().map { GroupRow(it.secret_hex, it.name, LoRaGroupKind.of(it.kind.toInt()), it.public_ack != 0L, it.created_ms) }

    override fun upsertGroup(row: GroupRow) {
        q.groupUpsert(Grp(row.secretHex, row.name, row.kind.value.toLong(), if (row.publicAck) 1 else 0, row.createdMs))
        bump()
    }

    override fun boardSlots(boardKey: String): List<BoardSlotRow> =
        q.slotAll(boardKey).executeAsList().map { BoardSlotRow(it.board_key, it.slot.toInt(), it.secret_hex) }

    override fun replaceBoardSlots(boardKey: String, slots: List<BoardSlotRow>) {
        q.transaction {
            q.slotDeleteBoard(boardKey)
            slots.forEach { q.slotInsert(Board_slot(it.boardKey, it.slot.toLong(), it.secretHex)) }
        }
        bump()
    }

    private fun Conversation.toRow() = ConversationRow(id, last_message_ms, last_read_ms, unread.toInt())

    override fun conversations(): List<ConversationRow> = q.conversationAll().executeAsList().map { it.toRow() }

    override fun conversation(id: String): ConversationRow? = q.conversationGet(id).executeAsOneOrNull()?.toRow()

    override fun upsertConversation(row: ConversationRow) {
        q.conversationUpsert(Conversation(row.id, row.lastMessageMs, row.lastReadMs, row.unread.toLong()))
        bump()
    }

    override fun deleteConversation(id: String) {
        q.transaction {
            q.messageDeleteConversation(id)
            q.conversationDelete(id)
        }
        bump()
    }

    private fun Message.toRow() = MessageRow(
        id = id,
        conversationId = conversation_id,
        outgoing = outgoing != 0L,
        senderKey = sender_key,
        senderName = sender_name,
        text = text,
        radioTs = radio_ts,
        displayMs = display_ms,
        seq = seq,
        state = LoRaMessageState.of(state.toInt()),
        attempt = attempt.toInt(),
        ackCodes = ack_codes.split(',').filter { it.isNotEmpty() },
        lastFlood = last_flood != 0L,
        dueMs = due_ms,
        rttMs = rtt_ms,
        snr = snr,
        pathLen = path_len?.toInt(),
        dedupKey = dedup_key,
    )

    private fun MessageRow.toDb() = Message(
        id = id,
        conversation_id = conversationId,
        outgoing = if (outgoing) 1 else 0,
        sender_key = senderKey,
        sender_name = senderName,
        text = text,
        radio_ts = radioTs,
        display_ms = displayMs,
        seq = seq,
        state = state.value.toLong(),
        attempt = attempt.toLong(),
        ack_codes = ackCodes.joinToString(","),
        last_flood = if (lastFlood) 1 else 0,
        due_ms = dueMs,
        rtt_ms = rttMs,
        snr = snr,
        path_len = pathLen?.toLong(),
        dedup_key = dedupKey,
    )

    override fun deleteMessage(id: String) {
        q.messageDelete(id)
        bump()
    }

    override fun messages(conversationId: String): List<MessageRow> = q.messagesOf(conversationId).executeAsList().map { it.toRow() }

    override fun message(id: String): MessageRow? = q.messageGet(id).executeAsOneOrNull()?.toRow()

    override fun insertMessage(row: MessageRow): Boolean {
        val inserted = q.transactionWithResult {
            q.messageInsert(row.toDb())
            q.changes().executeAsOne() > 0
        }
        if (inserted) bump()
        return inserted
    }

    override fun updateMessage(row: MessageRow) {
        q.messageUpdate(row.toDb())
        bump()
    }

    override fun pendingOutgoing(): List<MessageRow> = q.messagePending().executeAsList().map { it.toRow() }

    override fun messageByAck(ackHex: String): MessageRow? = q.messageByAck(ackHex).executeAsOneOrNull()?.toRow()

    override fun moveMessages(fromConversation: String, toConversation: String) {
        q.messageMove(toConversation, fromConversation)
        bump()
    }

    @Synchronized
    override fun nextSeq(): Long {
        if (seq < 0) seq = q.maxSeq().executeAsOneOrNull()?.m ?: 0
        seq += 1
        return seq
    }

    fun close() = driver.close()

    companion object {
        /** `<first 24 hex of SHA-256(userId)>`, the same name as the phase-1 JSON. */
        fun accountHash(userId: String): String =
            MessageDigest.getInstance("SHA-256").digest(userId.toByteArray()).joinToString("") { "%02x".format(it) }.take(24)

        fun dir(context: Context): File = io.element.android.features.lora.impl.LoRaStorage.dir(context)

        fun open(context: Context, userId: String): SqlLoRaStore {
            val hash = accountHash(userId)
            dir(context).mkdirs()
            val dbFile = File(dir(context), "$hash.db")
            val driver = AndroidSqliteDriver(
                schema = LoRaDatabase.Schema,
                context = context,
                name = dbFile.absolutePath,
                callback = object : AndroidSqliteDriver.Callback(LoRaDatabase.Schema) {
                    override fun onConfigure(db: SupportSQLiteDatabase) {
                        super.onConfigure(db)
                        db.enableWriteAheadLogging()
                    }
                },
            )
            val store = SqlLoRaStore(driver)
            migrateLegacy(store, File(dir(context), "$hash.json"))
            return store
        }

        /** Spec §9: once, when the DB has no migrated_from yet and the JSON exists. Renamed only after the commit. */
        fun migrateLegacy(store: LoRaStore, json: File, nowMs: Long = System.currentTimeMillis()) {
            if (store.meta(MetaKeys.MIGRATED_FROM) != null || !json.exists()) return
            val state = LegacyLoRaFile.read(json) ?: return
            LegacyMigration.migrate(state, store, nowMs)
            json.renameTo(File(json.parentFile, json.name + ".migrated-v1"))
        }

        /** Logout: the DB (and WAL files) and any phase-1 file of the account. */
        fun delete(context: Context, userId: String) {
            val hash = accountHash(userId)
            dir(context).listFiles()?.filter { it.name.startsWith(hash) }?.forEach { it.delete() }
        }
    }
}
