/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

// Wire format checks copied from gsec iOS Components/GsecRooms/Tests/GsecRoomsTests/ChannelTests.swift

import { describe, it, expect } from "vitest";

import {
    anchorContent,
    canonicalAnchors,
    channelDiscussionStateContent,
    channelInviteLink,
    channelRoomCreateOptions,
    channelStateContent,
    commentContent,
    discussionRoomCreateOptions,
    isValidAliasLocalPart,
    parseChannelDiscussionState,
    parseChannelPostRef,
    parseChannelState,
    sortedReactions,
    suggestedAlias,
    validateChannelRequest,
    type GsecChannelCreationRequest,
} from "./channels";
import { excerpt, serverNameOfUserId } from "../gsecText";
import { stableJson } from "../test/stableJson";

const request = (overrides: Partial<GsecChannelCreationRequest> = {}): GsecChannelCreationRequest => ({
    name: "Novinky",
    topic: "",
    access: "public_link",
    aliasLocalPart: "",
    creatorUserId: "@a:geopot.eu",
    ...overrides,
});

describe("channel codecs", () => {
    it("round-trips the channel state like iOS", () => {
        const content = channelStateContent({ version: 1, discussionRoomId: "!d:geopot.eu", via: ["geopot.eu"] });
        expect(stableJson(content)).toBe('{"discussion_room":"!d:geopot.eu","version":1,"via":["geopot.eu"]}');
        expect(parseChannelState(content)).toEqual({ version: 1, discussionRoomId: "!d:geopot.eu", via: ["geopot.eu"] });
        expect(parseChannelState({})).toBeNull();
        expect(parseChannelState("not json")).toBeNull();
        expect(parseChannelState({ version: 1, discussion_room: "#alias:x" })?.discussionRoomId).toBeUndefined();
        expect(parseChannelState({ version: 2, discussion_room: "!d", extra: true })?.discussionRoomId).toBe("!d");
    });

    it("round-trips the discussion state", () => {
        const content = channelDiscussionStateContent({ version: 1, channelRoomId: "!c:geopot.eu", via: ["geopot.eu"] });
        expect(parseChannelDiscussionState(content)).toEqual({
            version: 1,
            channelRoomId: "!c:geopot.eu",
            via: ["geopot.eu"],
        });
        expect(parseChannelDiscussionState({ version: 1 })).toBeNull();
    });

    it("lets only admins post in the channel room (E2EE: m.room.encrypted too)", () => {
        const options = channelRoomCreateOptions(request({ name: "  Novinky ", aliasLocalPart: "Novinky" }));
        expect(options.name).toBe("Novinky");
        expect(options.room_alias_name).toBe("novinky");
        expect(options.visibility).toBe("private");
        expect(options.preset).toBe("public_chat");
        expect(options.initial_state).toContainEqual({
            type: "m.room.encryption",
            state_key: "",
            content: { algorithm: "m.megolm.v1.aes-sha2" },
        });
        expect(options.initial_state).toContainEqual({
            type: "m.room.join_rules",
            state_key: "",
            content: { join_rule: "public" },
        });
        const pl = options.power_level_content_override!;
        expect(pl.users_default).toBe(0);
        expect(pl.events_default).toBe(50);
        expect(pl.events!["m.room.encrypted"]).toBe(50);
        expect(pl.events!["m.room.message"]).toBe(50);
        expect(pl.events!["m.reaction"]).toBe(50);
        expect(pl.invite).toBe(0);

        const invite = channelRoomCreateOptions(request({ name: "X", access: "invite_only", aliasLocalPart: "x" }));
        expect(invite.preset).toBe("private_chat");
        expect(invite.power_level_content_override!.invite).toBe(50);
        expect(invite.initial_state).toContainEqual({
            type: "m.room.join_rules",
            state_key: "",
            content: { join_rule: "invite" },
        });
    });

    it("lets members comment in the discussion room, restricted to channel members", () => {
        const options = discussionRoomCreateOptions("!c:geopot.eu", { name: "Novinky – discussion", topic: "t" });
        expect(options.name).toContain("Novinky");
        expect(options.room_alias_name).toBeUndefined();
        expect(options.power_level_content_override!.events_default).toBe(0);
        expect(options.initial_state).toContainEqual({
            type: "m.room.join_rules",
            state_key: "",
            content: { join_rule: "restricted", allow: [{ type: "m.room_membership", room_id: "!c:geopot.eu" }] },
        });
        expect(options.initial_state!.some((e) => e.type === "m.room.encryption")).toBe(true);
    });

    it("validates aliases and suggests them", () => {
        expect(isValidAliasLocalPart("novinky-ilava_2")).toBe(true);
        expect(isValidAliasLocalPart("")).toBe(false);
        expect(isValidAliasLocalPart("Novinky")).toBe(false);
        expect(isValidAliasLocalPart("noviny:x")).toBe(false);
        expect(isValidAliasLocalPart("čaj")).toBe(false);
        expect(suggestedAlias("Novinky z Ilavy!")).toBe("novinky-z-ilavy");
        expect(suggestedAlias("Ďaleké Šťastie")).toBe("daleke-stastie");
        expect(validateChannelRequest(request({ name: " ", aliasLocalPart: "Bad Alias" }))).toEqual([
            "missing_name",
            "invalid_alias",
        ]);
        expect(validateChannelRequest(request({ name: "Ok" }))).toEqual([]);
    });

    it("makes geopot.eu invite links", () => {
        expect(channelInviteLink("!c:geopot.eu", "#novinky:geopot.eu", "geopot.eu")).toBe(
            "https://geopot.eu/r/%23novinky:geopot.eu",
        );
        expect(channelInviteLink("!c:geopot.eu", undefined, "geopot.eu")).toBe(
            "https://geopot.eu/r/!c:geopot.eu?via=geopot.eu",
        );
    });

    it("gives the anchor a readable body and the reference", () => {
        const content = anchorContent(
            { eventId: "$p1", body: "Zajtra nepôjde voda\nna Hlavnej ulici." },
            "!c:geopot.eu",
            ["geopot.eu"],
            (ex, link) => `💬 Comments on the post in the channel Ilava: "${ex}"\n${link}`,
        );
        expect(content["msgtype"]).toBe("m.text");
        const body = content["body"] as string;
        expect(body).toContain("Ilava");
        expect(body).toContain("Zajtra nepôjde voda na Hlavnej ulici.");
        expect(body).toContain("https://geopot.eu/r/!c:geopot.eu/$p1?via=geopot.eu");
        expect(parseChannelPostRef(content)).toEqual({ roomId: "!c:geopot.eu", eventId: "$p1" });
        expect(parseChannelPostRef({ msgtype: "m.text", body: "hi" })).toBeNull();
        expect(parseChannelPostRef({ "eu.geopot.gsec.channel_post": { room_id: "#x", event_id: "$p" } })).toBeNull();
    });

    it("makes comments standard thread replies", () => {
        const content = commentContent("Super", "$a", "$c1");
        expect(content["body"]).toBe("Super");
        expect(content["msgtype"]).toBe("m.text");
        expect(content["m.relates_to"]).toEqual({
            "rel_type": "m.thread",
            "event_id": "$a",
            "is_falling_back": true,
            "m.in_reply_to": { event_id: "$c1" },
        });
        expect(commentContent("1st", "$a")["m.relates_to"]).toMatchObject({ "m.in_reply_to": { event_id: "$a" } });
    });

    it("lets the earliest anchor win", () => {
        const post = { roomId: "!c", eventId: "$p" };
        const anchors = canonicalAnchors(
            [
                { eventId: "$late", post, timestamp: 1005 },
                { eventId: "$early", post, timestamp: 1000 },
                { eventId: "$tie", post, timestamp: 1000 },
                { eventId: "$f", post: { roomId: "!other", eventId: "$p2" }, timestamp: 1000 },
            ],
            "!c",
        );
        expect(anchors.size).toBe(1);
        expect(anchors.get("$p")?.eventId).toBe("$early");
        expect(
            sortedReactions([
                { key: "👍", count: 1, includesMe: false },
                { key: "❤️", count: 3, includesMe: true },
                { key: "x", count: 0, includesMe: false },
            ]).map((r) => r.key),
        ).toEqual(["❤️", "👍"]);
    });

    it("makes excerpts like iOS", () => {
        expect(excerpt("a\nb")).toBe("a b");
        expect(excerpt("x".repeat(200), 10)).toBe("xxxxxxxxxx…");
        expect(serverNameOfUserId("@a:geopot.eu")).toBe("geopot.eu");
        expect(serverNameOfUserId("@a")).toBeUndefined();
    });
});
