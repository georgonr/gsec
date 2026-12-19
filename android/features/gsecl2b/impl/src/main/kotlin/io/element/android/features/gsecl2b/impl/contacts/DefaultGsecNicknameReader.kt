/*
 * GSEC (R-2701): custom names for the notifications (GsecNicknameReader). The session's live store when its service
 * runs, else the encrypted local copy that DefaultGsecL2bService writes (nicknames-<stem>.json), re-read only when the
 * file changed. No network.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2b.impl.contacts

import android.content.Context
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.SingleIn
import io.element.android.features.gsecl2b.api.GsecNicknameReader
import io.element.android.features.gsecl2b.impl.EncryptedTextFile
import io.element.android.features.gsecl2b.impl.GsecL2bRegistry
import io.element.android.libraries.di.annotations.ApplicationContext
import io.element.android.libraries.matrix.api.core.SessionId
import io.element.android.libraries.matrix.api.core.UserId
import io.element.android.libraries.gsecl2b.contacts.GsecNicknameLocalCopy
import io.element.android.libraries.gsecl2b.contacts.GsecNicknameMap
import timber.log.Timber
import java.util.concurrent.ConcurrentHashMap

@SingleIn(AppScope::class)
@ContributesBinding(AppScope::class)
class DefaultGsecNicknameReader(
    @ApplicationContext private val context: Context,
    private val registry: GsecL2bRegistry,
) : GsecNicknameReader {
    private class Cached(val version: Pair<Long, Long>, val map: GsecNicknameMap)

    private val cache = ConcurrentHashMap<SessionId, Cached>()

    override fun nickname(sessionId: SessionId, userId: UserId): String? {
        registry.session(sessionId)?.let { return it.nicknameStore.nickname(userId.value) }
        return fileMap(sessionId)?.nickname(userId.value)
    }

    private fun fileMap(sessionId: SessionId): GsecNicknameMap? {
        val file = EncryptedTextFile(context, nicknameFileName(sessionId.value))
        if (!file.file.exists()) return null
        val version = file.file.lastModified() to file.file.length()
        cache[sessionId]?.takeIf { it.version == version }?.let { return it.map }
        val map = runCatching { GsecNicknameLocalCopy.decode(file.read())?.map }
            .onFailure { Timber.w(it, "GSEC: custom names not readable for notifications") }
            .getOrNull() ?: return null
        cache[sessionId] = Cached(version, map)
        return map
    }

    companion object {
        /** The same file as DefaultGsecL2bService's local copy. */
        fun nicknameFileName(userId: String) = "nicknames-${EncryptedTextFile.accountStem(userId)}.json"
    }
}
