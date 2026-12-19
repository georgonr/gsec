/*
 * GSEC (LORA-CORE): card / channel events (SPEC §3, §5) — exact content JSON, parsing of full timeline events,
 * acceptance rules, the per-account store.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import com.google.common.truth.Truth.assertThat
import org.junit.Test

class RoomEventsTest {

    private val key = "0123456789abcdef".repeat(4)

    @Test
    fun `card content is the spec JSON`() {
        val json = GsecLoRaEvents.cardContent(MeshCoreCard(key.uppercase(), "SK Geo Blue", "@geo:geopot.eu"))
        assertThat(json).isEqualTo(
            """{"msgtype":"m.notice","body":"📡 gsec LoRa (gSecCore)","eu.geopot.gsec.meshcore_card":""" +
                """{"v":1,"pubkey":"$key","name":"SK Geo Blue","user_id":"@geo:geopot.eu"}}"""
        )
    }

    @Test
    fun `cards are parsed from full timeline events and from content`() {
        val content = GsecLoRaEvents.cardContent(MeshCoreCard(key, "Jana", "@jana:geopot.eu"))
        val event = """{"type":"m.room.message","sender":"@jana:geopot.eu","origin_server_ts":1234,"content":$content}"""
        assertThat(GsecLoRaEvents.mayContainLoRaKey(event)).isTrue()
        assertThat(GsecLoRaEvents.parseCard(event)).isEqualTo(MeshCoreCard(key, "Jana", "@jana:geopot.eu"))
        assertThat(GsecLoRaEvents.parseCard(content)).isEqualTo(MeshCoreCard(key, "Jana", "@jana:geopot.eu"))
        assertThat(GsecLoRaEvents.eventInfo(event)).isEqualTo(RoomEventInfo("@jana:geopot.eu", 1234))
    }

    @Test
    fun `invalid cards are ignored`() {
        fun card(inner: String) = """{"content":{"msgtype":"m.notice","body":"x","eu.geopot.gsec.meshcore_card":$inner}}"""
        assertThat(GsecLoRaEvents.parseCard(card("""{"v":2,"pubkey":"$key","name":"a","user_id":"@a:b"}"""))).isNull()
        assertThat(GsecLoRaEvents.parseCard(card("""{"v":1,"pubkey":"${key.dropLast(2)}","name":"a","user_id":"@a:b"}"""))).isNull()
        assertThat(GsecLoRaEvents.parseCard(card("""{"v":1,"pubkey":"${key.dropLast(1)}g","name":"a","user_id":"@a:b"}"""))).isNull()
        assertThat(GsecLoRaEvents.parseCard(card("""{"v":1,"pubkey":"$key","name":"a"}"""))).isNull()
        assertThat(GsecLoRaEvents.parseCard("""{"content":{"msgtype":"m.text","body":"gseclab1:abc"}}""")).isNull()
        assertThat(GsecLoRaEvents.parseCard("not json")).isNull()
    }

    @Test
    fun `card acceptance rules`() {
        val card = MeshCoreCard(key, "Jana", "@jana:geopot.eu")
        assertThat(LoRaEventRules.acceptCard(card, "@jana:geopot.eu", "@me:geopot.eu", true, 10, null)).isTrue()
        // only in encrypted rooms
        assertThat(LoRaEventRules.acceptCard(card, "@jana:geopot.eu", "@me:geopot.eu", false, 10, null)).isFalse()
        // only the user's own card
        assertThat(LoRaEventRules.acceptCard(card, "@mallory:geopot.eu", "@me:geopot.eu", true, 10, null)).isFalse()
        // never my own
        assertThat(LoRaEventRules.acceptCard(MeshCoreCard(key, "Me", "@me:geopot.eu"), "@me:geopot.eu", "@me:geopot.eu", true, 10, null)).isFalse()
        // newest by origin_server_ts wins
        assertThat(LoRaEventRules.acceptCard(card, "@jana:geopot.eu", "@me:geopot.eu", true, 10, 20)).isFalse()
        assertThat(LoRaEventRules.acceptCard(card, "@jana:geopot.eu", "@me:geopot.eu", true, 30, 20)).isTrue()
    }

    @Test
    fun `card and channel notices are hidden, other notices are not`() {
        val card = GsecLoRaEvents.cardContent(MeshCoreCard(key, "Jana", "@jana:geopot.eu"))
        assertThat(GsecLoRaEvents.isHiddenEvent(card)).isTrue()
        assertThat(GsecLoRaEvents.isHiddenEvent("""{"content":$card}""")).isTrue()
        val channel = """{"msgtype":"m.notice","body":"📡 gsec LoRa kanál / channel: R","eu.geopot.gsec.meshcore_channel":{"v":1}}"""
        assertThat(GsecLoRaEvents.isHiddenEvent(channel)).isTrue()
        assertThat(GsecLoRaEvents.isHiddenEvent("""{"msgtype":"m.notice","body":"hello"}""")).isFalse()
        assertThat(GsecLoRaEvents.isHiddenEvent("""{"msgtype":"m.text","body":"📡 gsec LoRa","eu.geopot.gsec.meshcore_card":{}}""")).isFalse()
    }

    @Test
    fun `cards are accepted only in a DM`() {
        val card = MeshCoreCard(key, "Jana", "@jana:geopot.eu")
        assertThat(LoRaEventRules.acceptCard(card, "@jana:geopot.eu", "@me:geopot.eu", true, 10, null, isDirect = false)).isFalse()
    }
}
