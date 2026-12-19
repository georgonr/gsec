/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import { _t } from "../../languageHandler";
import Modal from "../../Modal";
import InfoDialog from "../../components/views/dialogs/InfoDialog";

/** GSEC (R-2701): result dialogs of the community administration. */

/** The result of a bulk change: the rooms that could not be changed (no permission). */
export function showPartialResult(roomIds: string[], labelOf: (id: string) => string, key: "admin" | "remove"): void {
    if (roomIds.length === 0) return;
    const rooms = roomIds.map(labelOf).join(", ");
    Modal.createDialog(InfoDialog, {
        title: key === "admin" ? _t("gsec_communities|admins") : _t("gsec_communities|remove_member"),
        description:
            key === "admin"
                ? _t("gsec_communities|admin_partial", { rooms })
                : _t("gsec_communities|remove_failed_rooms", { rooms }),
    });
}
