/*
 * GSEC (LORA-PHASE2): pure rules — dedup keys, display time, heard time, byte limit / counter, signal words, advert
 * parser, QR codec, legacy JSON migration.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import com.google.common.truth.Truth.assertThat
import org.junit.Test

class LoRaRulesTest {
    private val now = 1_800_000_000_000L

    @Test
    fun `dedup keys follow spec 3_4`() {
        val k = LoRaDedup.direct("A0A1A2A3A4A5", 100, "ahoj")
        assertThat(k).startsWith("c|a0a1a2a3a4a5|100|")
        assertThat(k.substringAfterLast('|')).hasLength(16)
        assertThat(LoRaDedup.direct("a0a1a2a3a4a5", 100, "ahoj")).isEqualTo(k)
        assertThat(LoRaDedup.direct("a0a1a2a3a4a5", 101, "ahoj")).isNotEqualTo(k)
        assertThat(LoRaDedup.group("9cd8fcf22a47333b591d96a2b848b73f", 5, "Jana: x")).startsWith("g|9cd8fcf22a47333b591d96a2b848b73f|5|")
    }

    @Test
    fun `display time is the sender time within 7 days and 5 minutes, never in the future`() {
        assertThat(LoRaTime.displayMs(now / 1000 - 60, now)).isEqualTo(now - 60_000)
        assertThat(LoRaTime.displayMs(now / 1000 + 120, now)).isEqualTo(now) // ahead but within 5 min → clamped
        assertThat(LoRaTime.displayMs(now / 1000 + 600, now)).isEqualTo(now) // too far ahead → phone time
        assertThat(LoRaTime.displayMs(now / 1000 - 8 * 86_400, now)).isEqualTo(now) // older than 7 days → phone time
    }

    @Test
    fun `heard from lastmod - skew, clamp to now, never back`() {
        assertThat(LoRaTime.heardFromLastmod(null, 1000, 50, now)).isEqualTo(1_050_000)
        assertThat(LoRaTime.heardFromLastmod(2_000_000, 1000, 50, now)).isEqualTo(2_000_000)
        assertThat(LoRaTime.heardFromLastmod(null, now / 1000 + 999, 0, now)).isEqualTo(now)
        assertThat(LoRaTime.isOutOfRange(null, now)).isTrue()
        assertThat(LoRaTime.isOutOfRange(now - 23 * 3_600_000, now)).isFalse()
        assertThat(LoRaTime.isOutOfRange(now - 25 * 3_600_000, now)).isTrue()
    }

    @Test
    fun `due time is timeout x 1,2 clamped to 5-60 s`() {
        assertThat(LoRaTime.dueAfter(1_000, 0)).isEqualTo(5_000)
        assertThat(LoRaTime.dueAfter(10_000, 0)).isEqualTo(12_000)
        assertThat(LoRaTime.dueAfter(100_000, 0)).isEqualTo(60_000)
    }

    @Test
    fun `byte limit and counter`() {
        assertThat(LoRaTextLimit.remaining("a".repeat(120), null)).isEqualTo(40)
        assertThat(LoRaTextLimit.shouldShow(41)).isFalse()
        assertThat(LoRaTextLimit.shouldShow(40)).isTrue()
        // diacritics count as 2 bytes
        assertThat(LoRaTextLimit.remaining("ž".repeat(80), null)).isEqualTo(0)
        assertThat(LoRaTextLimit.canSend("ž".repeat(80), null)).isTrue()
        assertThat(LoRaTextLimit.canSend("ž".repeat(80) + "a", null)).isFalse()
        // group: node name + ": "
        assertThat(LoRaTextLimit.limit("Geo")).isEqualTo(155)
        assertThat(LoRaTextLimit.canSend("   ", null)).isFalse()
    }

    @Test
    fun `signal words`() {
        assertThat(LoRaSignals.of(5.0)).isEqualTo(LoRaSignal.Strong)
        assertThat(LoRaSignals.of(0.0)).isEqualTo(LoRaSignal.Good)
        assertThat(LoRaSignals.of(-0.25)).isEqualTo(LoRaSignal.Weak)
    }

    @Test
    fun `routes from out_path_len`() {
        assertThat(LoRaRoute.of(0)).isEqualTo(LoRaRoute.Direct)
        assertThat(LoRaRoute.of(0xFF)).isEqualTo(LoRaRoute.Unknown)
        assertThat(LoRaRoute.of(2)).isEqualTo(LoRaRoute.Hops(2))
        assertThat(LoRaRoute.of(0x42)).isEqualTo(LoRaRoute.Hops(2)) // 2-byte hashes
    }

    @Test
    fun `advert parser - flood and transport headers, other packets ignored`() {
        val pk = ByteArray(32) { 7 }
        val flood = byteArrayOf((4 shl 2 or 1).toByte(), 0x02, 9, 9) + pk + ByteArray(5)
        assertThat(AdvertPacket.parse(flood)).isEqualTo(AdvertPacket.Heard(Hex.encode(pk), 2))
        val transport = byteArrayOf((4 shl 2 or 0).toByte(), 1, 2, 3, 4, 0x41, 1, 2) + pk
        assertThat(AdvertPacket.parse(transport)).isEqualTo(AdvertPacket.Heard(Hex.encode(pk), 1))
        assertThat(AdvertPacket.parse(byteArrayOf((2 shl 2 or 1).toByte(), 0) + pk)).isNull()
        assertThat(AdvertPacket.parse(byteArrayOf((4 shl 2 or 1).toByte(), 0, 1))).isNull()
    }

    @Test
    fun `network sections`() {
        assertThat(LoRaNetwork.section(now - 59 * 60_000, now)).isEqualTo(NetworkSection.LastHour)
        assertThat(LoRaNetwork.section(now - 2 * 3_600_000, now)).isEqualTo(NetworkSection.LastDay)
        assertThat(LoRaNetwork.section(null, now)).isEqualTo(NetworkSection.Older)
    }

    @Test
    fun `hashtag test vector`() {
        assertThat(Hex.encode(GsecChannels.hashtagSecret("#test"))).isEqualTo("9cd8fcf22a47333b591d96a2b848b73f")
    }

    @Test
    fun `QR contact and group links round trip, form-urlencoded names`() {
        val key = "a0".repeat(32)
        val link = LoRaQr.contact("Ján Novák", key.uppercase())
        assertThat(link).isEqualTo("meshcore://contact/add?name=J%C3%A1n+Nov%C3%A1k&public_key=$key&type=1")
        assertThat(LoRaQr.parse(link)).isEqualTo(LoRaQrPayload.Contact("Ján Novák", key, 1))
        assertThat(LoRaQr.parse("MESHCORE://Contact/Add?name=Rep%20Tatry&public_key=${key.uppercase()}&type=2"))
            .isEqualTo(LoRaQrPayload.Contact("Rep Tatry", key, 2))
        val secret = "9cd8fcf22a47333b591d96a2b848b73f"
        assertThat(LoRaQr.parse(LoRaQr.group("Rodina", secret) + "&region_scope=x")).isEqualTo(LoRaQrPayload.Group("Rodina", secret))
        val raw = ByteArray(100) { it.toByte() }
        assertThat((LoRaQr.parse("meshcore://" + Hex.encode(raw)) as LoRaQrPayload.SignedAdvert).raw).isEqualTo(raw)
        assertThat(LoRaQr.parse("meshcore://contact/add?name=x&public_key=abc")).isNull()
        assertThat(LoRaQr.parse("meshcore://channel/add?name=x&secret=zz")).isNull()
        assertThat(LoRaQr.parse("https://geopot.eu")).isNull()
    }

    @Test
    fun `legacy JSON migration maps conversations and states`() {
        val janaKey = "a0".repeat(32)
        val secret = "11".repeat(16)
        val state = LoRaAccountState(
            contacts = mapOf("@jana:geopot.eu" to GsecLoRaContact("@jana:geopot.eu", janaKey, "Jana", "!dm", 5)),
            cardsSent = mapOf("!dm" to "bb".repeat(32)),
            channels = mapOf("!grp" to LinkedChannel("!grp", "Rodina", secret)),
            loraOnlyRooms = setOf("!dm"),
            messages = listOf(
                StoredLoRaMessage("1", roomId = "!dm", outgoing = true, text = "a", timestampMs = 1_000_000, status = LoRaMessageStatus.Sent),
                StoredLoRaMessage("2", roomId = "!grp", outgoing = false, senderName = "Peter", text = "b", timestampMs = 2_000_000, status = LoRaMessageStatus.Received),
                StoredLoRaMessage("3", conversationKey = "dm:c0c1c2c3c4c5", outgoing = false, text = "c", timestampMs = 3_000_000, status = LoRaMessageStatus.Received),
                StoredLoRaMessage("4", conversationKey = "ch:idx2", outgoing = true, text = "d", timestampMs = 4_000_000, status = LoRaMessageStatus.Delivered),
                StoredLoRaMessage("5", roomId = "!other", outgoing = true, text = "e", timestampMs = 5_000_000, status = LoRaMessageStatus.NotDelivered),
                StoredLoRaMessage("6", targetPubkeyHex = janaKey, outgoing = true, text = "f", timestampMs = 6_000_000, status = LoRaMessageStatus.Sending),
            ),
        )
        val store = InMemoryLoRaStore()
        LegacyMigration.migrate(state, store, now)
        assertThat(store.message("1")!!.conversationId).isEqualTo("c:$janaKey")
        assertThat(store.message("1")!!.state).isEqualTo(LoRaMessageState.Unconfirmed)
        assertThat(store.message("1")!!.radioTs).isEqualTo(1_000)
        assertThat(store.message("2")!!.conversationId).isEqualTo("g:$secret")
        assertThat(store.message("2")!!.senderName).isEqualTo("Peter")
        assertThat(store.message("3")!!.conversationId).isEqualTo("p:c0c1c2c3c4c5")
        assertThat(store.message("4")!!.conversationId).isEqualTo("p:slot2")
        assertThat(store.message("4")!!.state).isEqualTo(LoRaMessageState.Delivered)
        assertThat(store.message("5")!!.conversationId).isEqualTo("p:room:!other")
        assertThat(store.message("6")!!.conversationId).isEqualTo("c:$janaKey")
        assertThat(store.contact(janaKey)!!.gsecUserId).isEqualTo("@jana:geopot.eu")
        assertThat(store.groups().single().name).isEqualTo("Rodina")
        assertThat(store.meta(MetaKeys.MIGRATED_FROM)).isEqualTo("android-json-v0")
        assertThat(store.meta(MetaKeys.CARDS_SENT)).contains("!dm")
    }
}
