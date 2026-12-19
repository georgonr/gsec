/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

/**
 * GSEC (R-2612): starts the per-session gsec services of batch R-2612 (web agent B) for a client and returns the
 * stop function — custom contact names (L2-19), history cutoffs (L2-18), scheduled messages (L2-09) and the
 * in-memory local search (L2-14).
 */

import { type MatrixClient } from "matrix-js-sdk/src/matrix";
import { logger } from "matrix-js-sdk/src/logger";

import { startGsecContacts } from "./contacts/gsecContacts";
import { startGsecHistory } from "./history/historyService";
import { startGsecSchedule } from "./schedule/gsecSchedule";
import { startGsecSearch } from "./search/gsecSearch";
import { MessagePreviewStore } from "../stores/message-preview";

export function startGsecR2612b(client: MatrixClient): () => void {
    const stops: Array<() => void> = [];
    const run = (name: string, start: () => () => void): void => {
        try {
            stops.push(start());
        } catch (e) {
            logger.error(`GSEC (R-2612): starting ${name} failed`, e);
        }
    };
    run("contacts", () => startGsecContacts(client));
    run("history", () =>
        startGsecHistory(client, (roomId) => {
            const room = client.getRoom(roomId);
            if (room) void MessagePreviewStore.instance.gsecRefreshPreview(room);
        }),
    );
    run("search", () => startGsecSearch(client));
    run("schedule", () => startGsecSchedule(client));
    return () => {
        for (const stop of stops.reverse()) {
            try {
                stop();
            } catch (e) {
                logger.warn("GSEC (R-2612): stopping a service failed", e);
            }
        }
    };
}
