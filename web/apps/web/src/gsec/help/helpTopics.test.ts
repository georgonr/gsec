/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import { describe, it, expect } from "vitest";

import en from "../../i18n/strings/en_EN.json";
import { docsUrl, GSEC_HELP_TOPICS, topicKey } from "./helpTopics";

describe("help links (R-2701-UX, C/H)", () => {
    it("builds the English index and topic URLs", () => {
        expect(docsUrl()).toBe("https://geopot.eu/docs/en/");
        expect(docsUrl("calls")).toBe("https://geopot.eu/docs/en/calls");
        expect(docsUrl("first-steps")).toBe("https://geopot.eu/docs/en/first-steps");
    });

    it("has the 20 topics of the spec, in order, each titled in English", () => {
        expect(GSEC_HELP_TOPICS).toEqual([
            "first-steps",
            "account",
            "verification",
            "chats",
            "groups",
            "channels",
            "communities",
            "threads",
            "calls",
            "round-video",
            "screen-protection",
            "welcome",
            "lora",
            "notifications",
            "desktop-web",
            "install",
            "privacy",
            "faq",
            "changelog",
        ]);
        const enHelp = (en as unknown as Record<string, Record<string, string>>)["gsec_help"];
        for (const slug of GSEC_HELP_TOPICS) {
            expect(enHelp[topicKey(slug)]).toBeTruthy();
        }
        expect(enHelp["topic_verification"]).toBe("Device verification and key backup");
    });
});
