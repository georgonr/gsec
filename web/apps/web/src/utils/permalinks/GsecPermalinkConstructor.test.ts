/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import { describe, it, expect } from "vitest";

import GsecPermalinkConstructor, {
    encodeGsecSegment,
    isGsecPermalink,
    isGsecPermalinkPrefix,
} from "./GsecPermalinkConstructor";
import { PermalinkParts } from "./PermalinkConstructor";

describe("GsecPermalinkConstructor (D111)", () => {
    const gsec = new GsecPermalinkConstructor();

    describe("builders output exactly the gsec format", () => {
        it("user", () => {
            expect(gsec.forUser("@alice:geopot.eu")).toBe("https://geopot.eu/u/@alice:geopot.eu");
        });

        it("room by alias (# encoded as %23, no via)", () => {
            expect(gsec.forRoom("#general:geopot.eu")).toBe("https://geopot.eu/r/%23general:geopot.eu");
            expect(gsec.forRoom("#general:geopot.eu", ["geopot.eu"])).toBe("https://geopot.eu/r/%23general:geopot.eu");
        });

        it("room by id with via", () => {
            expect(gsec.forRoom("!AbCd:geopot.eu", ["geopot.eu"])).toBe("https://geopot.eu/r/!AbCd:geopot.eu?via=geopot.eu");
            expect(gsec.forRoom("!AbCd:geopot.eu", ["a.org", "b.org"])).toBe(
                "https://geopot.eu/r/!AbCd:geopot.eu?via=a.org&via=b.org",
            );
            expect(gsec.forRoom("!AbCd:geopot.eu")).toBe("https://geopot.eu/r/!AbCd:geopot.eu");
        });

        it("event in a room", () => {
            expect(gsec.forEvent("!AbCd:geopot.eu", "$evtId", ["geopot.eu"])).toBe(
                "https://geopot.eu/r/!AbCd:geopot.eu/$evtId?via=geopot.eu",
            );
            expect(gsec.forEvent("#general:geopot.eu", "$evtId", ["geopot.eu"])).toBe(
                "https://geopot.eu/r/%23general:geopot.eu/$evtId",
            );
        });

        it("forEntity", () => {
            expect(gsec.forEntity("@alice:geopot.eu")).toBe("https://geopot.eu/u/@alice:geopot.eu");
            expect(gsec.forEntity("#general:geopot.eu")).toBe("https://geopot.eu/r/%23general:geopot.eu");
            expect(gsec.forEntity("!AbCd:geopot.eu")).toBe("https://geopot.eu/r/!AbCd:geopot.eu");
            expect(() => gsec.forEntity("nope")).toThrow();
        });

        it("encodes each identifier as one segment, keeping @ ! $ : literal", () => {
            expect(encodeGsecSegment("@a/b:geopot.eu")).toBe("@a%2Fb:geopot.eu");
            expect(encodeGsecSegment("$ev/ent+id")).toBe("$ev%2Fent%2Bid");
            expect(encodeGsecSegment("#a b:geopot.eu")).toBe("%23a%20b:geopot.eu");
            expect(encodeGsecSegment("!x:geopot.eu:8448")).toBe("!x:geopot.eu:8448");
        });

        it("uses the configured base without a trailing slash", () => {
            expect(new GsecPermalinkConstructor("https://www.geopot.eu/").forUser("@a:geopot.eu")).toBe(
                "https://www.geopot.eu/u/@a:geopot.eu",
            );
        });
    });

    describe("parsePermalink", () => {
        it.each([
            ["https://geopot.eu/u/@alice:geopot.eu", PermalinkParts.forUser("@alice:geopot.eu")],
            ["https://www.geopot.eu/u/@alice:geopot.eu", PermalinkParts.forUser("@alice:geopot.eu")],
            ["http://geopot.eu/u/@alice:geopot.eu", PermalinkParts.forUser("@alice:geopot.eu")],
            ["geopot.eu/u/@alice:geopot.eu", PermalinkParts.forUser("@alice:geopot.eu")],
            ["https://geopot.eu/u/%40alice%3Ageopot.eu", PermalinkParts.forUser("@alice:geopot.eu")],
            ["https://geopot.eu/u/@alice:geopot.eu/", PermalinkParts.forUser("@alice:geopot.eu")],
            ["https://geopot.eu/r/%23general:geopot.eu", PermalinkParts.forRoom("#general:geopot.eu", [])],
            ["https://geopot.eu/r/#general:geopot.eu", PermalinkParts.forRoom("#general:geopot.eu", [])],
            ["https://www.geopot.eu/r/#general:geopot.eu", PermalinkParts.forRoom("#general:geopot.eu", [])],
            ["https://geopot.eu/r/!AbCd:geopot.eu?via=geopot.eu", PermalinkParts.forRoom("!AbCd:geopot.eu", ["geopot.eu"])],
            [
                "https://geopot.eu/r/!AbCd:geopot.eu?via=a.org&via=b.org",
                PermalinkParts.forRoom("!AbCd:geopot.eu", ["a.org", "b.org"]),
            ],
            [
                "https://geopot.eu/r/!AbCd:geopot.eu/$evtId?via=geopot.eu",
                PermalinkParts.forEvent("!AbCd:geopot.eu", "$evtId", ["geopot.eu"]),
            ],
            [
                "https://geopot.eu/r/%23general:geopot.eu/$evtId",
                PermalinkParts.forEvent("#general:geopot.eu", "$evtId", []),
            ],
            ["https://geopot.eu/r/#general:geopot.eu/$evt", PermalinkParts.forEvent("#general:geopot.eu", "$evt", [])],
            ["https://geopot.eu/r/!r:geopot.eu/$ev%2Fslash", PermalinkParts.forEvent("!r:geopot.eu", "$ev/slash", [])],
            ["https://geopot.eu/r/!r:geopot.eu/$ev/slash", PermalinkParts.forEvent("!r:geopot.eu", "$ev/slash", [])],
        ])("parses %s", (url, expected) => {
            expect(gsec.parsePermalink(url)).toEqual(expected);
        });

        it.each([
            "",
            "hello",
            "https://geopot.eu/",
            "https://geopot.eu/privacy",
            "https://geopot.eu/u/",
            "https://geopot.eu/u/alice",
            "https://geopot.eu/r/general",
            "https://geopot.eu/r/!r:geopot.eu/notanevent",
            "https://evil.example/u/@alice:geopot.eu",
            "https://geopot.eu.evil.example/u/@alice:geopot.eu",
            "https://app.geopot.eu/u/@alice:geopot.eu",
        ])("rejects %s", (url) => {
            expect(() => gsec.parsePermalink(url)).toThrow();
        });

        it("round-trips every builder", () => {
            const cases: [string, PermalinkParts][] = [
                [gsec.forUser("@a/b:geopot.eu"), PermalinkParts.forUser("@a/b:geopot.eu")],
                [gsec.forRoom("#gen eral:geopot.eu"), PermalinkParts.forRoom("#gen eral:geopot.eu", [])],
                [gsec.forRoom("!AbCd:geopot.eu", ["geopot.eu"]), PermalinkParts.forRoom("!AbCd:geopot.eu", ["geopot.eu"])],
                [
                    gsec.forEvent("!AbCd:geopot.eu", "$ab/c+d", ["geopot.eu", "x.org"]),
                    PermalinkParts.forEvent("!AbCd:geopot.eu", "$ab/c+d", ["geopot.eu", "x.org"]),
                ],
                [gsec.forEvent("#g:geopot.eu", "$e", []), PermalinkParts.forEvent("#g:geopot.eu", "$e", [])],
            ];
            for (const [url, parts] of cases) {
                expect(url.startsWith("https://geopot.eu/")).toBe(true);
                expect(gsec.parsePermalink(url)).toEqual(parts);
            }
        });
    });

    it("isPermalinkHost", () => {
        expect(gsec.isPermalinkHost("geopot.eu")).toBe(true);
        expect(gsec.isPermalinkHost("www.geopot.eu")).toBe(true);
        expect(gsec.isPermalinkHost("app.geopot.eu")).toBe(false);
        expect(gsec.isPermalinkHost("example.org")).toBe(false);
    });

    it("isGsecPermalink", () => {
        expect(isGsecPermalink("https://geopot.eu/u/@a:geopot.eu")).toBe(true);
        expect(isGsecPermalink("https://geopot.eu/r/#a:geopot.eu")).toBe(true);
        expect(isGsecPermalink("https://geopot.eu/terms")).toBe(false);
        expect(isGsecPermalink("https://app.geopot.eu/#/room/#a:geopot.eu")).toBe(false);
    });

    it("isGsecPermalinkPrefix", () => {
        expect(isGsecPermalinkPrefix("https://geopot.eu")).toBe(true);
        expect(isGsecPermalinkPrefix("https://geopot.eu/")).toBe(true);
        expect(isGsecPermalinkPrefix("https://www.geopot.eu")).toBe(true);
        expect(isGsecPermalinkPrefix("https://app.geopot.eu")).toBe(false);
        expect(isGsecPermalinkPrefix("https://geopot.eu/app")).toBe(false);
        expect(isGsecPermalinkPrefix("https://element.fs.tld")).toBe(false);
        expect(isGsecPermalinkPrefix(undefined)).toBe(false);
        expect(isGsecPermalinkPrefix("not a url")).toBe(false);
    });
    // GSEC (R-2701): community links
    it("builds and parses /c/ community links", () => {
        const c = new GsecPermalinkConstructor();
        expect(c.forCommunity("!Space:geopot.eu", ["geopot.eu"])).toBe("https://geopot.eu/c/!Space:geopot.eu?via=geopot.eu");
        expect(c.forCommunity("#klub:geopot.eu", ["geopot.eu"])).toBe("https://geopot.eu/c/%23klub:geopot.eu?via=geopot.eu");
        expect(c.parsePermalink("https://geopot.eu/c/!Space:geopot.eu?via=geopot.eu")).toEqual(
            PermalinkParts.forRoom("!Space:geopot.eu", ["geopot.eu"]),
        );
        expect(c.parsePermalink("https://www.geopot.eu/c/%23klub:geopot.eu").roomIdOrAlias).toBe("#klub:geopot.eu");
        expect(c.parsePermalink("https://geopot.eu/c/#klub:geopot.eu").roomIdOrAlias).toBe("#klub:geopot.eu");
        expect(c.parsePermalink("geopot.eu/c/!S:geopot.eu").roomIdOrAlias).toBe("!S:geopot.eu");
        expect(() => c.parsePermalink("https://geopot.eu/c/!S:geopot.eu/$e")).toThrow();
        expect(() => c.parsePermalink("https://geopot.eu/c/@a:geopot.eu")).toThrow();
        expect(isGsecPermalink("https://geopot.eu/c/!S:geopot.eu")).toBe(true);
    });
});
