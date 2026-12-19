/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import React, { type JSX, useEffect, useMemo, useRef, useState } from "react";
import { type IEventRelation, type Room } from "matrix-js-sdk/src/matrix";
import { logger } from "matrix-js-sdk/src/logger";

import { _t } from "../../languageHandler";
import BaseDialog from "../../components/views/dialogs/BaseDialog";
import DialogButtons from "../../components/views/elements/DialogButtons";
import AccessibleButton from "../../components/views/elements/AccessibleButton";
import Spinner from "../../components/views/elements/Spinner";
import ContentMessages from "../../ContentMessages";
import SdkConfig from "../../SdkConfig";
import { MatrixClientPeg } from "../../MatrixClientPeg";
import { type GifItem, DEFAULT_PROXY_BASE, gifAttribution, gifFileName } from "./commonsGif";
import { CommonsGifProvider, GifProviderError } from "./gifProvider";

/** The proxy on the web app's own domain (`web_base_url` + "gif/"), app.geopot.eu by default. */
export function gifProxyBase(): string {
    const webBase = (SdkConfig.get() as unknown as { web_base_url?: string }).web_base_url;
    try {
        return webBase ? new URL("gif/", webBase).toString() : DEFAULT_PROXY_BASE;
    } catch {
        return DEFAULT_PROXY_BASE;
    }
}

let sharedProvider: CommonsGifProvider | null = null;
function provider(): CommonsGifProvider {
    if (!sharedProvider) {
        sharedProvider = new CommonsGifProvider(() => MatrixClientPeg.get()?.getAccessToken(), gifProxyBase());
    }
    return sharedProvider;
}

function useBlobUrl(url: string | null): string | null {
    const [blobUrl, setBlobUrl] = useState<string | null>(null);
    useEffect(() => {
        if (!url) return;
        let revoked = false;
        let objectUrl: string | null = null;
        provider()
            .data(url)
            .then((blob) => {
                if (revoked) return;
                objectUrl = URL.createObjectURL(blob);
                setBlobUrl(objectUrl);
            })
            .catch(() => setBlobUrl(null));
        return () => {
            revoked = true;
            if (objectUrl) URL.revokeObjectURL(objectUrl);
        };
    }, [url]);
    return blobUrl;
}

function GifThumb({
    item,
    selected,
    onSelect,
}: {
    item: GifItem;
    selected: boolean;
    onSelect: () => void;
}): JSX.Element {
    const src = useBlobUrl(item.thumbnailUrl);
    return (
        <AccessibleButton
            className={"gsec_GifPicker_thumb" + (selected ? " gsec_GifPicker_thumb_selected" : "")}
            onClick={onSelect}
            title={gifFileName(item)}
        >
            {src ? <img src={src} alt={gifFileName(item)} /> : <Spinner size={16} />}
        </AccessibleButton>
    );
}

function GifPreview({ item }: { item: GifItem }): JSX.Element {
    const src = useBlobUrl(item.mediaUrl);
    return (
        <div className="gsec_GifPicker_preview">
            {src ? <img src={src} alt={gifFileName(item)} /> : <Spinner />}
            <div className="gsec_hint">
                {gifFileName(item)} · {gifAttribution(item, _t("gsec_gif|provider"))}
            </div>
        </div>
    );
}

interface Props {
    room: Room;
    relation?: IEventRelation;
    onFinished: () => void;
}

type SearchState =
    | { kind: "idle" }
    | { kind: "loading" }
    | { kind: "results"; items: GifItem[]; nextOffset: number | null }
    | { kind: "failed"; status?: number };

/** GSEC (R-2612, L2-13): GIF picker in the composer (Wikimedia Commons through the gsec proxy). */
export default function GifPickerDialog({ room, relation, onFinished }: Props): JSX.Element {
    const [query, setQuery] = useState("");
    const [state, setState] = useState<SearchState>({ kind: "idle" });
    const [selected, setSelected] = useState<GifItem | null>(null);
    const [sending, setSending] = useState(false);
    const searchId = useRef(0);

    useEffect(() => {
        const trimmed = query.trim();
        if (!trimmed) {
            setState({ kind: "idle" });
            return;
        }
        const id = ++searchId.current;
        const timer = window.setTimeout(() => {
            setState({ kind: "loading" });
            provider()
                .search(trimmed)
                .then((result) => {
                    if (id === searchId.current) setState({ kind: "results", ...result });
                })
                .catch((e) => {
                    if (id !== searchId.current) return;
                    logger.warn("GSEC (L2-13): GIF search failed", e);
                    setState({ kind: "failed", status: e instanceof GifProviderError ? e.status : undefined });
                });
        }, 400);
        return () => window.clearTimeout(timer);
    }, [query]);

    const onMore = async (): Promise<void> => {
        if (state.kind !== "results" || state.nextOffset === null) return;
        const id = searchId.current;
        try {
            const more = await provider().search(query, state.nextOffset);
            if (id === searchId.current) {
                setState({ kind: "results", items: [...state.items, ...more.items], nextOffset: more.nextOffset });
            }
        } catch {
            /* keep what we have */
        }
    };

    const onSend = async (): Promise<void> => {
        if (!selected) return;
        setSending(true);
        try {
            const blob = await provider().data(selected.mediaUrl);
            const file = new File([blob], gifFileName(selected), { type: "image/gif" });
            onFinished();
            // Uploaded encrypted in an encrypted room, sent as m.image (image/gif), like a picked image.
            await ContentMessages.sharedInstance().sendContentToRoom(
                file,
                room.roomId,
                relation,
                MatrixClientPeg.safeGet(),
                undefined,
            );
        } catch (e) {
            logger.warn("GSEC (L2-13): sending the GIF failed", e);
            setSending(false);
            setState({ kind: "failed" });
        }
    };

    const results = useMemo(() => (state.kind === "results" ? state.items : []), [state]);

    return (
        <BaseDialog className="gsec_GifPicker" title={_t("gsec_gif|title")} onFinished={onFinished}>
            <input
                className="gsec_GifPicker_search"
                type="search"
                autoFocus
                value={query}
                placeholder={_t("gsec_gif|search_placeholder")}
                onChange={(e) => setQuery(e.target.value)}
            />
            {state.kind === "idle" && <p className="gsec_hint">{_t("gsec_gif|idle")}</p>}
            {state.kind === "loading" && <Spinner />}
            {state.kind === "failed" && (
                <p className="gsec_error">
                    {state.status === 401 || state.status === 403 ? _t("gsec_gif|unavailable") : _t("gsec_gif|failed")}
                </p>
            )}
            {state.kind === "results" && results.length === 0 && <p>{_t("gsec_gif|no_results")}</p>}
            {results.length > 0 && (
                <div className="gsec_GifPicker_grid">
                    {results.map((item) => (
                        <GifThumb
                            key={item.id}
                            item={item}
                            selected={selected?.id === item.id}
                            onSelect={() => setSelected(item)}
                        />
                    ))}
                </div>
            )}
            {state.kind === "results" && state.nextOffset !== null && (
                <AccessibleButton kind="link" onClick={onMore}>
                    {_t("gsec_gif|more")}
                </AccessibleButton>
            )}
            {selected && <GifPreview item={selected} />}
            <p className="gsec_hint">{_t("gsec_gif|footer")}</p>
            <DialogButtons
                primaryButton={_t("gsec_gif|send")}
                onPrimaryButtonClick={onSend}
                primaryDisabled={!selected || sending}
                cancelButton={_t("action|cancel")}
                onCancel={onFinished}
            />
        </BaseDialog>
    );
}
