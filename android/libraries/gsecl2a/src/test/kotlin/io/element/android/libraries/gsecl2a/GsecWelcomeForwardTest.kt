/*
 * GSEC (R-2701, B1, B3): welcome message and forwarding with the source — the exact JSON of the shared spec R-2701.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gsecl2a

import com.google.common.truth.Truth.assertThat
import kotlinx.serialization.json.JsonObject
import org.junit.Test
import kotlin.random.Random

class GsecWelcomeForwardTest {
    @Test
    fun `welcome event and state match the spec`() {
        assertThat(GsecWelcomeMessage("Ahoj!").json).isEqualTo("""{"body":"Ahoj!","version":1}""")
        assertThat(GsecWelcomeMessage("Ahoj!", repostOf = "\$orig").json).isEqualTo("""{"body":"Ahoj!","repost_of":"${'$'}orig","version":1}""")
        assertThat(GsecWelcomeState(enabled = true, eventID = "\$orig").json).isEqualTo("""{"enabled":true,"event_id":"${'$'}orig","version":1}""")
        assertThat(GsecWelcomeState.OFF.json).isEqualTo("""{"enabled":false,"version":1}""")
        assertThat(GsecWelcomeState(enabled = false, eventID = "\$orig").json).isEqualTo("""{"enabled":false,"version":1}""")

        assertThat(GsecWelcomeMessage.fromJson("""{"body":"Ahoj!","repost_of":"${'$'}orig","version":1}"""))
            .isEqualTo(GsecWelcomeMessage("Ahoj!", "\$orig"))
        assertThat(GsecWelcomeMessage.fromJson("""{"body":" ","version":1}""")).isNull()
        assertThat(GsecWelcomeMessage.fromJson("""{"body":"x"}""")).isNull()
        assertThat(GsecWelcomeState.fromJson("""{"enabled":true,"event_id":"${'$'}e","version":1}""")).isEqualTo(GsecWelcomeState(true, "\$e"))
        assertThat(GsecWelcomeState.fromJson("{}")).isNull()
    }

    @Test
    fun `welcome text is trimmed and limited to 1000 characters`() {
        assertThat(GsecWelcomeMessage.normalizedBody("  ")).isNull()
        assertThat(GsecWelcomeMessage.normalizedBody(" Ahoj \n")).isEqualTo("Ahoj")
        val limited = GsecWelcomeMessage.normalizedBody("😀".repeat(1200))!!
        assertThat(limited.codePointCount(0, limited.length)).isEqualTo(1000)
    }

    @Test
    fun `re-post trigger, wait and limit`() {
        val on = GsecWelcomeState(enabled = true, eventID = "\$orig")
        fun trigger(state: GsecWelcomeState? = on, level: Int = 50, joiner: String = "@new:x", join: Long = 2_000, latest: Long? = 1_000) =
            GsecWelcomeRepost.isTrigger(state, level, "@me:x", joiner, join, latest)
        assertThat(trigger()).isTrue()
        assertThat(trigger(latest = null)).isTrue()
        assertThat(trigger(state = GsecWelcomeState.OFF)).isFalse()
        assertThat(trigger(state = null)).isFalse()
        assertThat(trigger(level = 0)).isFalse()
        assertThat(trigger(joiner = "@me:x")).isFalse()
        assertThat(trigger(join = 900)).isFalse()

        assertThat(GsecWelcomeRepost.mayRepostNow(joinTimestamp = 2_000, latestWelcomeTimestamp = 1_000, lastOwnRepostAt = null, now = 10_000)).isTrue()
        // Someone else re-posted during the wait
        assertThat(GsecWelcomeRepost.mayRepostNow(2_000, 2_500, null, 10_000)).isFalse()
        // At most one re-post per room per 10 minutes per device
        assertThat(GsecWelcomeRepost.mayRepostNow(2_000, 1_000, lastOwnRepostAt = 9_000, now = 10_000)).isFalse()
        assertThat(GsecWelcomeRepost.mayRepostNow(2_000, 1_000, lastOwnRepostAt = 0, now = 600_000)).isTrue()

        repeat(100) { assertThat(GsecWelcomeRepost.randomDelayMs(Random(it))).isIn(5_000L..60_000L) }
        assertThat(GsecWelcomeRepost.repost(GsecWelcomeMessage("Ahoj"), "\$orig").json).isEqualTo("""{"body":"Ahoj","repost_of":"${'$'}orig","version":1}""")
        // A re-post of a re-post points to the original
        assertThat(GsecWelcomeRepost.repost(GsecWelcomeMessage("Ahoj", "\$orig"), "\$r1").repostOf).isEqualTo("\$orig")
    }

    @Test
    fun `the new member sees the newest welcome after the own join, once`() {
        val received = listOf(
            GsecReceivedWelcome("\$orig", 100, "old", null),
            GsecReceivedWelcome("\$r1", 2_000, "new", "\$orig"),
            GsecReceivedWelcome("\$r2", 3_000, "newer", "\$orig"),
        )
        assertThat(GsecWelcomeDisplay.pick(received, ownJoinTimestamp = 1_500, dismissed = false)!!.eventID).isEqualTo("\$r2")
        assertThat(GsecWelcomeDisplay.pick(received, ownJoinTimestamp = 5_000, dismissed = false)).isNull()
        assertThat(GsecWelcomeDisplay.pick(received, ownJoinTimestamp = 1_500, dismissed = true)).isNull()
        assertThat(GsecWelcomeDisplay.pick(received, ownJoinTimestamp = null, dismissed = false)).isNull()
    }

    @Test
    fun `members who were in the room when the welcome was set get no card`() {
        val received = listOf(
            GsecReceivedWelcome("\$orig", 300, "original", null),
            GsecReceivedWelcome("\$r1", 900, "re-post for a later join", "\$orig"),
        )
        // joined at 100, welcome set at 300: an existing member (or the admin who set it)
        assertThat(GsecWelcomeDisplay.pick(received, ownJoinTimestamp = 100, dismissed = false, welcomeSetTimestamp = 300)).isNull()
        assertThat(GsecWelcomeDisplay.pick(received, ownJoinTimestamp = 300, dismissed = false, welcomeSetTimestamp = 300)).isNull()
        // joined at 800, after the welcome was set: a new member
        assertThat(GsecWelcomeDisplay.pick(received, ownJoinTimestamp = 800, dismissed = false, welcomeSetTimestamp = 300)!!.eventID).isEqualTo("\$r1")
    }

    @Test
    fun `forwarded text post gets the source and the footer`() {
        val original = GsecJson.obj("""{"msgtype":"m.text","body":"Novinka","m.relates_to":{"rel_type":"m.thread","event_id":"${'$'}x"}}""")!!
        val from = GsecForwardedFrom(eventID = "\$p", roomID = "!c:geopot.eu", via = listOf("geopot.eu"))
        // The spec prints this object with "via" before "version"; with sorted keys (GsecJSON.string) "version" comes first.
        assertThat(from.json).isEqualTo("""{"event_id":"${'$'}p","room_id":"!c:geopot.eu","version":1,"via":["geopot.eu"]}""")
        val link = "https://geopot.eu/r/!c:geopot.eu/\$p?via=geopot.eu"
        val content = GsecForwarding.forwardedContent(original, from, "Novinky", link)
        assertThat(GsecJson.string(content)).isEqualTo(
            """{"body":"Novinka\n\n— Novinky: https://geopot.eu/r/!c:geopot.eu/${'$'}p?via=geopot.eu",""" +
                """"eu.geopot.gsec.forwarded_from":{"event_id":"${'$'}p","room_id":"!c:geopot.eu","version":1,"via":["geopot.eu"]},"msgtype":"m.text"}"""
        )
        assertThat(GsecForwarding.footer("K", "L")).isEqualTo("\n\n— K: L")
        assertThat(GsecForwarding.channelNameFromFooter(GsecJson.str(content["body"]))).isEqualTo("Novinky")
        assertThat(GsecForwarding.channelNameFromFooter("Novinka")).isNull()
        assertThat(GsecForwardedFrom.fromMessageContent(content)).isEqualTo(from)
        assertThat(GsecForwardedFrom.fromMessageContent(original)).isNull()
        assertThat(GsecForwardedFrom.fromMessageContent(GsecJson.obj("""{"eu.geopot.gsec.forwarded_from":{"event_id":"x","room_id":"!c","version":1}}"""))).isNull()
    }

    @Test
    fun `forwarded media keep their body, notices get the footer, edits forward the new text`() {
        val from = GsecForwardedFrom("\$p", "!c:geopot.eu", listOf("geopot.eu"))
        val image = GsecJson.obj("""{"msgtype":"m.image","body":"photo.jpg","file":{"url":"mxc://x/y"}}""")!!
        val forwardedImage = GsecForwarding.forwardedContent(image, from, "K", "L")
        assertThat(GsecJson.str(forwardedImage["body"])).isEqualTo("photo.jpg")
        assertThat(forwardedImage["file"]).isEqualTo(image["file"])
        val notice = GsecJson.obj("""{"msgtype":"m.notice","body":"N"}""")!!
        assertThat(GsecJson.str(GsecForwarding.forwardedContent(notice, from, "K", "L")["body"])).isEqualTo("N\n\n— K: L")

        val edit = GsecJson.obj("""{"msgtype":"m.text","body":"* new","m.new_content":{"msgtype":"m.text","body":"new"}}""")
        val current = GsecForwarding.currentContent(GsecJson.obj("""{"msgtype":"m.text","body":"old"}""")!!, edit)
        assertThat(GsecJson.str(current["body"])).isEqualTo("new")
        assertThat(GsecForwarding.currentContent(image, null)).isEqualTo(image)
        assertThat((GsecForwarding.currentContent(image, edit) as JsonObject)["file"]).isEqualTo(image["file"])
    }
}
