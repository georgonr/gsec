/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

/**
 * GSEC (R-2701-UX, C/H): "Help" — the list of topics, each opening its geopot.eu page in the system browser
 * (desktop: the default browser; web: a new tab) — and the "More in Help" link.
 */

import React, { type JSX } from "react";

import { _t, _td } from "../../languageHandler";
import BaseDialog from "../../components/views/dialogs/BaseDialog";
import Modal from "../../Modal";
import { docsUrl, GSEC_HELP_TOPICS, type GsecHelpTopic } from "./helpTopics";

/** The topic titles (`gsec_help|topic_<slug with _>`), listed literally for the i18n tooling. */
const TOPIC_TITLES: Record<GsecHelpTopic, TranslationKey> = {
    "first-steps": _td("gsec_help|topic_first_steps"),
    "account": _td("gsec_help|topic_account"),
    "verification": _td("gsec_help|topic_verification"),
    "chats": _td("gsec_help|topic_chats"),
    "groups": _td("gsec_help|topic_groups"),
    "channels": _td("gsec_help|topic_channels"),
    "communities": _td("gsec_help|topic_communities"),
    "threads": _td("gsec_help|topic_threads"),
    "calls": _td("gsec_help|topic_calls"),
    "round-video": _td("gsec_help|topic_round_video"),
    "screen-protection": _td("gsec_help|topic_screen_protection"),
    "welcome": _td("gsec_help|topic_welcome"),
    "lora": _td("gsec_help|topic_lora"),
    "notifications": _td("gsec_help|topic_notifications"),
    "desktop-web": _td("gsec_help|topic_desktop_web"),
    "install": _td("gsec_help|topic_install"),
    "privacy": _td("gsec_help|topic_privacy"),
    "faq": _td("gsec_help|topic_faq"),
    "changelog": _td("gsec_help|topic_changelog"),
};

/** The help URL (English documentation). */
export function gsecDocsUrl(slug?: GsecHelpTopic): string {
    return docsUrl(slug);
}

/** Opens a help page outside the app (Electron routes target=_blank links to the system browser). */
export function openGsecDocs(slug?: GsecHelpTopic): void {
    window.open(gsecDocsUrl(slug), "_blank", "noopener,noreferrer");
}

/** The topic links and the documentation index link (dialog and Settings → Help & About). */
export function GsecHelpTopics(): JSX.Element {
    return (
        <>
            <ul className="mx_GsecHelpTopics" data-testid="gsec-help-topics">
                {GSEC_HELP_TOPICS.map((slug) => (
                    <li key={slug}>
                        <a href={gsecDocsUrl(slug)} target="_blank" rel="noreferrer noopener">
                            {_t(TOPIC_TITLES[slug])}
                        </a>
                    </li>
                ))}
            </ul>
            <p className="mx_GsecHelpTopics_docs">
                <a href={gsecDocsUrl()} target="_blank" rel="noreferrer noopener" data-testid="gsec-help-docs">
                    {_t("gsec_help|documentation")} ↗
                </a>
            </p>
        </>
    );
}

export function GsecHelpDialog({ onFinished }: { onFinished: () => void }): JSX.Element {
    return (
        <BaseDialog
            className="mx_GsecHelpDialog"
            title={_t("gsec_help|title")}
            onFinished={onFinished}
            contentId="mx_GsecHelpDialog_content"
        >
            <div className="mx_Dialog_content" id="mx_GsecHelpDialog_content">
                <p className="mx_GsecHint">{_t("gsec_help|intro")}</p>
                <GsecHelpTopics />
            </div>
        </BaseDialog>
    );
}

export function showGsecHelp(): void {
    Modal.createDialog(GsecHelpDialog, {});
}

/** "More in Help": a small link to one help page. */
export function GsecHelpMoreLink({ topic }: { topic: GsecHelpTopic }): JSX.Element {
    return (
        <a
            className="mx_GsecHelpMore"
            href={gsecDocsUrl(topic)}
            target="_blank"
            rel="noreferrer noopener"
            data-testid={`gsec-help-more-${topic}`}
        >
            {_t("gsec_help|more")}
        </a>
    );
}
