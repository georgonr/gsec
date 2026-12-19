/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import React, { type JSX, useState } from "react";
import { type Room } from "matrix-js-sdk/src/matrix";
import { KnownMembership } from "matrix-js-sdk/src/types";
import { logger } from "matrix-js-sdk/src/logger";
import { copyPlainTextToClipboard } from "@element-hq/element-web-shared-utils";

import { _t } from "../../languageHandler";
import { useMatrixClientContext } from "../../contexts/MatrixClientContext";
import AccessibleButton from "../../components/views/elements/AccessibleButton";
import Modal from "../../Modal";
import ErrorDialog from "../../components/views/dialogs/ErrorDialog";
import dis from "../../dispatcher/dispatcher";
import { Action } from "../../dispatcher/actions";
import { type ViewRoomPayload } from "../../dispatcher/payloads/ViewRoomPayload";
import { leaveSpace } from "../../utils/leave-behaviour";
import { useRoomChangeCounter } from "../rooms/roomHooks";
import { GsecWelcomeSettings } from "../rooms/GsecWelcome";
import { GsecChannelCreateDialog } from "../rooms/GsecChannelCreateDialog";
import { communityLink, viaServerOf } from "./communities";
import { showPartialResult } from "./communityDialogs";
import {
    announcementsRoomIdOf,
    canManageChildren,
    communityAdmins,
    isCommunityAdmin,
    joinAnnouncements,
    roomLabel,
    setCommunityAdmin,
} from "./communityEvents";

function viewRoom(roomId: string): void {
    dis.dispatch<ViewRoomPayload>({ action: Action.ViewRoom, room_id: roomId, metricsTrigger: undefined });
}

function showError(description: string): void {
    Modal.createDialog(ErrorDialog, { title: _t("common|error"), description });
}

/** Community admins: list, add (PL 100 in the space and its rooms where possible), remove (PL 0). */
function AdminsSection({ space }: { space: Room }): JSX.Element {
    const client = useMatrixClientContext();
    const me = client.getSafeUserId();
    const [busy, setBusy] = useState(false);
    const [candidate, setCandidate] = useState("");
    const admins = communityAdmins(space);
    const iAmAdmin = isCommunityAdmin(space, me);
    const candidates = space
        .getJoinedMembers()
        .filter((m) => !admins.some((a) => a.userId === m.userId))
        .sort((a, b) => (a.name || a.userId).localeCompare(b.name || b.userId));

    const change = async (userId: string, admin: boolean): Promise<void> => {
        setBusy(true);
        try {
            const result = await setCommunityAdmin(client, space, userId, admin);
            if (result.done.length === 0) showError(_t("gsec_communities|admin_failed"));
            else showPartialResult(result.failed, (id) => roomLabel(client, id), "admin");
            setCandidate("");
        } catch (e) {
            logger.warn("gsec: changing community admins failed", e);
            showError(_t("gsec_communities|admin_failed"));
        } finally {
            setBusy(false);
        }
    };

    return (
        <div className="mx_GsecCommunityPanel_section" data-testid="gsec-community-admins">
            <h3>{_t("gsec_communities|admins")}</h3>
            <ul className="mx_GsecCommunityPanel_admins">
                {admins.map((a) => (
                    <li key={a.userId}>
                        <span title={a.userId}>{a.name}</span>
                        {iAmAdmin && (a.userId === me || admins.length > 1) && (
                            <AccessibleButton
                                kind="link_inline"
                                disabled={busy}
                                onClick={() => void change(a.userId, false)}
                            >
                                {_t("gsec_communities|admin_remove")}
                            </AccessibleButton>
                        )}
                    </li>
                ))}
            </ul>
            {iAmAdmin && candidates.length > 0 && (
                <div className="mx_GsecCommunityPanel_row">
                    <select
                        value={candidate}
                        onChange={(e) => setCandidate(e.target.value)}
                        disabled={busy}
                        aria-label={_t("gsec_communities|admin_add_placeholder")}
                    >
                        <option value="">{_t("gsec_communities|admin_add_placeholder")}</option>
                        {candidates.map((m) => (
                            <option key={m.userId} value={m.userId}>
                                {m.name || m.userId}
                            </option>
                        ))}
                    </select>
                    <AccessibleButton
                        kind="primary_outline"
                        disabled={busy || !candidate}
                        onClick={() => void change(candidate, true)}
                    >
                        {_t("gsec_communities|admin_add")}
                    </AccessibleButton>
                </div>
            )}
            <p className="mx_GsecCommunityPanel_footer">{_t("gsec_communities|admins_footer")}</p>
        </div>
    );
}

/**
 * GSEC (R-2701, part A): on the community screen (the landing page of the space), above the list of its groups and
 * channels — the announcements channel, the invite link, leaving; for admins also the admins, the welcome message
 * (stored in the announcements channel) and a new channel in the community. Name, description and icon are edited in
 * the space settings.
 */
export function GsecCommunityPanel({ space }: { space: Room }): JSX.Element | null {
    const client = useMatrixClientContext();
    useRoomChangeCounter(space);
    const [copied, setCopied] = useState(false);
    const [opening, setOpening] = useState(false);
    if (space.getMyMembership() !== KnownMembership.Join) return null;
    const me = client.getSafeUserId();
    const announcementsId = announcementsRoomIdOf(space);
    const announcements = announcementsId ? client.getRoom(announcementsId) : null;
    const link = communityLink(space.getCanonicalAlias() ?? space.roomId, [viaServerOf(me)]);

    const openAnnouncements = async (): Promise<void> => {
        if (!announcementsId) return;
        setOpening(true);
        try {
            const room = await joinAnnouncements(client, space);
            viewRoom(room?.roomId ?? announcementsId);
        } catch (e) {
            logger.warn("gsec: opening the announcements failed", e);
            showError(_t("gsec_communities|join_failed"));
        } finally {
            setOpening(false);
        }
    };

    const onCopy = async (): Promise<void> => {
        if (await copyPlainTextToClipboard(link)) {
            setCopied(true);
            window.setTimeout(() => setCopied(false), 2000);
        }
    };

    return (
        <div className="mx_GsecCommunityPanel" data-testid="gsec-community-panel">
            <div className="mx_GsecCommunityPanel_row">
                {announcementsId && (
                    <AccessibleButton kind="primary" disabled={opening} onClick={() => void openAnnouncements()}>
                        📣 {announcements?.name ?? _t("gsec_communities|announcements_name")}
                    </AccessibleButton>
                )}
                <AccessibleButton kind="primary_outline" onClick={() => void onCopy()} title={link}>
                    🔗 {copied ? _t("gsec_communities|link_copied") : _t("gsec_communities|copy_link")}
                </AccessibleButton>
                {canManageChildren(space, me) && (
                    <AccessibleButton
                        kind="primary_outline"
                        onClick={() => {
                            Modal.createDialog(GsecChannelCreateDialog, { community: space });
                        }}
                    >
                        📣 {_t("gsec_communities|new_channel")}
                    </AccessibleButton>
                )}
                <AccessibleButton kind="danger_outline" onClick={() => leaveSpace(space)}>
                    {_t("gsec_communities|leave")}
                </AccessibleButton>
            </div>
            <div className="mx_GsecCommunityPanel_link">
                {_t("gsec_communities|invite_link")}: <code>{link}</code>
            </div>
            <AdminsSection space={space} />
            {announcements && announcements.getMyMembership() === KnownMembership.Join && (
                <GsecWelcomeSettings room={announcements} description={_t("gsec_communities|welcome_footer")} />
            )}
        </div>
    );
}
