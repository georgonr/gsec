/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import { beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

const { handlers, storeValues } = vi.hoisted(() => ({
    handlers: {} as Record<string, (...args: unknown[]) => unknown>,
    storeValues: {} as Record<string, unknown>,
}));

vi.mock("electron", () => ({
    ipcMain: {
        handle: vi.fn((channel: string, cb: (...a: unknown[]) => unknown) => {
            handlers[channel] = cb;
        }),
    },
}));

vi.mock("./store.js", () => ({
    default: { instance: { get: (key: string) => storeValues[key] } },
}));

describe("gsec screen protection (D96)", () => {
    const webContents = {};
    const setContentProtection = vi.fn();

    beforeAll(async () => {
        await import("./gsec-screen-protection.js");
    });

    beforeEach(() => {
        setContentProtection.mockClear();
        storeValues.enableContentProtection = false;
        global.mainWindow = { webContents, setContentProtection } as any;
    });

    it("protects the window while a protected chat is open, then restores the user's setting", async () => {
        await expect(handlers["gsecScreenProtection"]({ sender: webContents }, true)).resolves.toBe(true);
        expect(setContentProtection).toHaveBeenLastCalledWith(true);

        await expect(handlers["gsecScreenProtection"]({ sender: webContents }, false)).resolves.toBe(false);
        expect(setContentProtection).toHaveBeenLastCalledWith(false);

        storeValues.enableContentProtection = true;
        await handlers["gsecScreenProtection"]({ sender: webContents }, false);
        expect(setContentProtection).toHaveBeenLastCalledWith(true);
    });

    it("ignores other web contents and non-boolean values", async () => {
        await expect(handlers["gsecScreenProtection"]({ sender: {} }, true)).resolves.toBe(false);
        expect(setContentProtection).not.toHaveBeenCalled();

        await handlers["gsecScreenProtection"]({ sender: webContents }, "yes");
        expect(setContentProtection).toHaveBeenLastCalledWith(false);
    });
});
