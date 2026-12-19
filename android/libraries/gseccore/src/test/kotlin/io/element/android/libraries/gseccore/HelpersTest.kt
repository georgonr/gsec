/*
 * GSEC (LORA-CORE): preset check, hashtag / public keys, slot choice, battery %, "name: text", routing by key prefix,
 * UTF-8 truncation (SPEC §10).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import com.google.common.truth.Truth.assertThat
import org.junit.Test

class HelpersTest {
    @Test
    fun `preset check tolerates the float rounding of the firmware`() {
        assertThat(SlovakPreset.matches(RadioParams(869_618, 62_500, 7, 5))).isTrue()
        assertThat(SlovakPreset.matches(RadioParams(869_617, 62_500, 7, 5))).isTrue()
        assertThat(SlovakPreset.matches(RadioParams(869_525, 250_000, 11, 5))).isFalse()
        assertThat(SlovakPreset.matches(RadioParams(869_618, 62_500, 8, 5))).isFalse()
        assertThat(SlovakPreset.matches(RadioParams(869_618, 62_500, 7, 8))).isFalse()
    }

    @Test
    fun `hashtag key is the first 16 bytes of sha256 of the lowercase name with hash`() {
        assertThat(Hex.encode(GsecChannels.hashtagSecret("#test"))).isEqualTo("9cd8fcf22a47333b591d96a2b848b73f")
        assertThat(Hex.encode(GsecChannels.hashtagSecret("Test"))).isEqualTo("9cd8fcf22a47333b591d96a2b848b73f")
        assertThat(GsecChannels.normalizeHashtag(" #Slovensko ")).isEqualTo("#slovensko")
        assertThat(GsecChannels.normalizeHashtag("#")).isNull()
        assertThat(GsecChannels.normalizeHashtag("two words")).isNull()
    }

    @Test
    fun `D178 - Public and hashtag secrets are public, any other secret is private`() {
        assertThat(GsecChannels.isPublic("Public", GsecChannels.PUBLIC_SECRET_HEX)).isTrue()
        assertThat(GsecChannels.isPublic("Rodina", GsecChannels.PUBLIC_SECRET_HEX.uppercase())).isTrue()
        assertThat(GsecChannels.isPublic("#test", "9cd8fcf22a47333b591d96a2b848b73f")).isTrue()
        assertThat(GsecChannels.isPublic("Test", "9CD8FCF22A47333B591D96A2B848B73F")).isTrue()
        assertThat(GsecChannels.isPublic("TEST", "9cd8fcf22a47333b591d96a2b848b73f")).isTrue()
        assertThat(GsecChannels.isPublic("#test", "07".repeat(16))).isFalse()
        assertThat(GsecChannels.isPublic("Rodina", "9cd8fcf22a47333b591d96a2b848b73f")).isFalse()
        assertThat(GsecChannels.isPublic("Chata Chopok", "07".repeat(16))).isFalse()
    }

    @Test
    fun `channel kinds`() {
        assertThat(GsecChannels.kind(ChannelSlot(0, "Public", Hex.decode("8b3387e9c5cdea6ac9e5edbaa115cd72")))).isEqualTo(ChannelKind.Public)
        assertThat(GsecChannels.kind(ChannelSlot(1, "#test", GsecChannels.hashtagSecret("#test")))).isEqualTo(ChannelKind.Hashtag)
        assertThat(GsecChannels.kind(ChannelSlot(2, "#test", ByteArray(16) { 7 }))).isEqualTo(ChannelKind.Private)
        assertThat(GsecChannels.kind(ChannelSlot(3, "Rodina", ByteArray(16) { 7 }))).isEqualTo(ChannelKind.Private)
        assertThat(GsecChannels.kind(ChannelSlot(4, "", ByteArray(16)))).isEqualTo(ChannelKind.Empty)
    }

    @Test
    fun `slot choice reuses the same secret, else the first free slot`() {
        val secret = ByteArray(16) { 9 }
        val slots = listOf(
            ChannelSlot(0, "Public", GsecChannels.publicSecret),
            ChannelSlot(1, "", ByteArray(16)),
            ChannelSlot(2, "Old", secret),
            ChannelSlot(3, "", ByteArray(16)),
        )
        assertThat(GsecChannels.chooseSlot(slots, secret)).isEqualTo(SlotChoice.Existing(2))
        assertThat(GsecChannels.chooseSlot(slots, ByteArray(16) { 1 })).isEqualTo(SlotChoice.Free(1))
        // a slot with a name but a zero secret is not free
        val full = listOf(ChannelSlot(0, "Public", GsecChannels.publicSecret), ChannelSlot(1, "x", ByteArray(16)))
        assertThat(GsecChannels.chooseSlot(full, secret)).isEqualTo(SlotChoice.NoFreeSlot)
    }

    @Test
    fun `battery percent is linear between 3,3 and 4,2 V`() {
        assertThat(Battery.percent(4200)).isEqualTo(100)
        assertThat(Battery.percent(3300)).isEqualTo(0)
        assertThat(Battery.percent(3750)).isEqualTo(50)
        assertThat(Battery.percent(4500)).isEqualTo(100)
        assertThat(Battery.percent(3000)).isEqualTo(0)
        assertThat(Battery.percent(0)).isNull()
    }

    @Test
    fun `channel text name colon text split`() {
        assertThat(ChannelText.split("Jana: ahoj: ako?")).isEqualTo(ChannelText.Parts("Jana", "ahoj: ako?"))
        assertThat(ChannelText.split("bez mena")).isEqualTo(ChannelText.Parts(null, "bez mena"))
        assertThat(ChannelText.split(": x")).isEqualTo(ChannelText.Parts(null, ": x"))
        assertThat(ChannelText.maxTextBytes("Jana")).isEqualTo(160 - 6)
    }

    @Test
    fun `utf8 truncation never splits a character`() {
        assertThat(Utf8.truncate("žžž", 5)).isEqualTo("žž")
        assertThat(Utf8.truncate("a📡b", 4)).isEqualTo("a")
        assertThat(Utf8.truncate("abc", 10)).isEqualTo("abc")
    }
}
