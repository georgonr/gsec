/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

/**
 * GSEC (R-2701-UX, C/H): help lives on the web — `https://geopot.eu/docs/en/<slug>` (gSec is English only). The app
 * only lists the topics and opens their pages (no duplicated text).
 */

export const GSEC_DOCS_BASE = "https://geopot.eu/docs/";

/** The topic slugs in the order of the spec (C/H), with their i18n keys (`gsec_help|topic_<key>`). */
export const GSEC_HELP_TOPICS = [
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
] as const;

export type GsecHelpTopic = (typeof GSEC_HELP_TOPICS)[number];

/** The documentation index (`slug` omitted) or a topic page, always the English documentation. */
export function docsUrl(slug?: GsecHelpTopic): string {
    return `${GSEC_DOCS_BASE}en/${slug ?? ""}`;
}

/** The i18n key suffix of a topic title (`first-steps` → `topic_first_steps`). */
export function topicKey(slug: GsecHelpTopic): string {
    return "topic_" + slug.replace(/-/g, "_");
}
