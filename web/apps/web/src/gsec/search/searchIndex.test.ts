/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import { describe, it, expect } from "vitest";
import { MatrixEvent } from "matrix-js-sdk/src/matrix";

import { type IndexedMessage, MessageSearchIndex } from "./searchIndex";
import { messageFor } from "./gsecSearch";

const msg = (eventId: string, body: string, extra: Partial<IndexedMessage> = {}): IndexedMessage => ({
    eventId,
    roomId: "!a:geopot.eu",
    senderId: "@jan:geopot.eu",
    ts: 1000,
    kind: "text",
    body,
    ...extra,
});

describe("GSEC (R-2612, L2-14) local search index", () => {
    function index(): MessageSearchIndex {
        const i = new MessageSearchIndex();
        i.upsert(msg("$1", "Čierna mačka na streche", { ts: 1 }));
        i.upsert(msg("$2", "cierna ovca", { ts: 2, roomId: "!b:geopot.eu", senderId: "@eva:geopot.eu" }));
        i.upsert(msg("$3", "dovolenka.jpg", { ts: 3, kind: "image" }));
        i.upsert(msg("$4", "pozri https://geopot.eu/navod", { ts: 4 }));
        i.upsert(msg("$5", "zmluva.pdf", { ts: 5, kind: "file" }));
        i.upsert(msg("$6", "Čakám na Ľuboša", { ts: 6 }));
        return i;
    }

    it("is diacritics-insensitive in both directions (čierna ↔ cierna)", () => {
        const i = index();
        expect(i.search("cierna").map((h) => h.message.eventId)).toEqual(["$2", "$1"]);
        expect(i.search("čierna").map((h) => h.message.eventId)).toEqual(["$2", "$1"]);
        expect(i.search("ČIERNA MAČ").map((h) => h.message.eventId)).toEqual(["$1"]);
        expect(i.search("cak lub").map((h) => h.message.eventId)).toEqual(["$6"]);
        expect(i.search("ierna")).toEqual([]); // word prefixes only
    });

    it("filters by chat, sender and type", () => {
        const i = index();
        expect(i.search("cierna", { roomId: "!a:geopot.eu" }).map((h) => h.message.eventId)).toEqual(["$1"]);
        expect(i.search("cierna", { senderId: "@eva:geopot.eu" }).map((h) => h.message.eventId)).toEqual(["$2"]);
        expect(i.search("", { category: "photos" }).map((h) => h.message.eventId)).toEqual(["$3"]);
        expect(i.search("", { category: "files" }).map((h) => h.message.eventId)).toEqual(["$5"]);
        expect(i.search("", { category: "links" }).map((h) => h.message.eventId)).toEqual(["$4"]);
        expect(i.search("")).toEqual([]); // nothing to look for
    });

    it("edits replace, removals and history cutoffs drop rows", () => {
        const i = index();
        i.upsert(msg("$1", "biela mačka", { ts: 1 }));
        expect(i.search("cierna").map((h) => h.message.eventId)).toEqual(["$2"]);
        i.remove("$2");
        expect(i.search("cierna")).toEqual([]);
        i.removeRoom("!a:geopot.eu", 4);
        expect(i.search("", { roomId: "!a:geopot.eu" }).map((h) => h.message.eventId)).toEqual(["$6", "$5"]);
        expect(i.senderIds("!a:geopot.eu")).toEqual(["@jan:geopot.eu"]);
    });

    it("snippets highlight the matches", () => {
        const [hit] = index().search("lubo");
        expect(hit.snippet.highlights.map(([a, b]) => hit.snippet.text.slice(a, b))).toEqual(["Ľubo"]);
    });

    it("builds rows from events", () => {
        const text = new MatrixEvent({
            event_id: "$t",
            room_id: "!a:geopot.eu",
            sender: "@jan:geopot.eu",
            type: "m.room.message",
            origin_server_ts: 5,
            content: { msgtype: "m.text", body: "Ahoj" },
        });
        expect(messageFor(text)).toEqual({
            eventId: "$t",
            roomId: "!a:geopot.eu",
            senderId: "@jan:geopot.eu",
            ts: 5,
            kind: "text",
            body: "Ahoj",
        });
        const voice = new MatrixEvent({
            event_id: "$v",
            room_id: "!a:geopot.eu",
            sender: "@jan:geopot.eu",
            type: "m.room.message",
            content: { "msgtype": "m.audio", "body": "Voice message", "org.matrix.msc3245.voice": {} },
        });
        expect(messageFor(voice)?.kind).toBe("voice");
        const state = new MatrixEvent({
            event_id: "$s",
            room_id: "!a:geopot.eu",
            sender: "@a:x",
            type: "m.room.name",
            state_key: "",
            content: { name: "x" },
        });
        expect(messageFor(state)).toBeNull();
        const local = new MatrixEvent({
            event_id: "~1",
            room_id: "!a:geopot.eu",
            sender: "@a:x",
            type: "m.room.message",
            content: { msgtype: "m.text", body: "x" },
        });
        expect(messageFor(local)).toBeNull();
    });
});
