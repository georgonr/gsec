/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import React, { type JSX, useContext } from "react";
import { EventType, type IEventRelation, type Room, THREAD_RELATION_TYPE } from "matrix-js-sdk/src/matrix";
import { ListBulletedIcon } from "@vector-im/compound-design-tokens/assets/web/icons";

import { _t } from "../../languageHandler";
import { CollapsibleButton, OverflowMenuContext } from "../../components/views/rooms/CollapsibleButton";
import Modal from "../../Modal";
import { useMatrixClientContext } from "../../contexts/MatrixClientContext";
import ErrorDialog from "../../components/views/dialogs/ErrorDialog";
import { GsecChecklistDialog } from "./GsecChecklistDialog";

interface Props {
    room: Room;
    relation?: IEventRelation;
}

/** GSEC (R-2612, L2-08): "Checklist" in the composer's more-options menu. */
export function GsecChecklistButton({ room, relation }: Props): JSX.Element {
    const closeOverflowMenu = useContext(OverflowMenuContext);
    const client = useMatrixClientContext();

    const onClick = (): void => {
        closeOverflowMenu?.();
        if (!room.currentState.maySendEvent(EventType.RoomMessage, client.getSafeUserId())) {
            Modal.createDialog(ErrorDialog, {
                title: _t("common|error"),
                description: _t("gsec_checklist|send_failed"),
            });
            return;
        }
        const threadId = relation?.rel_type === THREAD_RELATION_TYPE.name ? relation.event_id : undefined;
        Modal.createDialog(GsecChecklistDialog, { room, threadId });
    };

    return (
        <CollapsibleButton className="mx_MessageComposer_button" onClick={onClick} title={_t("gsec_checklist|title")}>
            <ListBulletedIcon />
        </CollapsibleButton>
    );
}
