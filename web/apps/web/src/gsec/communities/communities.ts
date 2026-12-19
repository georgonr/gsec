/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

/**
 * GSEC (R-2701, part A): communities — a community is a standard Matrix space (`m.space`), shared spec R-2701 v1.
 *
 *   space            no encryption (a space carries no messages), not in the room directory, join rule `public`
 *                    ("anyone with the link") or `knock` ("join on approval"), only PL 100 (the admins) change state
 *   announcements    a gsec channel (L2-02) restricted to the space members, linked as the first suggested child
 *   `eu.geopot.gsec.community` (space state, key "")  {"announcements":"!a…","version":1}
 *   `m.space.child` / `m.space.parent`               standard, `via` = the server of the user's own ID
 *
 * State is not end-to-end encrypted, so gsec state only carries IDs and flags. Everything here is pure (no client)
 * so it can be tested against the JSON examples of the spec; `communityEvents.ts` talks to the server.
 */

import { type ICreateRoomOpts, type ICreateRoomStateEvent, Preset, Visibility } from "matrix-js-sdk/src/matrix";

import GsecPermalinkConstructor from "../../utils/permalinks/GsecPermalinkConstructor";
import { isJsonObject, jsonBool, jsonInt, jsonStrings, type JsonObject, serverNameOfUserId } from "../gsecText";
import { restrictedJoinRuleContent } from "../rooms/channels";

export const GSEC_COMMUNITY_EVENT_TYPE = "eu.geopot.gsec.community";
export const GSEC_COMMUNITY_STATE_VERSION = 1;
/** Community admins: power level 100 in the space. */
export const GSEC_COMMUNITY_ADMIN_LEVEL = 100;
export const SPACE_ROOM_TYPE = "m.space";

// ----- `eu.geopot.gsec.community` -----

export interface GsecCommunityState {
    version: number;
    announcementsRoomId?: string;
}

/** Reads `eu.geopot.gsec.community`; an empty content is not a gsec community (it may still be a plain space). */
export function parseCommunityState(content: unknown): GsecCommunityState | null {
    if (!isJsonObject(content)) return null;
    const version = jsonInt(content["version"]);
    if (version === undefined || version < 1) return null;
    const announcements = content["announcements"];
    return {
        version,
        announcementsRoomId:
            typeof announcements === "string" && announcements.startsWith("!") ? announcements : undefined,
    };
}

export function communityStateContent(state: GsecCommunityState): JsonObject {
    const content: JsonObject = { version: state.version };
    if (state.announcementsRoomId) content["announcements"] = state.announcementsRoomId;
    return content;
}

// ----- Creating the space -----

/** "Anyone with the link" (`public`, the default) or "Join on approval" (`knock`). */
export type GsecCommunityJoinRule = "public" | "knock";

export interface GsecCommunityCreationRequest {
    name: string;
    topic: string;
    joinRule: GsecCommunityJoinRule;
    creatorUserId: string;
}

export type GsecCommunityValidationError = "missing_name";

export function validateCommunityRequest(request: GsecCommunityCreationRequest): GsecCommunityValidationError[] {
    return request.name.trim().length === 0 ? ["missing_name"] : [];
}

/** The `via` for links, children and parents: the server of the user's own ID (normally geopot.eu). */
export function viaServerOf(userId: string): string {
    return serverNameOfUserId(userId) ?? "geopot.eu";
}

/** `POST /createRoom` for the community space (the icon is added as `m.room.avatar` when there is one). */
export function communityCreateOptions(request: GsecCommunityCreationRequest, avatarMxc?: string): ICreateRoomOpts {
    const topic = request.topic.trim();
    const initialState: ICreateRoomStateEvent[] = [
        { type: "m.room.join_rules", state_key: "", content: { join_rule: request.joinRule } },
        { type: "m.room.history_visibility", state_key: "", content: { history_visibility: "shared" } },
    ];
    if (avatarMxc) initialState.push({ type: "m.room.avatar", state_key: "", content: { url: avatarMxc } });
    const options: ICreateRoomOpts = {
        creation_content: { type: SPACE_ROOM_TYPE },
        name: request.name.trim(),
        preset: Preset.PrivateChat,
        visibility: Visibility.Private,
        initial_state: initialState,
        power_level_content_override: {
            events_default: 100,
            state_default: 100,
            invite: request.joinRule === "public" ? 0 : 100,
            kick: 100,
            ban: 100,
            redact: 100,
            // GSEC (R-2701): no `users` — room version 12 (the geopot.eu default) rejects the creator in content.users
            // ("Creator … must not appear in content.users"); without the key the server default keeps the creator at
            // 100 (v1–v11) or makes them the privileged creator (v12).
        },
    };
    if (topic) options.topic = topic;
    return options;
}

// ----- Children -----

export interface GsecSpaceChild {
    via: string[];
    suggested?: boolean;
    order?: string;
}

/** `m.space.child` content: `{"via":[…]}` for a plain child, `{"order":"0","suggested":true,"via":[…]}` for announcements. */
export function spaceChildContent(child: GsecSpaceChild): JsonObject {
    const content: JsonObject = { via: child.via };
    if (child.order !== undefined) content["order"] = child.order;
    if (child.suggested !== undefined) content["suggested"] = child.suggested;
    return content;
}

/** The child of the announcements channel. */
export function announcementsChildContent(via: string[]): JsonObject {
    return spaceChildContent({ via, suggested: true, order: "0" });
}

/** A live `m.space.child` (removed children have empty content, i.e. no `via`). */
export function parseSpaceChild(content: unknown): GsecSpaceChild | null {
    if (!isJsonObject(content)) return null;
    const via = jsonStrings(content["via"]);
    if (via.length === 0) return null;
    const order = content["order"];
    return {
        via,
        suggested: jsonBool(content["suggested"]),
        order: typeof order === "string" ? order : undefined,
    };
}

/** `m.space.parent` content in the child room. */
export function spaceParentContent(via: string[]): JsonObject {
    return { canonical: true, via };
}

/** Removing a child or parent link: empty content. */
export const REMOVED_LINK_CONTENT: JsonObject = {};

/** How a new group in a community can be joined. */
export type GsecCommunityGroupAccess = "members" | "approval";

/** Join rule of a new group in a community: restricted to the members (one tap) or `knock` (request to join). */
export function communityGroupJoinRuleContent(spaceId: string, access: GsecCommunityGroupAccess): JsonObject {
    return access === "members" ? restrictedJoinRuleContent(spaceId) : { join_rule: "knock" };
}

/** Whether "Open to community members" is offered for an existing room being added (only `invite` rooms). */
export function offersOpenToMembers(joinRule: string | undefined, mayChangeJoinRules: boolean): boolean {
    return mayChangeJoinRules && joinRule === "invite";
}

// ----- Links -----

const gsecLinks = new GsecPermalinkConstructor();

/** `https://geopot.eu/c/<space ID or alias>?via=geopot.eu` */
export function communityLink(spaceIdOrAlias: string, via: string[]): string {
    return gsecLinks.forCommunity(spaceIdOrAlias, via);
}

// ----- The community screen -----

export type GsecChildAction = "open" | "join" | "knock" | "pending";

/** The button of a child on the community screen. */
export function childAction(membership: string | undefined, joinRule: string | undefined): GsecChildAction {
    if (membership === "join") return "open";
    if (membership === "knock") return "pending";
    return joinRule === "knock" ? "knock" : "join";
}

/** Ordering on the community screen: announcements first, then joined children, then the others (stable). */
export function sortCommunityChildren<T>(
    children: T[],
    roomIdOf: (child: T) => string,
    isJoined: (roomId: string) => boolean,
    announcementsRoomId: string | undefined,
): T[] {
    const rank = (child: T): number => {
        const id = roomIdOf(child);
        if (announcementsRoomId && id === announcementsRoomId) return 0;
        return isJoined(id) ? 1 : 2;
    };
    return children
        .map((child, index) => ({ child, index, rank: rank(child) }))
        .sort((a, b) => a.rank - b.rank || a.index - b.index)
        .map((e) => e.child);
}

export interface GsecCommunityPreview {
    roomId: string;
    name: string;
    topic?: string;
    avatarUrl?: string;
    memberCount: number;
    joinRule?: string;
    membership?: string;
}

/** The community preview from `GET /_matrix/client/v1/room_summary/{id}`; null when the room is not a space. */
export function previewFromSummary(summary: unknown): GsecCommunityPreview | null {
    if (!isJsonObject(summary) || summary["room_type"] !== SPACE_ROOM_TYPE) return null;
    const roomId = summary["room_id"];
    if (typeof roomId !== "string") return null;
    const str = (key: string): string | undefined => {
        const value = summary[key];
        return typeof value === "string" && value.length > 0 ? value : undefined;
    };
    return {
        roomId,
        name: str("name") ?? str("canonical_alias") ?? roomId,
        topic: str("topic"),
        avatarUrl: str("avatar_url"),
        memberCount: jsonInt(summary["num_joined_members"]) ?? 0,
        joinRule: str("join_rule"),
        membership: str("membership"),
    };
}

// ----- Membership of rooms in communities -----

export interface GsecSpaceLinks {
    spaceId: string;
    childIds: string[];
}

/**
 * The joined community a room belongs to: the first joined space that lists it as a child, else the space of its
 * canonical `m.space.parent` when that space is joined.
 */
export function communityOfRoom(
    roomId: string,
    spaces: GsecSpaceLinks[],
    canonicalParentId: string | undefined,
): string | undefined {
    const listing = spaces.find((s) => s.childIds.includes(roomId));
    if (listing) return listing.spaceId;
    if (canonicalParentId && spaces.some((s) => s.spaceId === canonicalParentId)) return canonicalParentId;
    return undefined;
}

// ----- Administration -----

export interface GsecRoomPowerInfo {
    roomId: string;
    /** The actor may send `m.room.power_levels` in the room. */
    mayChangePowerLevels: boolean;
    myLevel: number;
    targetLevel: number;
    /** The actor is joined to the room. */
    joined: boolean;
}

/**
 * The rooms where the actor can set the target's power level to `newLevel` (Matrix rules: the actor needs a level
 * ≥ the new level and > the target's current level, unless the target is the actor). Rooms where the target already
 * has the level are skipped.
 */
export function powerLevelPlan(
    rooms: GsecRoomPowerInfo[],
    newLevel: number,
    targetIsMe: boolean,
): { apply: string[]; denied: string[] } {
    const apply: string[] = [];
    const denied: string[] = [];
    for (const room of rooms) {
        if (!room.joined || room.targetLevel === newLevel) continue;
        const allowed =
            room.mayChangePowerLevels && room.myLevel >= newLevel && (targetIsMe || room.myLevel > room.targetLevel);
        (allowed ? apply : denied).push(room.roomId);
    }
    return { apply, denied };
}

export interface GsecKickInfo {
    roomId: string;
    /** The member's membership in the room (`join`, `invite`, `knock`, `leave`, …), undefined when unknown. */
    membership: string | undefined;
    canKick: boolean;
}

/** "Remove from community": the child rooms to kick from (join / invite / knock) and the ones that need a permission. */
export function removalPlan(children: GsecKickInfo[]): { kick: string[]; failed: string[] } {
    const kick: string[] = [];
    const failed: string[] = [];
    for (const child of children) {
        if (child.membership !== "join" && child.membership !== "invite" && child.membership !== "knock") continue;
        (child.canKick ? kick : failed).push(child.roomId);
    }
    return { kick, failed };
}
