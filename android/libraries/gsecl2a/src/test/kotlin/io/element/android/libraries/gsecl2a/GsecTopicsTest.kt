/*
 * GSEC (R-2612, L2-04): topic codecs, merge / tab order — same cases and JSON as gsec-ios GsecRooms Tests/TopicTests.swift.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gsecl2a

import com.google.common.truth.Truth.assertThat
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Test

class GsecTopicsTest {
    private fun event(content: JsonObject) = GsecJson.string(buildJsonObject { put("content", content) })
    private fun JsonObject.str(key: String) = (this[key] as? JsonPrimitive)?.content

    @Test
    fun `root has readable body`() {
        val content = GsecTopicCodec.rootContent("  Výlet\ndo Tatier ")
        assertThat(content.str("msgtype")).isEqualTo("m.text")
        assertThat(content.str("body")).isEqualTo("📌 Výlet do Tatier")
        assertThat(GsecJson.string(content))
            .isEqualTo("""{"body":"📌 Výlet do Tatier","eu.geopot.gsec.topic":{"closed":false,"title":"Výlet do Tatier"},"msgtype":"m.text"}""")
        val parsed = GsecTopicCodec.parse(event(content), null)!!
        assertThat(parsed.title).isEqualTo("Výlet do Tatier")
        assertThat(parsed.closed).isFalse()
    }

    @Test
    fun `edit renames and closes`() {
        val root = event(GsecTopicCodec.rootContent("Starý"))
        val edit = GsecTopicCodec.editContent(rootEventID = "\$r", title = "Nový", closed = true)
        assertThat(edit.str("body")).isEqualTo("* 🔒 Nový")
        assertThat(GsecJson.string(edit)).isEqualTo(
            """{"body":"* 🔒 Nový","m.new_content":{"body":"🔒 Nový","eu.geopot.gsec.topic":{"closed":true,"title":"Nový"},"msgtype":"m.text"},""" +
                """"m.relates_to":{"event_id":"${'$'}r","rel_type":"m.replace"},"msgtype":"m.text"}"""
        )
        val parsed = GsecTopicCodec.parse(root, event(edit))!!
        assertThat(parsed).isEqualTo(GsecTopicFields("Nový", true))
        // An edit of a non-topic message doesn't make it a topic
        assertThat(GsecTopicCodec.parse("""{"content":{"msgtype":"m.text","body":"hi"}}""", event(edit))).isNull()
        // Empty titles are not topics; a broken edit falls back to the original
        assertThat(GsecTopicCodec.parse("""{"content":{"eu.geopot.gsec.topic":{"title":"  "}}}""", null)).isNull()
        assertThat(GsecTopicCodec.parse(root, "garbage")).isEqualTo(GsecTopicFields("Starý", false))
        assertThat(GsecTopicCodec.parse(null, null)).isNull()
        assertThat(GsecTopicCodec.normalizedTitle("a".repeat(200)).length).isEqualTo(GsecTopicCodec.MAX_TITLE_LENGTH)
    }

    @Test
    fun `topics state round trip`() {
        val state = GsecTopicsState(enabled = true).settingClosed(true, "\$a").settingClosed(true, "\$b")
        assertThat(state.json).isEqualTo("""{"closed":["${'$'}a","${'$'}b"],"enabled":true}""")
        assertThat(GsecTopicsState.fromJson(state.json)).isEqualTo(state)
        assertThat(state.settingClosed(false, "\$a").closed).containsExactly("\$b")
        assertThat(GsecTopicsState.fromJson("{}")).isEqualTo(GsecTopicsState(enabled = false))
        assertThat(GsecTopicsState.fromJson(null)).isEqualTo(GsecTopicsState(enabled = false))
        assertThat(
            GsecTopicsState.fromJson("""{"enabled":1,"closed":["${'$'}x", 3, "nope"]}""")
        ).isEqualTo(GsecTopicsState(enabled = true, closed = listOf("\$x")))
        assertThat(GsecTopicsState(enabled = false).json).isEqualTo("""{"enabled":false}""")
    }

    @Test
    fun `observation from timeline item`() {
        val root = event(GsecTopicCodec.rootContent("Fotky"))
        val t = 100_000L
        val obs = GsecTopicObservation.parse("\$r", "@a:x", t, root, null, replyCount = 3, latestReplyAt = t + 10_000)
        assertThat(obs).isEqualTo(GsecTopicObservation("\$r", "@a:x", t, "Fotky", false, 3, t + 10_000))
        assertThat(GsecTopicObservation.parse("\$r", "@a:x", t, """{"content":{"body":"x"}}""", null, 0, null)).isNull()
    }

    @Test
    fun `merge keeps known topics and orders tabs`() {
        val t = 1_000_000L
        val cached = listOf(
            GsecTopic("\$old", "Old", senderID = "@a", createdAt = t - 100_000),
            GsecTopic("\$r", "Stale title", senderID = "@a", createdAt = t),
        )
        val observed = listOf(
            GsecTopicObservation("\$r", "@a", t, "Fresh", false, replyCount = 5, latestReplyAt = t + 50_000),
            GsecTopicObservation("\$closed", "@b", t + 500_000, "Done", true),
            GsecTopicObservation("\$admin", "@b", t + 400_000, "Locked", false),
        )
        val merged = GsecTopicMerge.merge(cached, observed, GsecTopicsState(enabled = true, closed = listOf("\$admin")))
        assertThat(merged.map { it.rootEventID }).containsExactly("\$r", "\$old", "\$closed", "\$admin").inOrder()
        assertThat(merged[0].title).isEqualTo("Fresh")
        assertThat(merged[0].replyCount).isEqualTo(5)
        assertThat(merged[3].closedByAdmin && !merged[3].closedByAuthor).isTrue()
        assertThat(merged[2].closedByAuthor).isTrue()
    }
}
