/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

// Wire format and aggregation checks copied from gsec iOS Components/GsecContent/Tests/GsecContentTests/ChecklistTests.swift

import { describe, it, expect } from "vitest";

import {
    addReactionKey,
    aggregateChecklist,
    canAddToChecklist,
    checklistBody,
    checklistContent,
    checklistFormattedBody,
    decodeChecklist,
    doneCount,
    isItemDone,
    isItemTickedBy,
    makeChecklist,
    GSEC_CHECKLIST_MAX_ITEM_LENGTH,
    type GsecChecklist,
    type GsecReaction,
    tickKey,
} from "./checklist";

describe("checklist codec", () => {
    it("normalizes and deduplicates when making", () => {
        const checklist = makeChecklist(
            "  Nákup \n",
            ["  mlieko ", "", "Mlieko", "chlieb\nčerstvý", "x".repeat(300)],
            true,
        )!;
        expect(checklist.title).toBe("Nákup");
        expect(checklist.items.map((i) => i.text)).toEqual([
            "mlieko",
            "chlieb čerstvý",
            "x".repeat(GSEC_CHECKLIST_MAX_ITEM_LENGTH),
        ]);
        expect(new Set(checklist.items.map((i) => i.id)).size).toBe(3);
        expect(checklist.id).toMatch(/^[0-9a-f]{12}$/);
        expect(makeChecklist("x", ["  ", ""], false)).toBeNull();
    });

    it("round-trips through the event content", () => {
        const checklist: GsecChecklist = {
            id: "abc",
            title: "Výlet <víkend>",
            items: [{ id: "1", text: "Stan & spacie vaky" }],
            allowOthersToAdd: false,
        };
        const content = JSON.parse(JSON.stringify(checklistContent(checklist)));
        expect(decodeChecklist(content)).toEqual(checklist);
    });

    it("uses the snake_case wire format with the namespaced key", () => {
        const content = checklistContent({
            id: "abc",
            title: "T",
            items: [{ id: "1", text: "a" }],
            allowOthersToAdd: true,
        });
        const inner = content["eu.geopot.gsec.checklist"] as Record<string, unknown>;
        expect(inner).toEqual({ id: "abc", title: "T", items: [{ id: "1", text: "a" }], allow_others_to_add: true });
        expect(content["msgtype"]).toBe("m.text");
        expect(content["format"]).toBe("org.matrix.custom.html");
    });

    it("has a readable fallback body", () => {
        const checklist: GsecChecklist = {
            id: "x",
            title: "Nákup",
            items: [
                { id: "1", text: "mlieko" },
                { id: "2", text: "<b>chlieb</b>" },
            ],
            allowOthersToAdd: true,
        };
        expect(checklistBody(checklist)).toBe("📋 Nákup\n☐ mlieko\n☐ <b>chlieb</b>");
        expect(checklistFormattedBody(checklist)).toBe(
            "<p><strong>📋 Nákup</strong></p><ul><li>☐ mlieko</li><li>☐ &lt;b&gt;chlieb&lt;/b&gt;</li></ul>",
        );
        expect(checklistBody({ ...checklist, title: "", items: [{ id: "1", text: "a" }] })).toBe("☐ a");
    });

    it("rejects foreign or broken content", () => {
        expect(decodeChecklist(undefined)).toBeNull();
        expect(decodeChecklist("not json")).toBeNull();
        expect(decodeChecklist({ msgtype: "m.text", body: "☐ a" })).toBeNull();
        expect(decodeChecklist({ "eu.geopot.gsec.checklist": { id: "x", items: [] } })).toBeNull();
        expect(decodeChecklist({ "eu.geopot.gsec.checklist": "x" })).toBeNull();
        expect(decodeChecklist({ "eu.geopot.gsec.checklist": { items: [{ id: "1", text: "a" }] } })).toBeNull();
        // missing optional fields default, duplicates are dropped
        const decoded = decodeChecklist({
            "eu.geopot.gsec.checklist": {
                id: "x",
                items: [
                    { id: "1", text: "a" },
                    { id: "2", text: "A" },
                ],
            },
        });
        expect(decoded?.items.length).toBe(1);
        expect(decoded?.allowOthersToAdd).toBe(false);
        expect(decoded?.title).toBe("");
        // a broken item makes the whole item list invalid (like Swift's Decodable)
        expect(
            decodeChecklist({ "eu.geopot.gsec.checklist": { id: "x", items: [{ id: "1", text: "a" }, { id: 2 }] } }),
        ).toBeNull();
    });
});

describe("checklist aggregation", () => {
    const author = "@author:geopot.eu";
    const t0 = 1_000_000_000;
    const checklist = (allowOthers: boolean): GsecChecklist => ({
        id: "c",
        title: "T",
        items: [
            { id: "1", text: "Mlieko" },
            { id: "2", text: "Chlieb" },
        ],
        allowOthersToAdd: allowOthers,
    });

    it("shows who ticked and when", () => {
        const reactions: GsecReaction[] = [
            {
                key: "✅ Mlieko",
                senders: [
                    { userId: "@b:geopot.eu", ts: t0 + 20_000 },
                    { userId: "@a:geopot.eu", ts: t0 + 10_000 },
                ],
            },
            { key: "👍", senders: [{ userId: "@a:geopot.eu", ts: t0 }] },
        ];
        const state = aggregateChecklist(checklist(false), author, reactions);
        expect(isItemDone(state.items[0])).toBe(true);
        expect(state.items[0].ticks.map((t) => t.userId)).toEqual(["@a:geopot.eu", "@b:geopot.eu"]);
        expect(isItemTickedBy(state.items[0], "@b:geopot.eu")).toBe(true);
        expect(isItemDone(state.items[1])).toBe(false);
        expect(doneCount(state)).toBe(1);
        expect([...state.consumedReactionKeys]).toEqual(["✅ Mlieko"]);
    });

    it("matches ticks case-insensitively and ignores unknown items", () => {
        const state = aggregateChecklist(checklist(false), author, [
            { key: "✅ mlieko", senders: [{ userId: "@a:geopot.eu", ts: t0 }] },
            { key: "✅ Maslo", senders: [{ userId: "@a:geopot.eu", ts: t0 }] },
        ]);
        expect(isItemDone(state.items[0])).toBe(true);
        expect(state.consumedReactionKeys.has("✅ Maslo")).toBe(false);
    });

    it("respects the 'others can add' setting", () => {
        const reactions: GsecReaction[] = [
            { key: "➕ Maslo", senders: [{ userId: "@other:geopot.eu", ts: t0 + 5000 }] },
            { key: "➕ Syr", senders: [{ userId: author, ts: t0 + 1000 }] },
            { key: "✅ Maslo", senders: [{ userId: author, ts: t0 + 9000 }] },
        ];
        const closed = aggregateChecklist(checklist(false), author, reactions);
        expect(closed.items.map((i) => i.text)).toEqual(["Mlieko", "Chlieb", "Syr"]);
        expect(closed.items[2].addedBy).toBe(author);
        expect(closed.consumedReactionKeys.has("➕ Maslo")).toBe(false);
        expect(closed.consumedReactionKeys.has("✅ Maslo")).toBe(false);
        expect(canAddToChecklist(closed, "@other:geopot.eu")).toBe(false);
        expect(canAddToChecklist(closed, author)).toBe(true);

        const open = aggregateChecklist(checklist(true), author, reactions);
        expect(open.items.map((i) => i.text)).toEqual(["Mlieko", "Chlieb", "Syr", "Maslo"]);
        expect(open.items[3].addedBy).toBe("@other:geopot.eu");
        expect(isItemDone(open.items[3])).toBe(true);
        expect(open.consumedReactionKeys).toEqual(new Set(["➕ Maslo", "➕ Syr", "✅ Maslo"]));
    });

    it("merges duplicate additions (earliest adder wins)", () => {
        const state = aggregateChecklist(checklist(true), author, [
            { key: "➕ mlieko", senders: [{ userId: author, ts: t0 }] },
            {
                key: "➕ Vajcia",
                senders: [
                    { userId: "@x:geopot.eu", ts: t0 + 3000 },
                    { userId: "@y:geopot.eu", ts: t0 + 2000 },
                ],
            },
        ]);
        expect(state.items.map((i) => i.text)).toEqual(["Mlieko", "Chlieb", "Vajcia"]);
        expect(state.items[2].addedBy).toBe("@y:geopot.eu");
        expect(state.consumedReactionKeys.has("➕ mlieko")).toBe(true);
    });

    it("validates additions", () => {
        const state = aggregateChecklist(checklist(false), author, []);
        expect(addReactionKey(state, "  Maslo ", author)).toBe("➕ Maslo");
        expect(addReactionKey(state, "mlieko", author)).toBeNull();
        expect(addReactionKey(state, "  ", author)).toBeNull();
        expect(addReactionKey(state, "Maslo", "@other:geopot.eu")).toBeNull();
        expect(tickKey(state.items[0].text)).toBe("✅ Mlieko");
    });
});
