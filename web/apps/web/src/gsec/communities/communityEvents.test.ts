/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

// GSEC (R-2701): community operations against a fake client — the requests they send.

import { describe, it, expect, vi } from "vitest";
import { type MatrixClient, type Room } from "matrix-js-sdk/src/matrix";

import {
    addChildToCommunity,
    childRoomIds,
    removeChildFromCommunity,
    removeFromCommunity,
    setCommunityAdmin,
} from "./communityEvents";

interface FakeRoomSpec {
    roomId: string;
    levels: Record<string, number>;
    memberships: Record<string, string>;
    joinRule?: string;
    state?: Record<string, Record<string, Record<string, unknown>>>;
    canSend?: boolean;
    kickLevel?: number;
}

const ME = "@me:geopot.eu";

function fakeRoom(spec: FakeRoomSpec): Room {
    const state = spec.state ?? {};
    const event = (type: string, key: string, content: Record<string, unknown>): unknown => ({
        getType: () => type,
        getStateKey: () => key,
        getContent: () => content,
    });
    return {
        roomId: spec.roomId,
        getMyMembership: () => spec.memberships[ME] ?? "leave",
        getJoinRule: () => spec.joinRule ?? "invite",
        isSpaceRoom: () => spec.roomId.startsWith("!space"),
        getMember: (userId: string) =>
            spec.memberships[userId]
                ? { userId, powerLevel: spec.levels[userId] ?? 0, membership: spec.memberships[userId] }
                : null,
        getJoinedMembers: () =>
            Object.entries(spec.memberships)
                .filter(([, m]) => m === "join")
                .map(([userId]) => ({ userId, name: userId, powerLevel: spec.levels[userId] ?? 0 })),
        currentState: {
            getStateEvents: (type: string, key?: string) => {
                const byKey = state[type] ?? {};
                if (key === undefined) return Object.entries(byKey).map(([k, c]) => event(type, k, c));
                return byKey[key] ? event(type, key, byKey[key]) : null;
            },
            maySendStateEvent: () => spec.canSend ?? true,
            hasSufficientPowerLevelFor: (_action: string, level: number) => level >= (spec.kickLevel ?? 50),
        },
    } as unknown as Room;
}

function fakeClient(rooms: Room[]): MatrixClient & {
    sendStateEvent: ReturnType<typeof vi.fn>;
    setPowerLevel: ReturnType<typeof vi.fn>;
    kick: ReturnType<typeof vi.fn>;
} {
    return {
        getSafeUserId: () => ME,
        getDomain: () => "geopot.eu",
        getRoom: (id: string) => rooms.find((r) => r.roomId === id) ?? null,
        sendStateEvent: vi.fn().mockResolvedValue({ event_id: "$s" }),
        setPowerLevel: vi.fn().mockResolvedValue({}),
        kick: vi.fn().mockResolvedValue({}),
    } as never;
}

const SPACE = "!space:geopot.eu";

describe("community children", () => {
    it("adds a child with the parent and opens an invite room to the members", async () => {
        const space = fakeRoom({ roomId: SPACE, levels: { [ME]: 100 }, memberships: { [ME]: "join" } });
        const group = fakeRoom({ roomId: "!g:geopot.eu", levels: { [ME]: 100 }, memberships: { [ME]: "join" } });
        const client = fakeClient([space, group]);
        await addChildToCommunity(client, space, "!g:geopot.eu", { openToMembers: true });
        expect(client.sendStateEvent.mock.calls).toEqual([
            [SPACE, "m.space.child", { via: ["geopot.eu"] }, "!g:geopot.eu"],
            ["!g:geopot.eu", "m.space.parent", { canonical: true, via: ["geopot.eu"] }, SPACE],
            [
                "!g:geopot.eu",
                "m.room.join_rules",
                { join_rule: "restricted", allow: [{ type: "m.room_membership", room_id: SPACE }] },
                "",
            ],
        ]);
    });

    it("lists the child but skips the parent without the power to set it", async () => {
        const space = fakeRoom({ roomId: SPACE, levels: { [ME]: 100 }, memberships: { [ME]: "join" } });
        const group = fakeRoom({
            roomId: "!g:geopot.eu",
            levels: {},
            memberships: { [ME]: "join" },
            joinRule: "public",
            canSend: false,
        });
        const client = fakeClient([space, group]);
        await addChildToCommunity(client, space, "!g:geopot.eu", { openToMembers: true });
        expect(client.sendStateEvent.mock.calls).toEqual([
            [SPACE, "m.space.child", { via: ["geopot.eu"] }, "!g:geopot.eu"],
        ]);
    });

    it("removes a child with empty contents", async () => {
        const space = fakeRoom({ roomId: SPACE, levels: { [ME]: 100 }, memberships: { [ME]: "join" } });
        const group = fakeRoom({
            roomId: "!g:geopot.eu",
            levels: { [ME]: 100 },
            memberships: { [ME]: "join" },
            state: { "m.space.parent": { [SPACE]: { canonical: true, via: ["geopot.eu"] } } },
        });
        const client = fakeClient([space, group]);
        await removeChildFromCommunity(client, space, "!g:geopot.eu");
        expect(client.sendStateEvent.mock.calls).toEqual([
            [SPACE, "m.space.child", {}, "!g:geopot.eu"],
            ["!g:geopot.eu", "m.space.parent", {}, SPACE],
        ]);
    });

    it("lists only live children", () => {
        const space = fakeRoom({
            roomId: SPACE,
            levels: {},
            memberships: {},
            state: { "m.space.child": { "!a": { via: ["geopot.eu"] }, "!gone": {} } },
        });
        expect(childRoomIds(space)).toEqual(["!a"]);
    });
});

describe("community administration", () => {
    const children = {
        "m.space.child": { "!ann:geopot.eu": { via: ["geopot.eu"] }, "!g:geopot.eu": { via: ["geopot.eu"] } },
    };

    it("makes an admin in the space and the rooms where the actor may", async () => {
        const space = fakeRoom({
            roomId: SPACE,
            levels: { [ME]: 100 },
            memberships: { [ME]: "join", "@b:geopot.eu": "join" },
            state: { ...children, "eu.geopot.gsec.community": { "": { announcements: "!ann:geopot.eu", version: 1 } } },
        });
        const ann = fakeRoom({
            roomId: "!ann:geopot.eu",
            levels: { [ME]: 100 },
            memberships: { [ME]: "join", "@b:geopot.eu": "join" },
        });
        const group = fakeRoom({ roomId: "!g:geopot.eu", levels: { [ME]: 50 }, memberships: { [ME]: "join" } });
        const client = fakeClient([space, ann, group]);
        const result = await setCommunityAdmin(client, space, "@b:geopot.eu", true);
        expect(client.setPowerLevel.mock.calls).toEqual([
            [SPACE, "@b:geopot.eu", 100],
            ["!ann:geopot.eu", "@b:geopot.eu", 100],
        ]);
        expect(result).toEqual({ done: [SPACE, "!ann:geopot.eu"], failed: ["!g:geopot.eu"] });
    });

    it("removes from the community: kicks from the rooms, then the space, and reports the failures", async () => {
        const target = "@x:geopot.eu";
        const space = fakeRoom({
            roomId: SPACE,
            levels: { [ME]: 100 },
            memberships: { [ME]: "join", [target]: "join" },
            state: children,
        });
        const ann = fakeRoom({
            roomId: "!ann:geopot.eu",
            levels: { [ME]: 100 },
            memberships: { [ME]: "join", [target]: "knock" },
        });
        const group = fakeRoom({
            roomId: "!g:geopot.eu",
            levels: { [ME]: 0, [target]: 0 },
            memberships: { [ME]: "join", [target]: "join" },
        });
        const client = fakeClient([space, ann, group]);
        const result = await removeFromCommunity(client, space, target, "Removed from community");
        expect(client.kick.mock.calls).toEqual([
            ["!ann:geopot.eu", target, "Removed from community"],
            [SPACE, target, "Removed from community"],
        ]);
        expect(result).toEqual({ done: ["!ann:geopot.eu", SPACE], failed: ["!g:geopot.eu"] });
    });
});
