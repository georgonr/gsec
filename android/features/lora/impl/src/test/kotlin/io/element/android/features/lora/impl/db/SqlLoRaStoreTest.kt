/*
 * GSEC (LORA-PHASE2): the SQLite store (spec §2.2) on the JVM driver — rows round-trip, insert-or-ignore on the dedup
 * key, ack lookup, local delete, one change per transaction, and the one-time JSON migration (spec §9).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.db

import app.cash.sqldelight.driver.jdbc.sqlite.JdbcSqliteDriver
import com.google.common.truth.Truth.assertThat
import io.element.android.libraries.gseccore.ContactRow
import io.element.android.libraries.gseccore.ConversationId
import io.element.android.libraries.gseccore.ConversationRow
import io.element.android.libraries.gseccore.GroupRow
import io.element.android.libraries.gseccore.LegacyLoRaFile
import io.element.android.libraries.gseccore.LoRaAccountState
import io.element.android.libraries.gseccore.LoRaGroupKind
import io.element.android.libraries.gseccore.LoRaMessageState
import io.element.android.libraries.gseccore.LoRaMessageStatus
import io.element.android.libraries.gseccore.MessageRow
import io.element.android.libraries.gseccore.MetaKeys
import io.element.android.libraries.gseccore.StoredLoRaMessage
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class SqlLoRaStoreTest {
    @get:Rule
    val tmp = TemporaryFolder()

    private val key = "ab".repeat(32)

    private fun store(): SqlLoRaStore {
        val driver = JdbcSqliteDriver(JdbcSqliteDriver.IN_MEMORY)
        LoRaDatabase.Schema.create(driver)
        return SqlLoRaStore(driver)
    }

    private fun message(id: String, dedup: String? = null, ack: List<String> = emptyList(), seq: Long = 1) = MessageRow(
        id = id,
        conversationId = ConversationId.contact(key),
        outgoing = ack.isNotEmpty(),
        text = "ahoj",
        radioTs = 1_800_000_000,
        displayMs = 1_800_000_000_000,
        seq = seq,
        state = if (ack.isNotEmpty()) LoRaMessageState.AwaitingAck else LoRaMessageState.Received,
        ackCodes = ack,
        dedupKey = dedup,
    )

    @Test
    fun `contacts, groups and conversations round-trip`() {
        val s = store()
        s.upsertContact(ContactRow(publicKey = key, type = 1, name = "Jana", isSaved = true, heardAtMs = 5, outPathLen = 2, createdMs = 1))
        s.upsertGroup(GroupRow("00".repeat(16), "Rodina", LoRaGroupKind.Private, createdMs = 1))
        s.upsertConversation(ConversationRow(ConversationId.contact(key), lastMessageMs = 10, lastReadMs = 5, unread = 2))
        assertThat(s.contact(key)?.name).isEqualTo("Jana")
        assertThat(s.contact(key)?.outPathLen).isEqualTo(2)
        assertThat(s.groups().single().name).isEqualTo("Rodina")
        assertThat(s.conversation(ConversationId.contact(key))?.unread).isEqualTo(2)
    }

    @Test
    fun `a duplicate dedup key is ignored`() {
        val s = store()
        assertThat(s.insertMessage(message("1", dedup = "c|x|1|h"))).isTrue()
        assertThat(s.insertMessage(message("2", dedup = "c|x|1|h", seq = 2))).isFalse()
        assertThat(s.messages(ConversationId.contact(key)).map { it.id }).containsExactly("1")
    }

    @Test
    fun `ack codes of every attempt find the message, delete removes it`() {
        val s = store()
        s.insertMessage(message("1", ack = listOf("0a0b0c0d", "11223344")))
        assertThat(s.messageByAck("11223344")?.id).isEqualTo("1")
        assertThat(s.pendingOutgoing().map { it.id }).containsExactly("1")
        s.deleteMessage("1")
        assertThat(s.message("1")).isNull()
    }

    @Test
    fun `a transaction is one change`() {
        val s = store()
        val before = s.changes.value
        s.transaction {
            s.setMeta(MetaKeys.LAST_BOARD_KEY, "k")
            s.setMeta(MetaKeys.LAST_SELF_ADVERT_MS, "1")
        }
        assertThat(s.changes.value).isEqualTo(before + 1)
        assertThat(s.meta(MetaKeys.LAST_BOARD_KEY)).isEqualTo("k")
    }

    @Test
    fun `the phase 1 JSON is migrated once and renamed`() {
        val s = store()
        val json = File(tmp.root, "abc.json")
        val legacy = LoRaAccountState(
            messages = listOf(
                StoredLoRaMessage(
                    id = "m1",
                    outgoing = false,
                    text = "Ahoj",
                    timestampMs = 1_800_000_000_000,
                    status = LoRaMessageStatus.Received,
                    targetPubkeyHex = key,
                ),
            ),
        )
        json.writeText(LegacyLoRaFile.encode(legacy))
        SqlLoRaStore.migrateLegacy(s, json, nowMs = 1_800_000_100_000)
        assertThat(s.meta(MetaKeys.MIGRATED_FROM)).isNotNull()
        assertThat(s.messages(ConversationId.contact(key)).map { it.text }).containsExactly("Ahoj")
        assertThat(json.exists()).isFalse()
        assertThat(File(tmp.root, "abc.json.migrated-v1").exists()).isTrue()
        // Second run: nothing happens.
        SqlLoRaStore.migrateLegacy(s, json)
        assertThat(s.messages(ConversationId.contact(key))).hasSize(1)
    }
}
