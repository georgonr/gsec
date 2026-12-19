/*
 * GSEC (R-2612, L2-11)
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2a.impl

import com.google.common.truth.Truth.assertThat
import io.element.android.features.gsecl2a.api.R
import io.element.android.features.gsecl2a.impl.organize.GsecFoldersModel
import io.element.android.libraries.gsecl2a.GsecChatInfo
import io.element.android.libraries.gsecl2a.GsecFolder
import io.element.android.libraries.gsecl2a.GsecFolderSet
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Test

class GsecFoldersModelTest {
    private val iosJson = """{"folders":[{"exclude":{"muted":true,"read":false,"room_ids":["!b:geopot.eu"]},"id":"6F0","include":{"channels":false,""" +
        """"direct":false,"groups":true,"room_ids":["!a:geopot.eu"]},"name":"Work","emoji":"💼"}],"version":1}"""

    private val chats = listOf(
        GsecChatInfo(id = "!a:geopot.eu", name = "Alice", kind = GsecChatInfo.Kind.DIRECT),
        GsecChatInfo(id = "!b:geopot.eu", name = "Team", kind = GsecChatInfo.Kind.GROUP),
        GsecChatInfo(id = "!c:geopot.eu", name = "Family", kind = GsecChatInfo.Kind.GROUP, isMuted = true),
        GsecChatInfo(id = "!d:geopot.eu", name = "News", kind = GsecChatInfo.Kind.GROUP, isUnread = true),
        GsecChatInfo(id = "!s:geopot.eu", name = "Saved", kind = GsecChatInfo.Kind.GROUP),
    )

    private fun TestScope.model(persist: suspend (String) -> Boolean = { true }) = GsecFoldersModel(this, persist)

    @Test
    fun `account data from iOS selects the rooms of the folder`() = runTest {
        val model = model()
        model.updateChats(chats)
        model.savedRoomId = "!s:geopot.eu"
        model.applyRemote(iosJson)
        assertThat(model.folders.single().title).isEqualTo("💼 Work")
        assertThat(model.filterRoomIds.value).isNull()
        model.select("6F0")
        // included !a (DM), groups except excluded !b, muted !c, and the Saved room
        assertThat(model.filterRoomIds.value).containsExactly("!a:geopot.eu", "!d:geopot.eu")
        model.select(null)
        assertThat(model.filterRoomIds.value).isNull()
    }

    @Test
    fun `channels are classified and matched by the channel rule`() = runTest {
        val model = model()
        model.updateChats(chats)
        model.applyRemote(GsecFolderSet(folders = listOf(GsecFolder(id = "c", name = "Channels", includeChannels = true))).encoded())
        model.select("c")
        assertThat(model.filterRoomIds.value).isEmpty()
        model.setChannelIds(setOf("!d:geopot.eu"))
        assertThat(model.filterRoomIds.value).containsExactly("!d:geopot.eu")
        assertThat(model.unreadCount(model.folders.single())).isEqualTo(1)
    }

    @Test
    fun `a change is written to the account data and reverted when that fails`() = runTest {
        val written = mutableListOf<String>()
        var ok = true
        val model = model {
            written += it
            ok
        }
        model.save(GsecFolder(id = "x", name = "People", includeDirect = true))
        advanceUntilIdle()
        assertThat(written.single()).isEqualTo(GsecFolderSet(folders = listOf(GsecFolder(id = "x", name = "People", includeDirect = true))).encoded())
        ok = false
        model.delete("x")
        assertThat(model.folders).isEmpty()
        advanceUntilIdle()
        assertThat(model.folders.map { it.id }).containsExactly("x")
        assertThat(model.error.value).isEqualTo(R.string.gsec_folders_save_failed)
    }

    @Test
    fun `remote echoes are ignored while a local write is pending`() = runTest {
        val model = model {
            kotlinx.coroutines.delay(1000)
            true
        }
        model.save(GsecFolder(id = "x", name = "People", includeDirect = true))
        model.applyRemote(null)
        assertThat(model.folders.map { it.id }).containsExactly("x")
        advanceUntilIdle()
        model.applyRemote(null)
        assertThat(model.folders).isEmpty()
    }

    @Test
    fun `a folder set of a newer version is shown but never overwritten`() = runTest {
        val written = mutableListOf<String>()
        val model = model {
            written += it
            true
        }
        model.applyRemote(iosJson.replace("\"version\":1", "\"version\":2"))
        assertThat(model.isReadOnly).isTrue()
        model.delete("6F0")
        advanceUntilIdle()
        assertThat(written).isEmpty()
        assertThat(model.folders).hasSize(1)
        assertThat(model.error.value).isEqualTo(R.string.gsec_folders_read_only)
    }

    @Test
    fun `move and suggestions`() = runTest {
        val model = model()
        model.applyRemote(
            GsecFolderSet(
                folders = listOf(
                    GsecFolder(id = "1", name = "Unread", includeDirect = true),
                    GsecFolder(id = "2", name = "B", includeGroups = true),
                )
            ).encoded()
        )
        model.move(0, 1)
        assertThat(model.folders.map { it.id }).containsExactly("2", "1").inOrder()
        model.move(1, -1)
        assertThat(model.folders.map { it.id }).containsExactly("1", "2").inOrder()
        val suggestions = model.suggestions("Unread", "People", "Groups", "Channels")
        assertThat(suggestions.map { it.name }).containsExactly("People", "Groups", "Channels").inOrder()
        model.addSuggestion(suggestions.first())
        assertThat(model.folders.last().name).isEqualTo("People")
        assertThat(model.folders.last().id).isNotEqualTo("suggested.direct")
    }

    @Test
    fun `selection is dropped when the folder disappears remotely`() = runTest {
        val model = model()
        model.updateChats(chats)
        model.applyRemote(iosJson)
        model.select("6F0")
        model.applyRemote("""{"folders":[],"version":1}""")
        assertThat(model.selectedFolderId.value).isNull()
        assertThat(model.filterRoomIds.value).isNull()
    }
}
