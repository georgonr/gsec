/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

/* GSEC (R-2701): gsec search survives a reload, per account, and forgets what is no longer allowed. */

import { describe, it, expect, beforeEach, afterEach } from "vitest";
import { IDBFactory } from "fake-indexeddb";
import { webcrypto } from "node:crypto";
import {
    ClientEvent,
    EventType,
    type MatrixClient,
    MatrixEvent,
    MsgType,
    RoomEvent,
    TypedEventEmitter,
} from "matrix-js-sdk/src/matrix";

import { gsecSearchIndex, gsecSearchPersistent, startGsecSearch } from "./gsecSearch";
import { type PersistentSearchStore, type SearchStoreDeps } from "./searchStore";
import { GsecHistoryCutoffStore } from "../history/historyCutoffStore";

interface FakeRoom {
    roomId: string;
    currentState: { getStateEvents: () => undefined };
    getMyMembership: () => string;
    getLiveTimeline: () => { getEvents: () => MatrixEvent[] };
    findEventById: () => undefined;
}

function fakeClient(rooms: FakeRoom[], userId = "@alice:geopot.eu", deviceId = "DEVICEA"): MatrixClient {
    const emitter = new TypedEventEmitter<string, Record<string, (...args: unknown[]) => void>>();
    return Object.assign(emitter, {
        getUserId: () => userId,
        getDeviceId: () => deviceId,
        getRoom: (id: string) => rooms.find((r) => r.roomId === id) ?? null,
        getRooms: () => rooms,
        isInitialSyncComplete: () => true,
    }) as unknown as MatrixClient;
}

function room(roomId: string, events: MatrixEvent[] = [], membership = "join"): FakeRoom {
    return {
        roomId,
        currentState: { getStateEvents: () => undefined },
        getMyMembership: () => membership,
        getLiveTimeline: () => ({ getEvents: () => events }),
        findEventById: () => undefined,
    };
}

function text(roomId: string, eventId: string, body: string, ts = 1_764_000_000_000): MatrixEvent {
    return new MatrixEvent({
        type: EventType.RoomMessage,
        room_id: roomId,
        event_id: eventId,
        sender: "@bob:geopot.eu",
        origin_server_ts: ts,
        content: { msgtype: MsgType.Text, body },
    });
}

const emit = (client: MatrixClient, name: string, ...args: unknown[]): void => {
    (client as unknown as TypedEventEmitter<string, Record<string, (...a: unknown[]) => void>>).emit(name, ...args);
};

/** Starts search and waits until the persisted index is loaded. */
async function start(client: MatrixClient, deps: SearchStoreDeps): Promise<() => void> {
    let stop!: () => void;
    await new Promise<PersistentSearchStore | null>((resolve) => {
        stop = startGsecSearch(client, { storeDeps: deps, flushDelayMs: 1, onReady: resolve });
    });
    return stop;
}

const settle = (): Promise<void> => new Promise((r) => setTimeout(r, 30));

describe("GSEC (R-2701) gsec search persistence", () => {
    let deps: SearchStoreDeps;

    beforeEach(() => {
        deps = {
            idb: new IDBFactory(),
            subtle: webcrypto.subtle as unknown as SubtleCrypto,
            randomBytes: (n) => webcrypto.getRandomValues(new Uint8Array(n)),
        };
        GsecHistoryCutoffStore.instance.configure(null);
    });

    afterEach(() => {
        GsecHistoryCutoffStore.instance.configure(null);
    });

    it("finds after a reload what was indexed before it (live messages too)", async () => {
        const r = room("!a:geopot.eu", [text("!a:geopot.eu", "$1", "Čakám na Ľuboša")]);
        const client = fakeClient([r]);
        let stop = await start(client, deps);
        expect(gsecSearchPersistent()).toBe(true);
        emit(client, RoomEvent.Timeline, text("!a:geopot.eu", "$2", "Live správa o pizze"));
        await settle();
        stop();
        await settle();
        expect(gsecSearchIndex.count).toBe(0); // memory is gone

        // "Reload": the room timeline is empty now (nothing loaded yet).
        const reloaded = fakeClient([room("!a:geopot.eu")]);
        stop = await start(reloaded, deps);
        expect(gsecSearchIndex.search("cakam lub").map((h) => h.message.eventId)).toEqual(["$1"]);
        expect(gsecSearchIndex.search("pizz").map((h) => h.message.eventId)).toEqual(["$2"]);
        stop();
    });

    it("redactions are removed from the stored index", async () => {
        const client = fakeClient([room("!a:geopot.eu", [text("!a:geopot.eu", "$1", "zmaž ma")])]);
        let stop = await start(client, deps);
        emit(
            client,
            RoomEvent.Redaction,
            new MatrixEvent({ type: EventType.RoomRedaction, room_id: "!a:geopot.eu", redacts: "$1", content: {} }),
        );
        await settle();
        stop();
        await settle();
        stop = await start(fakeClient([room("!a:geopot.eu")]), deps);
        expect(gsecSearchIndex.search("zmaz")).toEqual([]);
        stop();
    });

    it("another account on the same browser does not see the index", async () => {
        let stop = await start(fakeClient([room("!a:geopot.eu", [text("!a:geopot.eu", "$1", "tajné")])]), deps);
        await settle();
        stop();
        await settle();
        stop = await start(fakeClient([room("!a:geopot.eu")], "@eve:geopot.eu", "DEVICEE"), deps);
        expect(gsecSearchIndex.search("tajne")).toEqual([]);
        stop();
    });

    it("drops stored rows of rooms that were left, are unknown or were cut off", async () => {
        let stop = await start(
            fakeClient([
                room("!keep:geopot.eu", [
                    text("!keep:geopot.eu", "$old", "stará jablko", 1000),
                    text("!keep:geopot.eu", "$new", "nová jablko", 5000),
                ]),
                room("!left:geopot.eu", [text("!left:geopot.eu", "$l", "odišiel jablko")]),
                room("!gone:geopot.eu", [text("!gone:geopot.eu", "$g", "zmizla jablko")]),
            ]),
            deps,
        );
        await settle();
        stop();
        await settle();

        GsecHistoryCutoffStore.instance.apply("!keep:geopot.eu", {
            version: 1,
            clearedBeforeTs: 2000,
            clearedBeforeEvent: "$old",
        });
        stop = await start(fakeClient([room("!keep:geopot.eu"), room("!left:geopot.eu", [], "leave")]), deps);
        await settle();
        expect(gsecSearchIndex.search("jablko").map((h) => h.message.eventId)).toEqual(["$new"]);
        stop();
        await settle();
        // …and they are gone from the stored index too.
        stop = await start(fakeClient([room("!keep:geopot.eu"), room("!gone:geopot.eu")]), deps);
        expect(gsecSearchIndex.search("jablko").map((h) => h.message.eventId)).toEqual(["$new"]);
        stop();
    });

    it("without IndexedDB it works in memory as in 26.12", async () => {
        const client = fakeClient([room("!a:geopot.eu", [text("!a:geopot.eu", "$1", "len v pamäti")])]);
        let stop!: () => void;
        await new Promise((resolve) => {
            stop = startGsecSearch(client, { storeDeps: null, onReady: resolve });
        });
        expect(gsecSearchPersistent()).toBe(false);
        expect(gsecSearchIndex.search("pamati")).toHaveLength(1);
        emit(client, ClientEvent.Sync);
        stop();
    });
});
