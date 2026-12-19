/*
 * GSEC (R-2612, L2-19): custom contact names — the map, its per-entry merge rule and input validation. Port of iOS
 * GsecContacts/Model/GsecNicknames.swift.
 *
 * Every entry carries the time (ms since 1970) of the edit that produced it. "Restore original name" is an entry without
 * a name (a tombstone), so that a removal made on one device wins over an older name on another device. Merging keeps,
 * per user, the entry with the newer timestamp (ties: a name wins over a tombstone, then the larger name) — commutative,
 * associative and idempotent, so every device converges on the same map whatever order the snapshots arrive in.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gsecl2b.contacts

data class GsecNicknameEntry(
    /** The custom name; null = the user restored the original name. */
    val name: String?,
    /** When this entry was edited (ms since 1970). */
    val timestamp: Long,
) {
    companion object {
        fun winner(lhs: GsecNicknameEntry, rhs: GsecNicknameEntry): GsecNicknameEntry {
            if (lhs.timestamp != rhs.timestamp) return if (lhs.timestamp > rhs.timestamp) lhs else rhs
            val l = lhs.name
            val r = rhs.name
            return when {
                l == null && r == null -> lhs
                r == null -> lhs
                l == null -> rhs
                else -> if (l >= r) lhs else rhs
            }
        }
    }
}

class GsecNicknameMap(entries: Map<String, GsecNicknameEntry> = emptyMap()) {
    /** Matrix user ID → entry (incl. tombstones). */
    val entries: Map<String, GsecNicknameEntry> = entries.filterKeys(::isUserId)

    /** The custom names in effect (tombstones left out). */
    val names: Map<String, String> get() = entries.mapNotNull { (k, v) -> v.name?.let { k to it } }.toMap()

    fun nickname(userId: String): String? = entries[userId]?.name

    /** The newest edit in the map (0 when empty). */
    val updatedTimestamp: Long get() = entries.values.maxOfOrNull { it.timestamp } ?: 0L

    /**
     * Sets (or, with null / blank, restores) a name. The timestamp is bumped past the current entry so that a local edit
     * always wins over what this device already knows, even with a skewed clock.
     */
    fun set(name: String?, userId: String, now: Long): GsecNicknameMap {
        if (!isUserId(userId)) return this
        val cleaned = name?.let(GsecNicknameValidation::normalized)
        val timestamp = maxOf(now, (entries[userId]?.timestamp ?: 0L) + 1)
        return GsecNicknameMap(entries + (userId to GsecNicknameEntry(cleaned, timestamp)))
    }

    fun merged(other: GsecNicknameMap): GsecNicknameMap {
        val result = entries.toMutableMap()
        for ((userId, entry) in other.entries) {
            result[userId] = result[userId]?.let { GsecNicknameEntry.winner(it, entry) } ?: entry
        }
        return GsecNicknameMap(result)
    }

    /** True when `this` has something [other] lacks or has older — publishing `this` would teach [other] news. */
    fun hasNews(other: GsecNicknameMap): Boolean = other.merged(this) != other

    override fun equals(other: Any?): Boolean = other is GsecNicknameMap && other.entries == entries
    override fun hashCode(): Int = entries.hashCode()
    override fun toString(): String = "GsecNicknameMap(${entries.size} entries)"

    companion object {
        val EMPTY = GsecNicknameMap()

        fun isUserId(value: String): Boolean = value.startsWith("@") && value.contains(":") && value.length <= 255
    }
}

object GsecNicknameValidation {
    const val MAX_LENGTH = 64

    /** Trimmed, whitespace runs collapsed, control characters removed; null when nothing is left. */
    fun normalized(input: String): String? {
        val withoutControls = buildString {
            var i = 0
            while (i < input.length) {
                val cp = input.codePointAt(i)
                val type = Character.getType(cp)
                val isControl = type == Character.CONTROL.toInt() || type == Character.FORMAT.toInt()
                // Like iOS CharacterSet.controlCharacters: \n and \t are removed too, before splitting on spaces.
                if (!isControl) appendCodePoint(cp)
                i += Character.charCount(cp)
            }
        }
        val collapsed = splitOnSpaces(withoutControls).joinToString(" ")
        if (collapsed.isEmpty()) return null
        return prefixCodePoints(collapsed, MAX_LENGTH)
    }

    fun isTooLong(input: String): Boolean {
        val trimmed = splitOnSpaces(input).joinToString(" ")
        return trimmed.codePointCount(0, trimmed.length) > MAX_LENGTH
    }

    private fun isSpace(cp: Int) = Character.isWhitespace(cp) || Character.isSpaceChar(cp)

    private fun splitOnSpaces(text: String): List<String> {
        val words = mutableListOf<String>()
        val current = StringBuilder()
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            if (isSpace(cp)) {
                if (current.isNotEmpty()) words += current.toString()
                current.clear()
            } else {
                current.appendCodePoint(cp)
            }
            i += Character.charCount(cp)
        }
        if (current.isNotEmpty()) words += current.toString()
        return words
    }

    private fun prefixCodePoints(text: String, max: Int): String {
        if (text.codePointCount(0, text.length) <= max) return text
        return text.substring(0, text.offsetByCodePoints(0, max))
    }
}

/** Resolution rules (pure). Precedence: my custom name > the name the person chose > the Matrix ID. */
object GsecNameResolver {
    fun personName(userId: String, displayName: String?, nicknames: GsecNicknameMap): String {
        nicknames.nickname(userId)?.let { return it }
        if (!displayName.isNullOrEmpty()) return displayName
        return userId
    }

    /** The other person of a 1:1 DM (null for groups and DMs with several people). */
    fun directPartner(isDm: Boolean, heroIds: List<String>): String? =
        if (isDm && heroIds.size == 1) heroIds[0] else null

    /**
     * A room's shown name: a room name set explicitly always wins (everybody chose it); a 1:1 DM without one shows my
     * custom name of the other person; otherwise the SDK's computed name.
     */
    fun roomName(isDm: Boolean, rawName: String?, heroIds: List<String>, computedName: String?, nicknames: GsecNicknameMap): String? {
        if (rawName != null && rawName.isNotBlank()) return computedName ?: rawName
        val partner = directPartner(isDm, heroIds) ?: return computedName
        return nicknames.nickname(partner) ?: computedName
    }

    /** Case and diacritics insensitive substring match. */
    fun matches(name: String, query: String): Boolean {
        val q = query.trim()
        if (q.isEmpty()) return false
        return io.element.android.libraries.gsecl2b.search.TextNormalizer.fold(name)
            .contains(io.element.android.libraries.gsecl2b.search.TextNormalizer.fold(q))
    }
}
