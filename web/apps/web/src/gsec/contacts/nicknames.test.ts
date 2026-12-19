/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import { describe, it, expect } from "vitest";
import {
    type NicknameMap,
    decodeNicknames,
    decodePrivateStoreRecord,
    effectiveNames,
    encodePrivateStoreRecord,
    hasNews,
    isNicknameTooLong,
    mergeMaps,
    nicknameMessageContent,
    normalizeNickname,
    personName,
    recordWinner,
    setNickname,
} from "./nicknames";

const jan = "@jan:geopot.eu";
const eva = "@eva:geopot.eu";

function map(pairs: Array<[string, string | null, number]>): NicknameMap {
    return Object.fromEntries(pairs.map(([id, name, ts]) => [id, { name, ts }]));
}

/** Snapshot content exactly as iOS GsecNicknameCodec writes it (JSONSerialization, sorted keys). */
const IOS_SNAPSHOT =
    '{"body":"gSec lab: private settings (contact names). This encrypted message is only for your devices.",' +
    '"eu.geopot.gsec.nicknames":{"names":{"@eva:geopot.eu":{"ts":2000},"@jan:geopot.eu":{"name":"Janko","ts":1000}},' +
    '"updated_ts":2000,"version":1},"msgtype":"m.notice"}';

describe("GSEC (R-2612, L2-19) nickname codec — iOS vectors", () => {
    it("decodes the iOS snapshot (name + tombstone)", () => {
        expect(decodeNicknames(JSON.parse(IOS_SNAPSHOT))).toEqual(
            map([
                [jan, "Janko", 1000],
                [eva, null, 2000],
            ]),
        );
    });

    it("round trip and wire shape", () => {
        const original = map([
            [jan, "Janko", 1000],
            [eva, null, 2000],
        ]);
        const content = nicknameMessageContent(original, "neutral");
        expect(decodeNicknames(content)).toEqual(original);
        expect(content["msgtype"]).toBe("m.notice");
        expect(content["body"]).toBe("neutral");
        const payload = content["eu.geopot.gsec.nicknames"] as Record<string, any>;
        expect(payload.version).toBe(1);
        expect(payload.updated_ts).toBe(2000);
        expect(payload.names[jan]).toEqual({ name: "Janko", ts: 1000 });
        expect(payload.names[eva]).toEqual({ ts: 2000 }); // tombstone: restored
        // The same JSON as iOS once keys are sorted (body aside).
        const ios = JSON.parse(IOS_SNAPSHOT);
        expect(payload).toEqual(ios["eu.geopot.gsec.nicknames"]);
    });

    it("decodes the whole timeline event and checks sender and type", () => {
        const content = nicknameMessageContent(map([[jan, "Janko", 5]]), "x");
        const event = { type: "m.room.message", sender: "@me:geopot.eu", event_id: "$x", content };
        expect(decodeNicknames(event, "@me:geopot.eu")?.[jan]?.name).toBe("Janko");
        expect(decodeNicknames(event, "@mallory:geopot.eu")).toBeNull();
        expect(decodeNicknames({ ...event, type: "m.reaction" })).toBeNull();
    });

    it("accepts the plain string form", () => {
        const json = JSON.parse(
            '{"msgtype":"m.notice","body":"x","eu.geopot.gsec.nicknames":{"version":1,"names":{"@jan:geopot.eu":"  Janko  "},"updated_ts":77}}',
        );
        expect(decodeNicknames(json)?.[jan]).toEqual({ name: "Janko", ts: 77 });
    });

    it("ignores garbage", () => {
        expect(decodeNicknames(null)).toBeNull();
        expect(decodeNicknames("not json")).toBeNull();
        expect(decodeNicknames({ msgtype: "m.text", body: "hi" })).toBeNull();
        const bad = decodeNicknames(
            JSON.parse('{"eu.geopot.gsec.nicknames":{"names":{"jan":"X","@ok:geopot.eu":"Ok"}}}'),
        );
        expect(effectiveNames(bad!)).toEqual({ "@ok:geopot.eu": "Ok" });
    });

    it("pointer round trip", () => {
        const record = { roomId: "!abc:geopot.eu", createdTs: 42 };
        expect(encodePrivateStoreRecord(record)).toEqual({ version: 1, room_id: "!abc:geopot.eu", created_ts: 42 });
        expect(decodePrivateStoreRecord(encodePrivateStoreRecord(record))).toEqual(record);
        expect(decodePrivateStoreRecord({ room_id: "nope" })).toBeNull();
        expect(decodePrivateStoreRecord({ version: 1, room_id: "!a:geopot.eu" })?.createdTs).toBe(0);
        expect(recordWinner({ roomId: "!b:x", createdTs: 1 }, { roomId: "!a:x", createdTs: 2 }).roomId).toBe("!b:x");
        expect(recordWinner({ roomId: "!b:x", createdTs: 1 }, { roomId: "!a:x", createdTs: 1 }).roomId).toBe("!a:x");
    });
});

describe("GSEC (R-2612, L2-19) nickname merge", () => {
    it("newer entry wins per contact", () => {
        const a = map([
            [jan, "Janko", 10],
            [eva, "Evka", 1],
        ]);
        const b = map([
            [jan, "Jano", 5],
            [eva, "Evička", 20],
        ]);
        expect(effectiveNames(mergeMaps(a, b))).toEqual({ [jan]: "Janko", [eva]: "Evička" });
    });

    it("is commutative, associative and idempotent", () => {
        const a = map([
            [jan, "A", 3],
            [eva, null, 9],
        ]);
        const b = map([
            [jan, "B", 3],
            [eva, "E", 8],
        ]);
        const c = map([
            ["@x:geopot.eu", "X", 1],
            [jan, null, 2],
        ]);
        expect(mergeMaps(a, b)).toEqual(mergeMaps(b, a));
        expect(mergeMaps(mergeMaps(a, b), c)).toEqual(mergeMaps(a, mergeMaps(b, c)));
        expect(mergeMaps(a, a)).toEqual(a);
        expect(mergeMaps(a, b)[jan].name).toBe("B");
    });

    it("restore wins over an older name", () => {
        const phone = map([[jan, null, 50]]);
        const tablet = map([[jan, "Janko", 40]]);
        expect(mergeMaps(phone, tablet)[jan].name).toBeNull();
        expect(mergeMaps(tablet, phone)[jan].name).toBeNull();
    });

    it("a local edit beats what is known even with a skewed clock", () => {
        let m = map([[jan, "Janko", 1000]]);
        m = setNickname(m, jan, "Jano", 10);
        expect(m[jan]).toEqual({ name: "Jano", ts: 1001 });
        m = setNickname(m, jan, "   ", 10);
        expect(m[jan].name).toBeNull();
        expect(m[jan]).toBeDefined();
    });

    it("hasNews", () => {
        const remote = map([[jan, "Janko", 10]]);
        expect(hasNews(remote, remote)).toBe(false);
        expect(
            hasNews(
                map([
                    [jan, "Janko", 10],
                    [eva, "E", 1],
                ]),
                remote,
            ),
        ).toBe(true);
        expect(hasNews(map([[jan, "Old", 5]]), remote)).toBe(false);
    });

    it("validation", () => {
        expect(normalizeNickname("  Jan \n  Novák ")).toBe("Jan Novák");
        expect(normalizeNickname("\u0007")).toBeNull();
        expect(Array.from(normalizeNickname("a".repeat(100))!).length).toBe(64);
        expect(isNicknameTooLong("a".repeat(65))).toBe(true);
        expect(isNicknameTooLong("a".repeat(64))).toBe(false);
    });

    it("person name precedence", () => {
        const names = map([
            [jan, "Janko", 1],
            [eva, null, 2],
        ]);
        expect(personName(jan, "Ján Novák", names)).toBe("Janko");
        expect(personName(eva, "Eva", names)).toBe("Eva");
        expect(personName("@x:geopot.eu", "", names)).toBe("@x:geopot.eu");
    });
});
