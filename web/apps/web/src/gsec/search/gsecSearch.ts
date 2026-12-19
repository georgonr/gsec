/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

/**
 * GSEC (R-2612, L2-14): feeds the in-memory search index from the decrypted events this client holds (live sync,
 * loaded history, "load older messages" in the search dialog). Edits replace, redactions remove; rooms with
 * disappearing messages are never indexed; a history cutoff (L2-18) drops the rows before it.
 *
 * GSEC (R-2701): the index is also kept encrypted in IndexedDB (searchStore.ts) per account, loaded on start and
 * updated with every change; after the first sync rows of rooms that are gone, became disappearing or were cut
 * off are dropped. Logout deletes it (Lifecycle.clearStorage → deleteGsecSearchDatabase).
 */

import { logger } from "matrix-js-sdk/src/logger";
import {
    type MatrixClient,
    type MatrixEvent,
    type Room,
    ClientEvent,
    EventType,
    MatrixEventEvent,
    MsgType,
    RelationType,
    RoomEvent,
} from "matrix-js-sdk/src/matrix";

import { type IndexedMessage, type IndexedMessageKind, MessageSearchIndex, sameMessage } from "./searchIndex";
import { PersistentSearchStore, type SearchStoreDeps, browserSearchStoreDeps } from "./searchStore";
import { getRoomMaxLifetime } from "../../utils/gsecRoomPrivacy";
import { HISTORY_CUTOFF_ADVANCED, GsecHistoryCutoffStore } from "../history/historyCutoffStore";
import { GsecNicknameStore } from "../contacts/nicknameStore";

export const gsecSearchIndex = new MessageSearchIndex();

/** GSEC (R-2701): the encrypted persisted index of the running session, if this browser can keep one. */
let persistentStore: PersistentSearchStore | null = null;

/** GSEC (R-2701): whether the index of this session is kept (encrypted) across reloads. */
export function gsecSearchPersistent(): boolean {
    return !!persistentStore && !persistentStore.isClosed;
}

const KIND_BY_MSGTYPE: Record<string, IndexedMessageKind> = {
    [MsgType.Text]: "text",
    [MsgType.Notice]: "notice",
    [MsgType.Emote]: "emote",
    [MsgType.Image]: "image",
    [MsgType.Video]: "video",
    [MsgType.Audio]: "audio",
    [MsgType.File]: "file",
    [MsgType.Location]: "location",
};

/** The index row for an event, or null when the event is not searchable. */
export function messageFor(event: MatrixEvent): IndexedMessage | null {
    const roomId = event.getRoomId();
    const eventId = event.getId();
    const sender = event.getSender();
    if (!roomId || !eventId || !sender || eventId.startsWith("~")) return null;
    if (event.isRedacted() || event.isDecryptionFailure() || event.isState()) return null;
    if (event.isRelation(RelationType.Replace)) return null;
    const type = event.getType();
    const content = event.getContent();
    let kind: IndexedMessageKind | undefined;
    let body: unknown = content["body"];
    if (type === EventType.RoomMessage) {
        kind = KIND_BY_MSGTYPE[String(content["msgtype"])];
        if (kind === "audio" && content["org.matrix.msc3245.voice"] !== undefined) kind = "voice";
    } else if (type === EventType.Sticker) {
        kind = "sticker";
    } else if (type === "m.poll.start" || type === "org.matrix.msc3381.poll.start") {
        kind = "poll";
        const question = (content["m.poll.start"] ?? content["org.matrix.msc3381.poll.start"]) as
            | { question?: { "body"?: string; "m.text"?: string } }
            | undefined;
        body = question?.question?.body ?? question?.question?.["m.text"] ?? content["body"];
    }
    if (!kind || typeof body !== "string" || !body.trim()) return null;
    // The newest edit replaces the text.
    const replacing = event.replacingEvent();
    const newContent = replacing?.getContent()["m.new_content"] as { body?: unknown } | undefined;
    if (typeof newContent?.body === "string") body = newContent.body;
    return { eventId, roomId, senderId: sender, ts: event.getTs(), kind, body: body as string };
}

function roomIndexable(room: Room | null | undefined): boolean {
    if (!room) return false;
    if (GsecNicknameStore.instance.isPrivateStoreRoom(room.roomId)) return false;
    return getRoomMaxLifetime(room.currentState) === null;
}

export function indexEvent(client: MatrixClient, event: MatrixEvent): void {
    const room = client.getRoom(event.getRoomId());
    const id = event.getId();
    if (!id) return;
    // An edit: re-index the original.
    const relation = event.getRelation();
    if (relation?.rel_type === RelationType.Replace && relation.event_id) {
        const original = room?.findEventById(relation.event_id);
        if (original) indexEvent(client, original);
        return;
    }
    if (!roomIndexable(room)) {
        gsecSearchIndex.remove(id);
        return;
    }
    if (GsecHistoryCutoffStore.instance.hides(event)) {
        gsecSearchIndex.remove(id);
        return;
    }
    const message = messageFor(event);
    if (message) gsecSearchIndex.upsert(message);
    else gsecSearchIndex.remove(id);
}

function indexRoom(client: MatrixClient, room: Room): void {
    for (const event of room.getLiveTimeline().getEvents()) indexEvent(client, event);
}

/** Pages back a room's history to index more (the search dialog's "load older messages"). */
export async function loadOlder(client: MatrixClient, roomId: string, pages = 3): Promise<void> {
    const room = client.getRoom(roomId);
    if (!room || !roomIndexable(room)) return;
    for (let i = 0; i < pages; i++) {
        const before = room.getLiveTimeline().getEvents().length;
        await client.scrollback(room, 50);
        const events = room.getLiveTimeline().getEvents();
        await Promise.all(events.map((e) => client.decryptEventIfNeeded(e)));
        indexRoom(client, room);
        if (events.length === before) break;
    }
}

export interface StartGsecSearchOptions {
    /** IndexedDB + WebCrypto for the persisted index (tests pass fake-indexeddb); null = memory only. */
    storeDeps?: SearchStoreDeps | null;
    flushDelayMs?: number;
    /** Resolves once the persisted index is loaded (or known to be unavailable). */
    onReady?: (store: PersistentSearchStore | null) => void;
}

/** GSEC (R-2701): rows from the persisted index that are not allowed any more are dropped after the first sync. */
function prunePersisted(client: MatrixClient): void {
    for (const roomId of gsecSearchIndex.roomIds()) {
        const room = client.getRoom(roomId);
        const membership = room?.getMyMembership();
        if (!room || !roomIndexable(room) || membership === "leave" || membership === "ban") {
            gsecSearchIndex.removeRoom(roomId);
            continue;
        }
        const marker = GsecHistoryCutoffStore.instance.marker(roomId);
        if (marker) gsecSearchIndex.removeRoom(roomId, marker.clearedBeforeTs);
    }
}

export function startGsecSearch(client: MatrixClient, options: StartGsecSearchOptions = {}): () => void {
    gsecSearchIndex.wipe();
    let stopped = false;
    let store: PersistentSearchStore | null = null;
    let loaded = false;
    let synced = false;
    let pruned = false;
    // Changes made before the persisted index is loaded (null = removed).
    const pending = new Map<string, IndexedMessage | null>();
    gsecSearchIndex.setObserver({
        onUpsert: (message) => (store ? store.put(message) : pending.set(message.eventId, message)),
        onRemove: (eventId) => (store ? store.remove(eventId) : pending.set(eventId, null)),
    });
    const maybePrune = (): void => {
        if (pruned || !loaded || !synced || stopped) return;
        pruned = true;
        prunePersisted(client);
    };

    const onTimeline = (event: MatrixEvent): void => indexEvent(client, event);
    const onDecrypted = (event: MatrixEvent): void => indexEvent(client, event);
    const onRedaction = (event: MatrixEvent): void => {
        const redacts = event.event.redacts ?? (event.getContent()["redacts"] as string | undefined);
        if (redacts) gsecSearchIndex.remove(redacts);
    };
    const onAdvance = (roomId: string, marker: { clearedBeforeTs: number }): void =>
        gsecSearchIndex.removeRoom(roomId, marker.clearedBeforeTs);
    const onSync = (): void => {
        if (!client.isInitialSyncComplete()) return;
        client.off(ClientEvent.Sync, onSync);
        for (const room of client.getRooms()) indexRoom(client, room);
        synced = true;
        maybePrune();
    };

    // GSEC (R-2701): load the encrypted index of this account (user ID + device ID).
    const userId = client.getUserId();
    const deviceId = client.getDeviceId();
    const deps = options.storeDeps === undefined ? browserSearchStoreDeps() : options.storeDeps;
    const open =
        userId && deviceId && deps
            ? PersistentSearchStore.open(`${userId}|${deviceId}`, deps, options.flushDelayMs)
            : Promise.resolve(null);
    void open
        .then(async (opened) => {
            if (!opened) return null;
            if (stopped) {
                opened.close();
                return null;
            }
            const { messages } = await opened.load();
            if (stopped) {
                opened.close();
                return null;
            }
            const persisted = new Map<string, IndexedMessage>();
            for (const message of messages) {
                persisted.set(message.eventId, message);
                // What this session already indexed (or removed) is newer than the stored row.
                if (!pending.has(message.eventId) && !gsecSearchIndex.has(message.eventId))
                    gsecSearchIndex.restore(message);
            }
            store = opened;
            persistentStore = opened;
            for (const [eventId, message] of pending) {
                if (!message) opened.remove(eventId);
                else {
                    const stored = persisted.get(eventId);
                    if (!stored || !sameMessage(stored, message)) opened.put(message);
                }
            }
            pending.clear();
            return opened;
        })
        .catch((e) => {
            logger.warn("GSEC (R-2701): loading the persisted search index failed, search stays in memory", e);
            return null;
        })
        .then((ready) => {
            if (stopped) return;
            loaded = true;
            if (!ready) pending.clear();
            maybePrune();
            options.onReady?.(ready);
        });

    client.on(RoomEvent.Timeline, onTimeline);
    client.on(MatrixEventEvent.Decrypted, onDecrypted);
    client.on(RoomEvent.Redaction, onRedaction);
    client.on(ClientEvent.Sync, onSync);
    GsecHistoryCutoffStore.instance.on(HISTORY_CUTOFF_ADVANCED, onAdvance);
    onSync();
    return () => {
        stopped = true;
        client.off(RoomEvent.Timeline, onTimeline);
        client.off(MatrixEventEvent.Decrypted, onDecrypted);
        client.off(RoomEvent.Redaction, onRedaction);
        client.off(ClientEvent.Sync, onSync);
        GsecHistoryCutoffStore.instance.off(HISTORY_CUTOFF_ADVANCED, onAdvance);
        gsecSearchIndex.setObserver(null);
        gsecSearchIndex.wipe();
        if (store) {
            const closing = store;
            if (persistentStore === closing) persistentStore = null;
            // Write what is queued, then close (a logout deletes the database right after; it waits for this).
            void closing.flush().finally(() => closing.close());
        }
    };
}
