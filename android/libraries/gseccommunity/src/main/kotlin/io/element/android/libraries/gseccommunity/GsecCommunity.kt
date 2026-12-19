/*
 * GSEC (R-2701): gsec communities — a community is a Matrix space with an announcements channel.
 *
 *   createRoom  m.space, preset private_chat, visibility private (never in the room directory), not encrypted (a space
 *               carries no messages), join rule public ("anyone with the link") or knock ("join on approval"),
 *               history shared, only PL 100 changes anything; `invite` 0 for public, 100 for knock
 *   state       eu.geopot.gsec.community (space, "")      {"announcements":"!a:geopot.eu","version":1}
 *   state       m.space.child (space, child ID)            {"order":"0","suggested":true,"via":["geopot.eu"]} / {"via":["geopot.eu"]}
 *   state       m.space.parent (child, space ID)           {"canonical":true,"via":["geopot.eu"]}
 *   removal     an empty content {} for the child (and the parent when allowed)
 *   join rules  restricted to the space: {"allow":[{"room_id":"!s","type":"m.room_membership"}],"join_rule":"restricted"}
 *
 * State events are not encrypted, so they carry only flags and IDs (names, descriptions and icons are the standard
 * Matrix room name / topic / avatar, as for every group).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccommunity

import io.element.android.libraries.gsecl2a.GsecJson
import io.element.android.libraries.gsecl2a.GsecRoomsText
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject

object GsecCommunityEventType {
    const val COMMUNITY = "eu.geopot.gsec.community"
    const val SPACE_CHILD = "m.space.child"
    const val SPACE_PARENT = "m.space.parent"
    const val JOIN_RULES = "m.room.join_rules"
    const val HISTORY_VISIBILITY = "m.room.history_visibility"
    const val POWER_LEVELS = "m.room.power_levels"
    const val AVATAR = "m.room.avatar"
    const val SPACE_ROOM_TYPE = "m.space"
}

/** The server name for `via`: the one of the user's own ID (normally geopot.eu). */
fun gsecViaFor(userID: String): List<String> = listOf(GsecRoomsText.serverName(userID) ?: "geopot.eu")

private fun jsonStrings(values: List<String>): JsonArray = JsonArray(values.map { JsonPrimitive(it) })

/** `eu.geopot.gsec.community` in the space: which room is the announcements channel. */
data class GsecCommunityState(
    val announcementsRoomID: String?,
    val version: Int = CURRENT_VERSION,
) {
    val content: JsonObject
        get() = buildJsonObject {
            announcementsRoomID?.let { put("announcements", it) }
            put("version", version)
        }

    val json: String get() = GsecJson.string(content)

    companion object {
        const val CURRENT_VERSION = 1

        /** An empty content (state "removed") or junk is not a community. Newer versions stay readable. */
        fun fromContent(content: JsonObject): GsecCommunityState? {
            val version = GsecJson.int(content["version"])?.takeIf { it >= 1 } ?: return null
            return GsecCommunityState(
                announcementsRoomID = GsecJson.str(content["announcements"])?.takeIf { it.startsWith("!") },
                version = version,
            )
        }

        fun fromJson(json: String?): GsecCommunityState? = GsecJson.obj(json)?.let(::fromContent)
    }
}

/** `m.space.child` in the space, state key = the child's room ID. */
data class GsecSpaceChild(
    val via: List<String>,
    val order: String? = null,
    val suggested: Boolean = false,
) {
    /** `suggested` is written only when true and `order` only when set, as in the spec examples. */
    val content: JsonObject
        get() = buildJsonObject {
            order?.let { put("order", it) }
            if (suggested) put("suggested", true)
            put("via", jsonStrings(via))
        }

    val json: String get() = GsecJson.string(content)

    companion object {
        /** A child without `via` (the empty content {} included) is not a child any more (Matrix spec). */
        fun fromContent(content: JsonObject): GsecSpaceChild? {
            val via = GsecJson.stringsIn(content["via"]).filter { it.isNotEmpty() }
            if (via.isEmpty()) return null
            return GsecSpaceChild(
                via = via,
                order = GsecJson.str(content["order"]),
                suggested = GsecJson.bool(content["suggested"]) ?: false,
            )
        }

        fun fromJson(json: String?): GsecSpaceChild? = GsecJson.obj(json)?.let(::fromContent)

        /** The announcements channel: first and suggested. */
        fun announcements(via: List<String>) = GsecSpaceChild(via = via, order = "0", suggested = true)
    }
}

/** `m.space.parent` in the child room, state key = the space ID. */
data class GsecSpaceParent(val via: List<String>, val canonical: Boolean = true) {
    val content: JsonObject
        get() = buildJsonObject {
            put("canonical", canonical)
            put("via", jsonStrings(via))
        }

    val json: String get() = GsecJson.string(content)

    companion object {
        fun fromContent(content: JsonObject): GsecSpaceParent? {
            val via = GsecJson.stringsIn(content["via"]).filter { it.isNotEmpty() }
            if (via.isEmpty()) return null
            return GsecSpaceParent(via = via, canonical = GsecJson.bool(content["canonical"]) ?: false)
        }

        fun fromJson(json: String?): GsecSpaceParent? = GsecJson.obj(json)?.let(::fromContent)
    }
}

/** What removes a child (and its parent link): an empty content. */
object GsecSpaceLink {
    const val REMOVED_JSON = "{}"
}

/** `m.room.join_rules` contents gsec writes and reads. */
sealed interface GsecJoinRule {
    data object Public : GsecJoinRule
    data object Invite : GsecJoinRule
    data object Knock : GsecJoinRule

    /** Members of any of [roomIDs] may join (MSC3083). */
    data class Restricted(val roomIDs: List<String>) : GsecJoinRule

    /** Members of [roomIDs] may join, others may knock (MSC3787). */
    data class KnockRestricted(val roomIDs: List<String>) : GsecJoinRule
    data class Other(val name: String) : GsecJoinRule

    val content: JsonObject
        get() = when (this) {
            Public -> buildJsonObject { put("join_rule", "public") }
            Invite -> buildJsonObject { put("join_rule", "invite") }
            Knock -> buildJsonObject { put("join_rule", "knock") }
            is Restricted -> restricted("restricted", roomIDs)
            is KnockRestricted -> restricted("knock_restricted", roomIDs)
            is Other -> buildJsonObject { put("join_rule", name) }
        }

    val json: String get() = GsecJson.string(content)

    /** Whether someone who is not a member asks to join instead of joining. */
    val needsApproval: Boolean get() = this == Knock

    companion object {
        fun restrictedTo(spaceID: String) = Restricted(listOf(spaceID))

        private fun restricted(rule: String, roomIDs: List<String>) = buildJsonObject {
            putJsonArray("allow") {
                roomIDs.forEach { id ->
                    add(
                        buildJsonObject {
                            put("room_id", id)
                            put("type", "m.room_membership")
                        }
                    )
                }
            }
            put("join_rule", rule)
        }

        fun fromContent(content: JsonObject): GsecJoinRule? {
            val rule = GsecJson.str(content["join_rule"]) ?: return null
            val allowed = (content["allow"] as? JsonArray).orEmpty().mapNotNull { entry ->
                val obj = entry as? JsonObject ?: return@mapNotNull null
                if (GsecJson.str(obj["type"]) != "m.room_membership") return@mapNotNull null
                GsecJson.str(obj["room_id"])
            }
            return when (rule) {
                "public" -> Public
                "invite" -> Invite
                "knock" -> Knock
                "restricted" -> Restricted(allowed)
                "knock_restricted" -> KnockRestricted(allowed)
                else -> Other(rule)
            }
        }

        fun fromJson(json: String?): GsecJoinRule? = GsecJson.obj(json)?.let(::fromContent)
    }
}

enum class GsecCommunityAccess {
    /** "Anyone with the link" — join rule `public` (the space is still not in the room directory). */
    ANYONE_WITH_LINK,

    /** "Join on approval" — join rule `knock`. */
    ON_APPROVAL,
}

data class GsecCommunityCreationRequest(
    val name: String,
    val description: String = "",
    val access: GsecCommunityAccess = GsecCommunityAccess.ANYONE_WITH_LINK,
    val creatorUserID: String,
    /** The uploaded icon (mxc://…), null = none. */
    val avatarUrl: String? = null,
) {
    val trimmedName: String get() = name.trim()
    val via: List<String> get() = gsecViaFor(creatorUserID)
}

object GsecCommunitySpecs {
    const val ADMIN_LEVEL = 100

    fun isValid(request: GsecCommunityCreationRequest): Boolean = request.trimmedName.isNotEmpty()

    /** The `POST /createRoom` body of the space (spec R-2701 A, keys sorted). */
    fun createSpaceBody(request: GsecCommunityCreationRequest): JsonObject {
        val isPublic = request.access == GsecCommunityAccess.ANYONE_WITH_LINK
        val joinRule = if (isPublic) GsecJoinRule.Public else GsecJoinRule.Knock
        val description = request.description.trim()
        val body = buildJsonObject {
            putJsonObject("creation_content") { put("type", GsecCommunityEventType.SPACE_ROOM_TYPE) }
            put(
                "initial_state",
                buildJsonArray {
                    add(stateEvent(GsecCommunityEventType.JOIN_RULES, joinRule.content))
                    add(stateEvent(GsecCommunityEventType.HISTORY_VISIBILITY, buildJsonObject { put("history_visibility", "shared") }))
                    request.avatarUrl?.let { url -> add(stateEvent(GsecCommunityEventType.AVATAR, buildJsonObject { put("url", url) })) }
                },
            )
            put("name", request.trimmedName)
            putJsonObject("power_level_content_override") {
                put("ban", ADMIN_LEVEL)
                put("events_default", ADMIN_LEVEL)
                put("invite", if (isPublic) 0 else ADMIN_LEVEL)
                put("kick", ADMIN_LEVEL)
                put("redact", ADMIN_LEVEL)
                put("state_default", ADMIN_LEVEL)
                // GSEC (R-2701): no "users" — room version 12 (the geopot.eu default) rejects the creator in
                // content.users ("Creator … must not appear in content.users"); without the key the server's default
                // keeps the creator at 100 (v1–v11) or makes them the privileged creator (v12).
            }
            put("preset", "private_chat")
            if (description.isNotEmpty()) put("topic", description)
            put("visibility", "private")
        }
        return GsecJson.sorted(body) as JsonObject
    }

    private fun stateEvent(type: String, content: JsonObject) = buildJsonObject {
        put("content", content)
        put("state_key", "")
        put("type", type)
    }
}

/**
 * The power levels the community features read and change (`m.room.power_levels` content). [creators]: the room's
 * creators in room version 12, who outrank everybody and are not listed in `users`.
 */
data class GsecPowerLevels(val content: JsonObject, val creators: Set<String> = emptySet()) {
    val usersDefault: Int get() = GsecJson.int(content["users_default"]) ?: 0
    private val stateDefault: Int get() = GsecJson.int(content["state_default"]) ?: 50
    private val users: JsonObject get() = content["users"] as? JsonObject ?: JsonObject(emptyMap())
    private val events: JsonObject get() = content["events"] as? JsonObject ?: JsonObject(emptyMap())

    fun userLevel(userID: String): Int = if (userID in creators) CREATOR_LEVEL else GsecJson.int(users[userID]) ?: usersDefault
    val kickLevel: Int get() = GsecJson.int(content["kick"]) ?: 50
    val inviteLevel: Int get() = GsecJson.int(content["invite"]) ?: 0

    fun stateLevel(type: String): Int = GsecJson.int(events[type]) ?: stateDefault

    /** Users with at least [level] (the community admins: 100). */
    fun usersWithLevel(level: Int): List<String> = users.keys.filter { userLevel(it) >= level }.sorted()

    /**
     * Whether [actor] may set [target]'s level to [newLevel]: they may change the power levels, the new level is not
     * above their own, and the target's current level is below theirs (or the target is themselves).
     */
    fun canSetLevel(actor: String, target: String, newLevel: Int): Boolean {
        val own = userLevel(actor)
        if (own < stateLevel(GsecCommunityEventType.POWER_LEVELS)) return false
        if (newLevel > own) return false
        val current = userLevel(target)
        return target == actor || current < own || current == newLevel
    }

    fun canKick(actor: String, target: String): Boolean = actor != target && userLevel(actor) >= kickLevel && userLevel(target) < userLevel(actor)

    /** The content with [target] at [level] (an explicit entry, also for 0). */
    fun settingLevel(target: String, level: Int): GsecPowerLevels {
        val newUsers = JsonObject(users + (target to JsonPrimitive(level)))
        return copy(content = JsonObject(content + ("users" to newUsers)))
    }

    val json: String get() = GsecJson.string(content)

    companion object {
        /** Above every power level a `users` entry can give. */
        const val CREATOR_LEVEL = Int.MAX_VALUE

        fun fromJson(json: String?): GsecPowerLevels? = GsecJson.obj(json)?.let(::GsecPowerLevels)
    }
}

/** A child of a community as the community screen lists it. */
object GsecCommunityOrdering {
    /** Announcements first, then the joined children, then the others; otherwise the hierarchy order is kept. */
    fun <T> order(children: List<T>, announcementsRoomID: String?, roomID: (T) -> String, isJoined: (T) -> Boolean): List<T> {
        val announcements = children.filter { announcementsRoomID != null && roomID(it) == announcementsRoomID }
        val rest = children.filterNot { announcementsRoomID != null && roomID(it) == announcementsRoomID }
        return announcements + rest.filter(isJoined) + rest.filterNot(isJoined)
    }

    /**
     * The community a room belongs to: the joined space that lists it as a child, else the one in its canonical
     * `m.space.parent`. [childrenBySpace] holds the joined spaces only. Several listing spaces → the smallest ID
     * (stable on every device).
     */
    fun communityOf(roomID: String, childrenBySpace: Map<String, Set<String>>, canonicalParent: String?): String? {
        childrenBySpace.filterValues { roomID in it }.keys.minOrNull()?.let { return it }
        return canonicalParent?.takeIf { it in childrenBySpace.keys }
    }
}

/** One room of "Remove from community". */
data class GsecRemovalTarget(
    val roomID: String,
    /** The member's membership there: join, invite, knock (others need no kick). */
    val membership: String?,
    val canKick: Boolean,
)

object GsecCommunityRemoval {
    private val kickable = setOf("join", "invite", "knock")

    /** Rooms to kick the member from (children first, the space last) and the ones that fail for lack of power. */
    fun plan(children: List<GsecRemovalTarget>, space: GsecRemovalTarget): Pair<List<String>, List<String>> {
        val relevant = (children + space).filter { it.membership in kickable }
        val kick = relevant.filter { it.canKick }.map { it.roomID }
        val failed = relevant.filterNot { it.canKick }.map { it.roomID }
        return kick to failed
    }
}
