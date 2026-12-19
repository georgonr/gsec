/*
 * GSEC (R-2612, L2-08): checklist codec, fallback body and reaction aggregation — same cases as gsec-ios
 * GsecContent Tests/ChecklistTests.swift.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gsecl2a

import com.google.common.truth.Truth.assertThat
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Test

class GsecChecklistTest {
    @Test
    fun `make normalizes and deduplicates`() {
        val checklist = GsecChecklist.make("  Nákup \n", listOf("  mlieko ", "", "Mlieko", "chlieb\nčerstvý", "x".repeat(300)), allowOthersToAdd = true)!!
        assertThat(checklist.title).isEqualTo("Nákup")
        assertThat(checklist.items.map { it.text }).containsExactly("mlieko", "chlieb čerstvý", "x".repeat(GsecChecklist.MAX_ITEM_LENGTH)).inOrder()
        assertThat(checklist.items.map { it.id }.toSet()).hasSize(3)
        assertThat(checklist.items[0].id).matches("[0-9a-f]{12}")
        assertThat(GsecChecklist.make("x", listOf("  ", ""), allowOthersToAdd = false)).isNull()
        assertThat(GsecChecklist.make("x", (1..80).map { "i$it" }, false)!!.items).hasSize(GsecChecklist.MAX_ITEMS)
    }

    @Test
    fun `round trip through event json`() {
        val checklist =
            GsecChecklist(id = "abc", title = "Výlet <víkend>", items = listOf(GsecChecklist.Item("1", "Stan & spacie vaky")), allowOthersToAdd = false)
        val content = checklist.contentJsonObject
        val event = buildJsonObject {
            put("type", "m.room.message")
            put("sender", "@a:geopot.eu")
            put("content", content)
        }
        assertThat(GsecChecklist.decode(event.toString())).isEqualTo(checklist)
        // content only works too
        assertThat(GsecChecklist.decode(content.toString())).isEqualTo(checklist)
        assertThat(GsecChecklist.decode(checklist.contentJson)).isEqualTo(checklist)
    }

    @Test
    fun `wire format uses snake case and namespaced key`() {
        val checklist = GsecChecklist(id = "abc", title = "T", items = listOf(GsecChecklist.Item("1", "a")), allowOthersToAdd = true)
        assertThat(checklist.extraContentJson)
            .isEqualTo("""{"eu.geopot.gsec.checklist":{"allow_others_to_add":true,"id":"abc","items":[{"id":"1","text":"a"}],"title":"T"}}""")
        val obj = GsecJson.obj(checklist.extraContentJson)!!
        assertThat(obj.keys).containsExactly("eu.geopot.gsec.checklist")
        // iOS-sent content decodes
        val ios = """{"body":"📋 T\n☐ a","eu.geopot.gsec.checklist":{"allow_others_to_add":true,"id":"abc","items":[{"id":"1","text":"a"}],"title":"T"},""" +
            """"format":"org.matrix.custom.html","formatted_body":"<p><strong>📋 T</strong></p><ul><li>☐ a</li></ul>","msgtype":"m.text"}"""
        assertThat(GsecChecklist.decode(ios)).isEqualTo(checklist)
        assertThat(checklist.contentJson).isEqualTo(ios)
    }

    @Test
    fun `readable fallback body`() {
        val checklist = GsecChecklist(
            id = "x",
            title = "Nákup",
            items = listOf(GsecChecklist.Item("1", "mlieko"), GsecChecklist.Item("2", "<b>chlieb</b>")),
            allowOthersToAdd = true,
        )
        assertThat(checklist.body).isEqualTo("📋 Nákup\n☐ mlieko\n☐ <b>chlieb</b>")
        assertThat(checklist.formattedBody).isEqualTo("<p><strong>📋 Nákup</strong></p><ul><li>☐ mlieko</li><li>☐ &lt;b&gt;chlieb&lt;/b&gt;</li></ul>")
        assertThat((checklist.contentJsonObject["msgtype"] as JsonPrimitive).content).isEqualTo("m.text")
        assertThat(GsecChecklist.bodyMayBeChecklist(checklist.body)).isTrue()
        assertThat(GsecChecklist.bodyMayBeChecklist("hello")).isFalse()
        val untitled = GsecChecklist(id = "x", title = "", items = listOf(GsecChecklist.Item("1", "a")), allowOthersToAdd = true)
        assertThat(untitled.body).isEqualTo("☐ a")
    }

    @Test
    fun `rejects foreign or broken content`() {
        assertThat(GsecChecklist.decode(eventJson = null)).isNull()
        assertThat(GsecChecklist.decode("not json")).isNull()
        assertThat(GsecChecklist.decode("""{"content":{"msgtype":"m.text","body":"☐ a"}}""")).isNull()
        assertThat(GsecChecklist.decode("""{"content":{"eu.geopot.gsec.checklist":{"id":"x","items":[]}}}""")).isNull()
        assertThat(GsecChecklist.decode("""{"content":{"eu.geopot.gsec.checklist":"x"}}""")).isNull()
        assertThat(GsecChecklist.decode("""{"content":{"eu.geopot.gsec.checklist":{"items":[{"id":"1","text":"a"}]}}}""")).isNull()
        assertThat(GsecChecklist.decode("""{"content":{"eu.geopot.gsec.checklist":{"id":"x","items":[{"id":"1","text":"a"},{"id":"2"}]}}}""")).isNull()
        // missing optional fields default, duplicates are dropped
        val decoded = GsecChecklist.decode("""{"content":{"eu.geopot.gsec.checklist":{"id":"x","items":[{"id":"1","text":"a"},{"id":"2","text":"A"}]}}}""")!!
        assertThat(decoded.items).hasSize(1)
        assertThat(decoded.allowOthersToAdd).isFalse()
        assertThat(decoded.title).isEmpty()
    }

    private val author = "@author:geopot.eu"
    private val t0 = 1_000_000_000L

    private fun checklist(allowOthers: Boolean) = GsecChecklist(
        id = "c",
        title = "T",
        items = listOf(GsecChecklist.Item("1", "Mlieko"), GsecChecklist.Item("2", "Chlieb")),
        allowOthersToAdd = allowOthers,
    )

    private fun s(user: String, offsetSeconds: Long) = GsecReaction.Sender(user, t0 + offsetSeconds * 1000)

    @Test
    fun `ticks show who and when`() {
        val reactions = listOf(
            GsecReaction("✅ Mlieko", listOf(s("@b:geopot.eu", 20), s("@a:geopot.eu", 10))),
            GsecReaction("👍", listOf(s("@a:geopot.eu", 0))),
        )
        val state = GsecChecklistAggregator.aggregate(checklist(false), author, reactions)
        assertThat(state.items[0].isDone).isTrue()
        assertThat(state.items[0].ticks.map { it.userID }).containsExactly("@a:geopot.eu", "@b:geopot.eu").inOrder()
        assertThat(state.items[0].isTicked("@b:geopot.eu")).isTrue()
        assertThat(state.items[1].isDone).isFalse()
        assertThat(state.doneCount).isEqualTo(1)
        assertThat(state.consumedReactionKeys).containsExactly("✅ Mlieko")
    }

    @Test
    fun `tick matching is case insensitive and ignores unknown items`() {
        val reactions = listOf(GsecReaction("✅ mlieko", listOf(s("@a:geopot.eu", 0))), GsecReaction("✅ Maslo", listOf(s("@a:geopot.eu", 0))))
        val state = GsecChecklistAggregator.aggregate(checklist(false), author, reactions)
        assertThat(state.items[0].isDone).isTrue()
        assertThat(state.consumedReactionKeys).doesNotContain("✅ Maslo")
    }

    @Test
    fun `additions respect the setting`() {
        val reactions = listOf(
            GsecReaction("➕ Maslo", listOf(s("@other:geopot.eu", 5))),
            GsecReaction("➕ Syr", listOf(s(author, 1))),
            GsecReaction("✅ Maslo", listOf(s(author, 9))),
        )
        val closed = GsecChecklistAggregator.aggregate(checklist(false), author, reactions)
        assertThat(closed.items.map { it.text }).containsExactly("Mlieko", "Chlieb", "Syr").inOrder()
        assertThat(closed.items[2].addedBy).isEqualTo(author)
        assertThat(closed.consumedReactionKeys).doesNotContain("➕ Maslo")
        assertThat(closed.consumedReactionKeys).doesNotContain("✅ Maslo")
        assertThat(closed.canAdd("@other:geopot.eu")).isFalse()
        assertThat(closed.canAdd(author)).isTrue()

        val open = GsecChecklistAggregator.aggregate(checklist(true), author, reactions)
        assertThat(open.items.map { it.text }).containsExactly("Mlieko", "Chlieb", "Syr", "Maslo").inOrder()
        assertThat(open.items[3].addedBy).isEqualTo("@other:geopot.eu")
        assertThat(open.items[3].isDone).isTrue()
        assertThat(open.consumedReactionKeys).containsExactly("➕ Maslo", "➕ Syr", "✅ Maslo")
    }

    @Test
    fun `duplicate additions are merged`() {
        val reactions = listOf(
            GsecReaction("➕ mlieko", listOf(s(author, 0))),
            GsecReaction("➕ Vajcia", listOf(s("@x:geopot.eu", 3), s("@y:geopot.eu", 2))),
        )
        val state = GsecChecklistAggregator.aggregate(checklist(true), author, reactions)
        assertThat(state.items.map { it.text }).containsExactly("Mlieko", "Chlieb", "Vajcia").inOrder()
        assertThat(state.items[2].addedBy).isEqualTo("@y:geopot.eu")
        assertThat(state.consumedReactionKeys).contains("➕ mlieko")
    }

    @Test
    fun `add reaction key validation`() {
        val state = GsecChecklistAggregator.aggregate(checklist(false), author, emptyList())
        assertThat(state.addReactionKey("  Maslo ", author)).isEqualTo("➕ Maslo")
        assertThat(state.addReactionKey("mlieko", author)).isNull()
        assertThat(state.addReactionKey("  ", author)).isNull()
        assertThat(state.addReactionKey("Maslo", "@other:geopot.eu")).isNull()
        assertThat(state.items[0].tickKey).isEqualTo("✅ Mlieko")
        assertThat(state.items[0].addKey).isEqualTo("➕ Mlieko")
    }

    @Test
    fun `emoji are not split by the length caps`() {
        val text = GsecChecklist.normalizedItemText("😀".repeat(150))
        assertThat(text.codePointCount(0, text.length)).isEqualTo(GsecChecklist.MAX_ITEM_LENGTH)
        assertThat(text.length).isEqualTo(GsecChecklist.MAX_ITEM_LENGTH * 2)
        assertThat((GsecChecklist.make("t", listOf("a"), true)!!.contentJsonObject["eu.geopot.gsec.checklist"] as JsonObject)["items"])
            .isInstanceOf(JsonArray::class.java)
    }
}
