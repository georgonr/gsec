/*
 * GSEC (R-2612, L2-10, L2-11, L2-12): folder rules and codec, Saved messages record / race resolution / copied
 * contents, no-forwarding codec — same cases and JSON as gsec-ios GsecOrganize Tests/FolderTests.swift and
 * SavedAndNoForwardTests.swift.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gsecl2a

import com.google.common.truth.Truth.assertThat
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Test

class GsecOrganizeTest {
    private val dm = GsecChatInfo("!dm:x", "Anna", GsecChatInfo.Kind.DIRECT)
    private val dmUnread = GsecChatInfo("!dm2:x", "Boss", GsecChatInfo.Kind.DIRECT, isUnread = true)
    private val group = GsecChatInfo("!g:x", "Team", GsecChatInfo.Kind.GROUP, isUnread = true)
    private val mutedGroup = GsecChatInfo("!g2:x", "Family", GsecChatInfo.Kind.GROUP, isMuted = true)
    private val channel = GsecChatInfo("!c:x", "News", GsecChatInfo.Kind.CHANNEL)
    private val saved = GsecChatInfo("!s:x", "Saved", GsecChatInfo.Kind.SAVED)
    private val invite = GsecChatInfo("!i:x", "Invite", GsecChatInfo.Kind.GROUP, isJoined = false)
    private val all = listOf(dm, dmUnread, group, mutedGroup, channel, saved, invite)

    // region folder rules

    @Test
    fun `type rules`() {
        assertThat(GsecFolder(name = "DMs", includeDirect = true).roomIDs(all)).containsExactly("!dm:x", "!dm2:x")
        assertThat(GsecFolder(name = "G", includeGroups = true).roomIDs(all)).containsExactly("!g:x", "!g2:x")
        assertThat(GsecFolder(name = "C", includeChannels = true).roomIDs(all)).containsExactly("!c:x")
    }

    @Test
    fun `saved room and invites only explicitly`() {
        val everything = GsecFolder(name = "E", includeDirect = true, includeGroups = true, includeChannels = true)
        assertThat(everything.contains(saved)).isFalse()
        assertThat(everything.contains(invite)).isFalse()
        assertThat(GsecFolder(name = "S", includedRoomIDs = listOf("!s:x")).contains(saved)).isTrue()
        assertThat(GsecFolder(name = "I", includedRoomIDs = listOf("!i:x")).contains(invite)).isFalse()
    }

    @Test
    fun `explicit include and exclude win`() {
        val work = GsecFolder(name = "Work", includedRoomIDs = listOf("!dm2:x"), includeGroups = true, excludedRoomIDs = listOf("!g2:x"))
        assertThat(work.roomIDs(all)).containsExactly("!dm2:x", "!g:x")
        val both = GsecFolder(name = "B", includedRoomIDs = listOf("!dm:x"), excludedRoomIDs = listOf("!dm:x"))
        assertThat(both.roomIDs(all)).isEmpty()
    }

    @Test
    fun `exclude read and muted apply to all candidates`() {
        val unread = GsecFolder(name = "U", includedRoomIDs = listOf("!dm:x"), includeGroups = true, excludeRead = true)
        assertThat(unread.roomIDs(all)).containsExactly("!g:x")
        val notMuted = GsecFolder(name = "M", includeGroups = true, excludeMuted = true)
        assertThat(notMuted.roomIDs(all)).containsExactly("!g:x")
    }

    @Test
    fun validity() {
        assertThat(GsecFolder(name = "  ", includeDirect = true).isValid).isFalse()
        assertThat(GsecFolder(name = "Empty").isValid).isFalse()
        assertThat(GsecFolder(name = "One", includedRoomIDs = listOf("!a:x")).isValid).isTrue()
        assertThat(GsecFolder(name = "Work", emoji = "💼").title).isEqualTo("💼 Work")
        assertThat(GsecFolder(name = "Work").title).isEqualTo("Work")
    }

    // endregion

    // region folder codec

    @Test
    fun `folder round trip`() {
        val set = GsecFolderSet(
            folders = listOf(
                GsecFolder(
                    id = "a",
                    name = "Work",
                    emoji = "💼",
                    includedRoomIDs = listOf("!1:x"),
                    includeGroups = true,
                    excludedRoomIDs = listOf("!2:x"),
                    excludeMuted = true,
                ),
                GsecFolder(id = "b", name = "Unread", includeDirect = true, includeChannels = true, excludeRead = true),
            )
        )
        val json = set.encoded()
        assertThat(GsecFolderSet.decode(json)).isEqualTo(set)
        assertThat(GsecFolderSet.decode(json)!!.folders.map { it.id }).containsExactly("a", "b").inOrder()
        assertThat(GsecFolderSet.decode(json)!!.encoded()).isEqualTo(json)
    }

    @Test
    fun `folder wire format`() {
        val json = GsecFolderSet(folders = listOf(GsecFolder(id = "a", name = "W", includedRoomIDs = listOf("!1:x"), includeGroups = true))).encoded()
        assertThat(json).isEqualTo(
            """{"folders":[{"exclude":{"muted":false,"read":false,"room_ids":[]},"id":"a",""" +
                """"include":{"channels":false,"direct":false,"groups":true,"room_ids":["!1:x"]},"name":"W"}],"version":1}"""
        )
        val obj = GsecJson.obj(json)!!
        val folder = (obj["folders"] as JsonArray).first() as JsonObject
        assertThat(folder.keys).containsExactly("id", "name", "include", "exclude")
        assertThat(GsecFolder(name = "x").id).matches("[0-9A-F-]{36}")
    }

    @Test
    fun `tolerant decoding`() {
        val json = """
            {"version":1,"extra":true,"folders":[
              {"id":"a","name":"A","include":{"room_ids":["!1:x","!1:x","not-a-room",5],"direct":1},"future":"x"},
              {"id":"a","name":"Duplicate"},
              {"name":"No id"},
              "garbage",
              {"id":"b","name":"B","emoji":""}
            ]}
        """.trimIndent()
        val set = GsecFolderSet.decode(json)!!
        assertThat(set.folders.map { it.id }).containsExactly("a", "b").inOrder()
        assertThat(set.folders[0].includedRoomIDs).containsExactly("!1:x")
        assertThat(set.folders[0].includeDirect).isTrue()
        assertThat(set.folders[1].emoji).isNull()
        assertThat(set.isReadOnly).isFalse()
    }

    @Test
    fun `newer version is read only`() {
        val set = GsecFolderSet.decode("""{"version":2,"folders":[{"id":"a","name":"A"}]}""")!!
        assertThat(set.isReadOnly).isTrue()
        assertThat(set.folders).hasSize(1)
        assertThat(set.encoded()).contains("\"version\":2")
    }

    @Test
    fun `invalid documents`() {
        assertThat(GsecFolderSet.decode("nope")).isNull()
        assertThat(GsecFolderSet.decode("""{"version":1}""")).isNull()
        assertThat(GsecFolderSet.decode(null)).isNull()
    }

    @Test
    fun editing() {
        var set = GsecFolderSet(folders = listOf("a", "b", "c").map { GsecFolder(id = it, name = it, includeDirect = true) })
        set = set.move(listOf(0), 3)
        assertThat(set.folders.map { it.id }).containsExactly("b", "c", "a").inOrder()
        set = set.move(listOf(2), 0)
        assertThat(set.folders.map { it.id }).containsExactly("a", "b", "c").inOrder()
        set = set.upsert(GsecFolder(id = "b", name = "B2", includeDirect = true))
        assertThat(set.folders[1].name).isEqualTo("B2")
        set = set.delete("a")
        assertThat(set.folders.map { it.id }).containsExactly("b", "c").inOrder()
        set = set.copy(folders = listOf(set.folders[0].copy(includedRoomIDs = listOf("!gone:x", "!here:x"))) + set.folders.drop(1))
        set = set.prune(setOf("!gone:x"))
        assertThat(set.folders[0].includedRoomIDs).containsExactly("!here:x")

        var full = GsecFolderSet(folders = (0 until GsecFolderSet.MAXIMUM_FOLDER_COUNT).map { GsecFolder(id = "$it", name = "$it", includeDirect = true) })
        full = full.upsert(GsecFolder(id = "extra", name = "x", includeDirect = true))
        assertThat(full.folders).hasSize(GsecFolderSet.MAXIMUM_FOLDER_COUNT)
    }

    // endregion

    // region saved messages

    @Test
    fun `saved record round trip`() {
        val record = GsecSavedMessagesRecord("!s:geopot.eu", 1_764_000_000_000)
        val json = record.encoded()
        assertThat(json).isEqualTo("""{"created_ts":1764000000000,"room_id":"!s:geopot.eu","version":1}""")
        assertThat(GsecSavedMessagesRecord.decode(json)).isEqualTo(record)
    }

    @Test
    fun `invalid saved records`() {
        assertThat(GsecSavedMessagesRecord.decode(null)).isNull()
        assertThat(GsecSavedMessagesRecord.decode("{}")).isNull()
        assertThat(GsecSavedMessagesRecord.decode("garbage")).isNull()
        assertThat(GsecSavedMessagesRecord.decode("""{"room_id":"#alias:x"}""")).isNull()
        assertThat(GsecSavedMessagesRecord.decode("""{"room_id":"!a:x"}""")!!.createdTimestamp).isEqualTo(0)
    }

    @Test
    fun `oldest wins then smaller id`() {
        val a = GsecSavedMessagesRecord("!b:x", 100)
        val b = GsecSavedMessagesRecord("!a:x", 200)
        assertThat(GsecSavedMessagesRecord.winner(a, b)).isEqualTo(a)
        assertThat(GsecSavedMessagesRecord.winner(b, a)).isEqualTo(a)
        val c = GsecSavedMessagesRecord("!a:x", 100)
        assertThat(GsecSavedMessagesRecord.winner(a, c)).isEqualTo(c)
        assertThat(GsecSavedMessagesRecord.winner(c, a)).isEqualTo(c)
    }

    @Test
    fun resolution() {
        val older = GsecSavedMessagesRecord("!old:x", 100)
        val newer = GsecSavedMessagesRecord("!new:x", 200)
        assertThat(GsecSavedMessagesResolution.resolve(null, null)).isEqualTo(GsecSavedMessagesResolution.Create)
        assertThat(GsecSavedMessagesResolution.resolve(older, null)).isEqualTo(GsecSavedMessagesResolution.Use(older))
        assertThat(GsecSavedMessagesResolution.resolve(null, newer)).isEqualTo(GsecSavedMessagesResolution.UseAndWrite(newer))
        assertThat(GsecSavedMessagesResolution.resolve(older, older)).isEqualTo(GsecSavedMessagesResolution.Use(older))
        assertThat(GsecSavedMessagesResolution.resolve(older, newer)).isEqualTo(GsecSavedMessagesResolution.Use(older))
        assertThat(GsecSavedMessagesResolution.resolve(newer, older)).isEqualTo(GsecSavedMessagesResolution.UseAndWrite(older))
        assertThat(GsecSavedMessagesResolution.Create.recordOrNull).isNull()
    }

    @Test
    fun `both devices converge`() {
        val a = GsecSavedMessagesRecord("!a:x", 100)
        val b = GsecSavedMessagesRecord("!b:x", 150)
        for (firstWriter in listOf(a, b)) {
            var server: GsecSavedMessagesRecord? = firstWriter
            repeat(3) {
                for (local in listOf(a, b)) {
                    val resolution = GsecSavedMessagesResolution.resolve(server, local)
                    if (resolution is GsecSavedMessagesResolution.UseAndWrite) server = resolution.record
                }
            }
            assertThat(server).isEqualTo(a)
        }
    }

    private val source = GsecSavedMessageSource("!r:x", "Team", "\$e", "@anna:x", "Anna", 1_764_331_200_000)

    @Test
    fun `quote has readable fallback body`() {
        val attribution = "${source.displaySender} · ${source.roomName} · Nov 28, 2026, 12:00 PM"
        val content = GsecSavedMessageContent.quote("Hello <b>\n\nsecond", source, attribution)
        assertThat((content["msgtype"] as JsonPrimitive).content).isEqualTo("m.text")
        assertThat((content["body"] as JsonPrimitive).content).startsWith("> Hello <b>\n>\n> second\n\n— Anna · Team · ")
        assertThat((content["formatted_body"] as JsonPrimitive).content).startsWith("<blockquote>Hello &lt;b&gt;<br><br>second</blockquote><p>— Anna · Team · ")
        assertThat((content["format"] as JsonPrimitive).content).isEqualTo("org.matrix.custom.html")
        val meta = content[GsecSavedMessageContent.SOURCE_KEY] as JsonObject
        assertThat((meta["room_id"] as JsonPrimitive).content).isEqualTo("!r:x")
        assertThat((meta["event_id"] as JsonPrimitive).content).isEqualTo("\$e")
        assertThat((meta["origin_server_ts"] as JsonPrimitive).long).isEqualTo(1_764_331_200_000)
        assertThat(GsecSavedMessageContent.json(content)).contains(""""msgtype":"m.text"""")
    }

    @Test
    fun `media attribution is a notice`() {
        val content = GsecSavedMessageContent.mediaAttribution(source, "Anna · Team · x")
        assertThat((content["msgtype"] as JsonPrimitive).content).isEqualTo("m.notice")
        assertThat((content["body"] as JsonPrimitive).content).startsWith("↑ Anna · Team · ")
        assertThat(source.copy(eventID = null).metadata.keys).containsExactly("room_id", "sender", "origin_server_ts")
    }

    @Test
    fun `sender id when no name`() {
        assertThat(source.copy(senderName = "").displaySender).isEqualTo("@anna:x")
    }

    // endregion

    // region no forwarding

    @Test
    fun `no forward codec`() {
        assertThat(GsecNoForwardContent.isEnabled("""{"enabled":true}""")).isTrue()
        assertThat(GsecNoForwardContent.isEnabled("""{"enabled":1}""")).isTrue()
        assertThat(GsecNoForwardContent.isEnabled("""{"enabled":false}""")).isFalse()
        assertThat(GsecNoForwardContent.isEnabled("{}")).isFalse()
        assertThat(GsecNoForwardContent.isEnabled(json = null)).isFalse()
        assertThat(GsecNoForwardContent.isEnabled("garbage")).isFalse()
        assertThat(GsecNoForwardContent.isEnabled("""{"enabled":"true"}""")).isFalse()
        for (enabled in listOf(true, false)) {
            assertThat(GsecNoForwardContent.isEnabled(GsecNoForwardContent.json(enabled))).isEqualTo(enabled)
        }
    }

    @Test
    fun `no forward policy`() {
        for (action in GsecRestrictedAction.entries) {
            assertThat(GsecNoForwardPolicy.isAllowed(action, noForward = true)).isFalse()
            assertThat(GsecNoForwardPolicy.isAllowed(action, noForward = false)).isTrue()
        }
    }

    // endregion
}
