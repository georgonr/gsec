/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

/**
 * GSEC (R-2701): starts the per-session gsec services of release 27.01 for a client and returns the stop function —
 * joining the announcements channel with a community (part A) and re-posting welcome messages after joins (B1).
 */

import { type MatrixClient } from "matrix-js-sdk/src/matrix";
import { logger } from "matrix-js-sdk/src/logger";

import { startGsecCommunities } from "./communities/communityService";
import { startGsecWelcome } from "./rooms/welcomeEvents";

export function startGsecR2701(client: MatrixClient): () => void {
    const stops: Array<() => void> = [];
    for (const [name, start] of [
        ["communities", startGsecCommunities],
        ["welcome", startGsecWelcome],
    ] as const) {
        try {
            stops.push(start(client));
        } catch (e) {
            logger.error(`GSEC (R-2701): starting ${name} failed`, e);
        }
    }
    return () => {
        for (const stop of stops.reverse()) {
            try {
                stop();
            } catch (e) {
                logger.warn("GSEC (R-2701): stopping a service failed", e);
            }
        }
    };
}
