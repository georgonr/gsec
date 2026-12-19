/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import React, { type JSX, useState } from "react";
import { type Room } from "matrix-js-sdk/src/matrix";
import { logger } from "matrix-js-sdk/src/logger";

import { _t } from "../../languageHandler";
import BaseDialog from "../../components/views/dialogs/BaseDialog";
import DialogButtons from "../../components/views/elements/DialogButtons";
import Field from "../../components/views/elements/Field";
import StyledCheckbox from "../../components/views/elements/StyledCheckbox";
import AccessibleButton from "../../components/views/elements/AccessibleButton";
import { MatrixClientPeg } from "../../MatrixClientPeg";
import { checklistContent, makeChecklist, GSEC_CHECKLIST_MAX_ITEMS } from "./checklist";

interface Props {
    room: Room;
    /** Root of the thread the checklist is sent into, if any. */
    threadId?: string;
    onFinished: (sent?: boolean) => void;
}

/** GSEC (R-2612, L2-08): "New checklist" — title, items, "Others can add items". */
export function GsecChecklistDialog({ room, threadId, onFinished }: Props): JSX.Element {
    // Modal.createDialog renders this outside MatrixClientContext (BaseDialog only provides it to its children).
    const client = MatrixClientPeg.safeGet();
    const [title, setTitle] = useState("");
    const [items, setItems] = useState<{ key: number; text: string }[]>([
        { key: 0, text: "" },
        { key: 1, text: "" },
    ]);
    const [nextKey, setNextKey] = useState(2);
    const [allowOthers, setAllowOthers] = useState(true);
    const [busy, setBusy] = useState(false);
    const [error, setError] = useState<string | null>(null);

    const checklist = makeChecklist(
        title,
        items.map((i) => i.text),
        allowOthers,
    );

    const setItem = (key: number, text: string): void => {
        setItems((current) => current.map((item) => (item.key === key ? { key, text } : item)));
    };
    const addItem = (): void => {
        setItems((current) => [...current, { key: nextKey, text: "" }]);
        setNextKey(nextKey + 1);
    };

    const onCreate = async (): Promise<void> => {
        if (!checklist) return;
        setBusy(true);
        setError(null);
        try {
            await client.sendMessage(room.roomId, threadId ?? null, checklistContent(checklist) as never);
            onFinished(true);
        } catch (e) {
            logger.warn("gsec: sending the checklist failed", e);
            setError(_t("gsec_checklist|send_failed"));
            setBusy(false);
        }
    };

    return (
        <BaseDialog
            className="mx_GsecChecklistDialog"
            title={_t("gsec_checklist|new")}
            onFinished={() => onFinished(false)}
            contentId="mx_GsecChecklistDialog_content"
        >
            <div className="mx_Dialog_content" id="mx_GsecChecklistDialog_content">
                <Field
                    label={_t("gsec_checklist|title_header")}
                    placeholder={_t("gsec_checklist|title_placeholder")}
                    value={title}
                    maxLength={120}
                    autoFocus
                    onChange={(ev: React.ChangeEvent<HTMLInputElement>) => setTitle(ev.target.value)}
                />
                <h4>{_t("gsec_checklist|items_header")}</h4>
                {items.map((item) => (
                    <div className="mx_GsecChecklistDialog_item" key={item.key}>
                        <Field
                            label={_t("gsec_checklist|item_placeholder")}
                            value={item.text}
                            maxLength={200}
                            onChange={(ev: React.ChangeEvent<HTMLInputElement>) => setItem(item.key, ev.target.value)}
                        />
                        {items.length > 1 && (
                            <AccessibleButton
                                kind="danger_inline"
                                onClick={() => setItems((current) => current.filter((i) => i.key !== item.key))}
                                aria-label={_t("gsec_checklist|remove_item")}
                                title={_t("gsec_checklist|remove_item")}
                            >
                                ✕
                            </AccessibleButton>
                        )}
                    </div>
                ))}
                {items.length < GSEC_CHECKLIST_MAX_ITEMS && (
                    <AccessibleButton kind="link_inline" onClick={addItem}>
                        + {_t("gsec_checklist|add_item")}
                    </AccessibleButton>
                )}
                <StyledCheckbox
                    className="mx_GsecChecklistDialog_allowOthers"
                    checked={allowOthers}
                    onChange={(ev) => setAllowOthers(ev.target.checked)}
                    description={
                        allowOthers
                            ? _t("gsec_checklist|allow_others_footer_on")
                            : _t("gsec_checklist|allow_others_footer_off")
                    }
                >
                    {_t("gsec_checklist|allow_others")}
                </StyledCheckbox>
                {error && <div className="mx_GsecError">{error}</div>}
            </div>
            <DialogButtons
                primaryButton={_t("gsec_checklist|create")}
                primaryDisabled={!checklist || busy}
                onPrimaryButtonClick={() => void onCreate()}
                onCancel={() => onFinished(false)}
            />
        </BaseDialog>
    );
}
