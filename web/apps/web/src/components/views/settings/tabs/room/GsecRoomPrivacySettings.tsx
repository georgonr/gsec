/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import React, { type JSX, useState } from "react";
import { type Room } from "matrix-js-sdk/src/matrix";
import { logger } from "matrix-js-sdk/src/logger";
import { SettingsToggleInput } from "@vector-im/compound-web";

import { _t } from "../../../../../languageHandler";
import { useMatrixClientContext } from "../../../../../contexts/MatrixClientContext";
import { useRoomState } from "../../../../../hooks/useRoomState";
import StyledRadioGroup from "../../../elements/StyledRadioGroup";
import SettingsFieldset from "../../SettingsFieldset";
import { Caption } from "../../../typography/Caption";
import Modal from "../../../../../Modal";
import ErrorDialog from "../../../dialogs/ErrorDialog";
import {
    canChangeRetention,
    canChangeScreenProtection,
    getRoomMaxLifetime,
    isScreenProtectionEnabled,
    GSEC_RETENTION_CHOICES,
    retentionLabel,
    setRoomRetention,
    setScreenProtection,
} from "../../../../../utils/gsecRoomPrivacy";

interface Props {
    room: Room;
}

/**
 * GSEC (D95, D96): "Disappearing messages" and "Screen protection" of a chat (DM or group), shown in the room
 * settings Security & Privacy tab. Read-only for members who may not send the state event.
 */
export function GsecRoomPrivacySettings({ room }: Props): JSX.Element {
    const client = useMatrixClientContext();
    const { maxLifetime, mayChangeRetention, screenProtection, mayChangeScreenProtection } = useRoomState(
        room,
        (state) => ({
            maxLifetime: getRoomMaxLifetime(state),
            mayChangeRetention: canChangeRetention(room, client),
            screenProtection: isScreenProtectionEnabled(state),
            mayChangeScreenProtection: canChangeScreenProtection(room, client),
        }),
    );
    const [busy, setBusy] = useState(false);

    const current = String(maxLifetime ?? 0);
    const definitions: { value: string; label: string }[] = GSEC_RETENTION_CHOICES.map((ms) => ({
        value: String(ms),
        label: retentionLabel(ms),
    }));
    // A value set by another client: show it as the selected "Custom (…)" choice.
    if (!definitions.some((d) => d.value === current)) {
        definitions.push({ value: current, label: retentionLabel(maxLifetime) });
    }

    const onRetentionChange = async (value: string): Promise<void> => {
        setBusy(true);
        try {
            await setRoomRetention(client, room.roomId, Number(value));
        } catch (e) {
            logger.error("Failed to change disappearing messages", e);
            Modal.createDialog(ErrorDialog, {
                title: _t("common|error"),
                description: _t("gsec_room_privacy|retention_error"),
            });
        } finally {
            setBusy(false);
        }
    };

    const onScreenProtectionChange = async (ev: React.ChangeEvent<HTMLInputElement>): Promise<void> => {
        const enabled = ev.target.checked;
        setBusy(true);
        try {
            await setScreenProtection(client, room.roomId, enabled);
        } catch (e) {
            logger.error("Failed to change screen protection", e);
            Modal.createDialog(ErrorDialog, {
                title: _t("common|error"),
                description: _t("gsec_room_privacy|screen_protection_error"),
            });
        } finally {
            setBusy(false);
        }
    };

    // In a browser nothing can stop a screenshot; gsec desktop (Electron) uses content protection.
    const isBrowser = !window.electron;

    return (
        <>
            <SettingsFieldset
                legend={_t("gsec_room_privacy|retention_title")}
                description={_t("gsec_room_privacy|retention_description")}
            >
                <StyledRadioGroup
                    name="gsecRetention"
                    value={current}
                    onChange={(value) => void onRetentionChange(value)}
                    disabled={busy || !mayChangeRetention}
                    definitions={definitions}
                />
                {!mayChangeRetention && <Caption>{_t("gsec_room_privacy|read_only")}</Caption>}
            </SettingsFieldset>
            <SettingsFieldset legend={_t("gsec_room_privacy|screen_protection_title")}>
                <SettingsToggleInput
                    name="gsec-screen-protection"
                    checked={screenProtection}
                    onChange={(ev) => void onScreenProtectionChange(ev)}
                    disabled={busy || !mayChangeScreenProtection}
                    label={_t("gsec_room_privacy|screen_protection_title")}
                    helpMessage={_t("gsec_room_privacy|screen_protection_description")}
                />
                {isBrowser && <Caption>{_t("gsec_room_privacy|screen_protection_web_notice")}</Caption>}
                {!mayChangeScreenProtection && <Caption>{_t("gsec_room_privacy|read_only")}</Caption>}
            </SettingsFieldset>
        </>
    );
}
