/*
 * GSEC (LORA-PHASE2): the mapping database → LoRa screens (spec §4, §12): who is in range / out of range / in the
 * network, conversation rows and statuses, heard texts, day headers, bubble states, device texts. Strings are the
 * resource names with their arguments, so the tests read like the spec tables.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.ui

import com.google.common.truth.Truth.assertThat
import io.element.android.features.lora.impl.R
import io.element.android.features.lora.impl.RadioPhase
import io.element.android.features.lora.impl.RadioState
import io.element.android.libraries.gseccore.ContactRow
import io.element.android.libraries.gseccore.ConversationId
import io.element.android.libraries.gseccore.ConversationRow
import io.element.android.libraries.gseccore.GroupRow
import io.element.android.libraries.gseccore.Hex
import io.element.android.libraries.gseccore.LoRaEngineStatus
import io.element.android.libraries.gseccore.LoRaGroupKind
import io.element.android.libraries.gseccore.LoRaMessageState
import io.element.android.libraries.gseccore.LoRaRoute
import io.element.android.libraries.gseccore.MessageRow
import io.element.android.libraries.gseccore.GsecChannels
import io.element.android.libraries.gseccore.RadioParams
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId

class LoRaMapperTest {
    private val zone = ZoneId.of("Europe/Bratislava")
    private val now = LocalDateTime.of(2026, 12, 16, 14, 30).atZone(zone).toInstant().toEpochMilli()

    private object NameStrings : LoRaStrings {
        private fun name(cls: Class<*>, id: Int) = cls.fields.first { it.getInt(null) == id }.name.removePrefix("gsec_lora_")

        override fun get(id: Int, vararg args: Any) = name(R.string::class.java, id) + if (args.isEmpty()) "" else args.joinToString(",", "(", ")")

        override fun plural(id: Int, count: Int, vararg args: Any) = name(R.plurals::class.java, id) + args.joinToString(",", "(", ")")

        override val decimalSeparator = ','
    }

    private val text = LoRaText(NameStrings, zone)
    private val mapper = LoRaMapper(text)
    private val ready = RadioState(phase = RadioPhase.Ready, deviceName = "SK Geo Blue", engine = LoRaEngineStatus(attached = true, ready = true))

    private fun person(n: Int, heardAgoMs: Long?, saved: Boolean = true, outPathLen: Int = 0xFF) = ContactRow(
        publicKey = "%02x".format(n).repeat(32),
        type = 1,
        name = "P$n",
        isSaved = saved,
        heardAtMs = heardAgoMs?.let { now - it },
        outPathLen = outPathLen,
        createdMs = 0,
    )

    private fun msg(id: String, conv: String, outgoing: Boolean, state: LoRaMessageState, atMs: Long = now, attempt: Int = 0, rtt: Long? = null) = MessageRow(
        id = id,
        conversationId = conv,
        outgoing = outgoing,
        text = "t$id",
        radioTs = atMs / 1000,
        displayMs = atMs,
        seq = id.hashCode().toLong(),
        state = state,
        attempt = attempt,
        rttMs = rtt,
    )

    @Test
    fun `heard texts follow 12_4`() {
        assertThat(text.heard(null, now)).isEqualTo("heard_never")
        assertThat(text.heard(now - 30_000, now)).isEqualTo("heard_now")
        assertThat(text.heard(now - 3 * 60_000, now)).isEqualTo("heard_min(3)")
        assertThat(text.heard(now - 5 * LoRaText.HOUR_MS, now)).isEqualTo("heard_hours(5)")
        assertThat(text.heard(now - 2 * LoRaText.DAY_MS, now)).isEqualTo("heard_days(2,14. 12.)")
        assertThat(text.heard(now - 10 * LoRaText.DAY_MS, now)).isEqualTo("heard_date(6. 12.)")
        assertThat(text.heard(now - 400 * LoRaText.DAY_MS, now)).isEqualTo("heard_date(11. 11. 2025)")
    }

    @Test
    fun `times of rows, headers and profile`() {
        assertThat(text.conversationTime(now - 60_000, now)).isEqualTo("14:29")
        assertThat(text.conversationTime(now - LoRaText.DAY_MS, now)).isEqualTo("yesterday")
        assertThat(text.conversationTime(now - 3 * LoRaText.DAY_MS, now)).isEqualTo("13. 12.")
        assertThat(text.lastHeard(now - 60_000, now)).isEqualTo("today_at(14:29)")
        assertThat(text.lastHeard(now - LoRaText.DAY_MS, now)).isEqualTo("yesterday_at(14:30)")
        assertThat(text.networkTime(now - 12 * 60_000, now)).isEqualTo("heard_min(12)")
        assertThat(text.networkTime(now - 4 * LoRaText.HOUR_MS, now)).isEqualTo("time_at(10:30)")
        assertThat(text.decimal(6.5)).isEqualTo("6,5")
    }

    @Test
    fun `routes`() {
        assertThat(text.route(LoRaRoute.Direct)).isEqualTo("route_direct")
        assertThat(text.route(LoRaRoute.Hops(2))).isEqualTo("route_hops(2)")
        assertThat(text.route(LoRaRoute.Unknown)).isEqualTo("route_unknown")
    }

    @Test
    fun `contacts split into in range and out of range, people only`() {
        val data = LoRaData(
            contacts = listOf(
                person(1, 3 * 60_000L, outPathLen = 0),
                person(2, 2 * LoRaText.DAY_MS),
                person(3, null),
                person(4, 60_000L, saved = false),
                person(5, 60_000L).copy(type = 2, advertHops = 0, advertSnr = 7.0),
            ),
        )
        val home = mapper.home(ready, data, now)
        assertThat(home.contactsInRange.map { it.title }).containsExactly("P1")
        assertThat(home.contactsInRange.single().isDirect).isTrue()
        assertThat(home.contactsInRange.single().heard).isEqualTo("heard_min(3)")
        assertThat(home.outOfRangeCount).isEqualTo(2)
        assertThat(home.networkLastHour.single().detail).isEqualTo("type_repeater · signal_strong · in_direct_range")
        assertThat(home.networkLastHour.single().bars).isEqualTo(3)
        assertThat(mapper.add(ready, data, now).heardNearby.map { it.title }).containsExactly("P4")
    }

    @Test
    fun `conversation rows show the last message and its status, groups are separate`() {
        val p = person(1, 60_000L)
        val c = ConversationId.contact(p.publicKey)
        val g = GroupRow("11".repeat(16), "Rodina", LoRaGroupKind.Private, createdMs = 0)
        val gid = ConversationId.group(g.secretHex)
        val data = LoRaData(
            contacts = listOf(p),
            conversations = listOf(ConversationRow(c, now, 0, 2), ConversationRow(gid, now, 0, 5)),
            lastMessages = mapOf(
                c to msg("1", c, outgoing = true, state = LoRaMessageState.Unconfirmed),
                gid to msg("2", gid, outgoing = false, state = LoRaMessageState.Received).copy(senderName = "Ivan"),
            ),
            groups = listOf(g),
        )
        val home = mapper.home(ready, data, now)
        val row = home.conversations.single()
        assertThat(row.title).isEqualTo("P1")
        assertThat(row.preview).isEqualTo("you_prefix(t1)")
        assertThat(row.status).isEqualTo(LoRaRowStatus.Unconfirmed)
        assertThat(row.unread).isEqualTo(2)
        val group = home.privateGroups.single()
        assertThat(group.preview).isEqualTo("Ivan: t2")
        assertThat(group.caption).isNull()
        assertThat(group.unread).isEqualTo(5)
    }

    @Test
    fun `D178 - Public and hashtag groups already in the DB are never listed, neither are their unread counts`() {
        val public = GroupRow(GsecChannels.PUBLIC_SECRET_HEX, "Public", LoRaGroupKind.Public, publicAck = true, createdMs = 0)
        val tatry = GroupRow(Hex.encode(GsecChannels.hashtagSecret("#tatry")), "#tatry", LoRaGroupKind.Hashtag, createdMs = 0)
        // a hashtag group stored as private (e.g. imported from a board slot before D178) is hidden by its secret
        val sneaky = GroupRow(Hex.encode(GsecChannels.hashtagSecret("#chopok")), "#chopok", LoRaGroupKind.Private, createdMs = 0)
        val rodina = GroupRow("11".repeat(16), "Rodina", LoRaGroupKind.Private, createdMs = 0)
        val hidden = listOf(public, tatry, sneaky)
        val data = LoRaData(
            conversations = hidden.map { ConversationRow(ConversationId.group(it.secretHex), now, 0, 9) },
            lastMessages = hidden.associate { g ->
                val id = ConversationId.group(g.secretHex)
                id to msg(g.name, id, outgoing = false, state = LoRaMessageState.Received)
            },
            groups = hidden + rodina,
        )
        val home = mapper.home(ready, data, now)
        assertThat(home.privateGroups.map { it.title }).containsExactly("Rodina")
        assertThat(home.privateGroups.single().unread).isEqualTo(0)
        assertThat(home.conversations).isEmpty()
        // only hidden groups: the empty state of a phone that never had a private group
        val off = RadioState(phase = RadioPhase.NoDevice)
        assertThat(mapper.home(off, data.copy(groups = hidden, conversations = emptyList(), lastMessages = emptyMap()), now).isEmpty).isTrue()
    }

    @Test
    fun `queued shows waiting only without a ready device`() {
        val p = person(1, 60_000L)
        val c = ConversationId.contact(p.publicKey)
        val data = LoRaData(
            contacts = listOf(p),
            conversations = listOf(ConversationRow(c, now)),
            lastMessages = mapOf(c to msg("1", c, outgoing = true, state = LoRaMessageState.Queued)),
        )
        assertThat(mapper.home(ready, data, now).conversations.single().status).isEqualTo(LoRaRowStatus.None)
        val off = RadioState(phase = RadioPhase.Disconnected, deviceName = "SK Geo Blue")
        assertThat(mapper.home(off, data, now).conversations.single().status).isEqualTo(LoRaRowStatus.Waiting)
    }

    @Test
    fun `bubbles carry day headers and send states`() {
        val c = ConversationId.contact("aa".repeat(32))
        val bubbles = mapper.bubbles(
            listOf(
                msg("1", c, outgoing = false, state = LoRaMessageState.Received, atMs = now - LoRaText.DAY_MS),
                msg("2", c, outgoing = true, state = LoRaMessageState.Delivered, atMs = now - 60_000, rtt = 4_200),
                msg("3", c, outgoing = true, state = LoRaMessageState.AwaitingAck, atMs = now, attempt = 1),
                msg("4", c, outgoing = true, state = LoRaMessageState.Unconfirmed, atMs = now),
            ),
            isGroup = false,
            isReady = true,
            nowMs = now,
        )
        assertThat(bubbles.map { it.dayHeader }).containsExactly("yesterday", "today", null, null).inOrder()
        assertThat(bubbles[0].status).isNull()
        assertThat(bubbles[1].status).isEqualTo("state_delivered_in(4)")
        assertThat(bubbles[2].status).isEqualTo("state_awaiting(2)")
        assertThat(bubbles[3].isError).isTrue()
    }

    @Test
    fun `limit is shorter in groups, migrated rooms are read only`() {
        val g = GroupRow("11".repeat(16), "Rodina", LoRaGroupKind.Private, createdMs = 0)
        val id = ConversationId.group(g.secretHex)
        val radio = ready.copy(engine = ready.engine.copy(selfInfo = null))
        val state = mapper.conversation(id, emptyList(), radio, LoRaData(groups = listOf(g)), listOf(g), now)
        assertThat(state.subtitle).isEqualTo("group_subtitle_private")
        assertThat(state.limit).isEqualTo(158)
        assertThat(mapper.conversation("p:room:!x", emptyList(), radio, LoRaData(), emptyList(), now).isWritable).isFalse()
    }

    @Test
    fun `cleanup proposal - people out of range for 30 days, on the board, without a conversation`() {
        val old = person(1, 40 * LoRaText.DAY_MS)
        val talked = person(2, 40 * LoRaText.DAY_MS)
        val recent = person(3, 2 * LoRaText.DAY_MS)
        val c = ConversationId.contact(talked.publicKey)
        val data = LoRaData(
            contacts = listOf(old, talked, recent),
            lastMessages = mapOf(c to msg("1", c, outgoing = true, state = LoRaMessageState.Delivered)),
            boardContactKeys = setOf(old.publicKey, talked.publicKey, recent.publicKey),
        )
        val state = mapper.outOfRange(data, now)
        assertThat(state.rows).hasSize(3)
        assertThat(state.cleanupKeys).containsExactly(old.publicKey)
    }

    @Test
    fun `device texts and preset`() {
        assertThat(mapper.preset(RadioParams(869_618, 62_500, 7, 5))).isEqualTo("869,618 MHz · BW 62,5 kHz · SF 7 · CR 5")
        assertThat(mapper.chip(RadioState())).isNull()
        assertThat(mapper.devicePhase(RadioState(phase = RadioPhase.Ready))).isEqualTo(LoRaDevicePhase.Connecting)
        assertThat(mapper.devicePhase(ready)).isEqualTo(LoRaDevicePhase.Connected)
        val chip = mapper.chip(ready)!!
        assertThat(mapper.chipText(chip)).isEqualTo("chip_connected(SK Geo Blue)")
        val device = mapper.device(ready.copy(engine = ready.engine.copy(batteryMilliVolts = 4040)), LoRaData(), now)
        assertThat(device.battery).isEqualTo("82 %")
        assertThat(device.voltage).isEqualTo("4,04 V")
        assertThat(device.reception?.word).isEqualTo("reception_none")
    }
}
