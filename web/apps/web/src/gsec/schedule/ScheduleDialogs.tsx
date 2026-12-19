/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import React, { type JSX, useEffect, useState } from "react";
import { type Room } from "matrix-js-sdk/src/matrix";

import { _t } from "../../languageHandler";
import BaseDialog from "../../components/views/dialogs/BaseDialog";
import DialogButtons from "../../components/views/elements/DialogButtons";
import AccessibleButton from "../../components/views/elements/AccessibleButton";
import Modal from "../../Modal";
import QuestionDialog from "../../components/views/dialogs/QuestionDialog";
import SdkConfig from "../../SdkConfig";
import { formatFullDate } from "../../DateUtils";
import { MatrixClientPeg } from "../../MatrixClientPeg";
import {
    type ScheduleMode,
    type ScheduleProblem,
    type ScheduleRepeat,
    type ScheduledMessage,
    SCHEDULE_REPEATS,
    defaultScheduleDate,
    nextDate,
    resolveMode,
} from "./scheduleModel";
import { SCHEDULE_CHANGED } from "./scheduleEngine";
import { gsecScheduleEngine, roomEncryption } from "./gsecSchedule";

function repeatLabel(rule: ScheduleRepeat): string {
    switch (rule) {
        case "never":
            return _t("gsec_schedule|repeat_never");
        case "daily":
            return _t("gsec_schedule|repeat_daily");
        case "weekly":
            return _t("gsec_schedule|repeat_weekly");
        case "monthly":
            return _t("gsec_schedule|repeat_monthly");
    }
}

function problemText(problem: ScheduleProblem): string {
    switch (problem) {
        case "sendFailed":
            return _t("gsec_schedule|problem_send_failed");
        case "serverRejected":
            return _t("gsec_schedule|problem_server_rejected");
        case "delayTooLong":
            return _t("gsec_schedule|problem_delay_too_long");
    }
}

function modeTitle(mode: ScheduleMode): string {
    return mode === "device" ? _t("gsec_schedule|mode_device") : _t("gsec_schedule|mode_server");
}

/** "YYYY-MM-DDTHH:mm" in local time for <input type="datetime-local">. */
export function toLocalInput(ms: number): string {
    const d = new Date(ms);
    const pad = (n: number): string => String(n).padStart(2, "0");
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

export function fromLocalInput(value: string): number | null {
    const match = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})$/.exec(value);
    if (!match) return null;
    const [, y, mo, d, h, mi] = match.map(Number);
    return new Date(y, mo - 1, d, h, mi, 0, 0).getTime();
}

interface ScheduleProps {
    room: Room;
    existing?: ScheduledMessage;
    initialText?: string;
    onFinished: () => void;
}

/** GSEC (R-2612, L2-09): schedule (or edit) a message — the mode is always shown and truthfully explained. */
export function ScheduleMessageDialog({ room, existing, initialText, onFinished }: ScheduleProps): JSX.Element {
    const brand = SdkConfig.get().brand;
    const [body, setBody] = useState(existing?.body ?? initialText ?? "");
    const [when, setWhen] = useState(() => toLocalInput(existing?.anchor ?? defaultScheduleDate(Date.now())));
    const [rule, setRule] = useState<ScheduleRepeat>(existing?.repeatRule ?? "never");
    const [mode, setMode] = useState<ScheduleMode | null>(existing?.mode ?? null);
    const [error, setError] = useState<string | null>(null);
    const [busy, setBusy] = useState(false);

    useEffect(() => {
        if (existing) return;
        const client = MatrixClientPeg.safeGet();
        let cancelled = false;
        void (async () => {
            const encryption = await roomEncryption(client, room.roomId);
            const supported = (await gsecScheduleEngine?.serverSupportsDelayedEvents()) ?? false;
            if (!cancelled) setMode(resolveMode(encryption, supported));
        })();
        return () => {
            cancelled = true;
        };
    }, [existing, room]);

    const date = fromLocalInput(when);
    const valid = !!body.trim() && date !== null && !!mode && !!gsecScheduleEngine;

    const onSave = async (): Promise<void> => {
        const engine = gsecScheduleEngine;
        if (!engine || !mode || date === null || !body.trim()) return;
        setBusy(true);
        setError(null);
        const result = existing
            ? await engine.update(existing.id, body.trim(), date, rule)
            : await engine.schedule(room.roomId, room.name, body.trim(), date, rule, mode);
        setBusy(false);
        if (result.ok) onFinished();
        else setError(problemText(result.problem));
    };

    return (
        <BaseDialog
            className="gsec_ScheduleDialog"
            title={existing ? _t("gsec_schedule|edit_title") : _t("gsec_schedule|title")}
            onFinished={onFinished}
        >
            <div className="gsec_form">
                <label>
                    <span>{_t("gsec_schedule|message")}</span>
                    <textarea
                        value={body}
                        rows={4}
                        placeholder={_t("gsec_schedule|message_placeholder")}
                        onChange={(e) => setBody(e.target.value)}
                    />
                </label>
                <label>
                    <span>{_t("gsec_schedule|when")}</span>
                    <input type="datetime-local" value={when} onChange={(e) => setWhen(e.target.value)} />
                </label>
                <label>
                    <span>{_t("gsec_schedule|repeat")}</span>
                    <select value={rule} onChange={(e) => setRule(e.target.value as ScheduleRepeat)}>
                        {SCHEDULE_REPEATS.map((r) => (
                            <option key={r} value={r}>
                                {repeatLabel(r)}
                            </option>
                        ))}
                    </select>
                </label>
                {mode && (
                    <div className="gsec_ScheduleDialog_mode">
                        <strong>{modeTitle(mode)}</strong>
                        <p>
                            {mode === "device"
                                ? _t("gsec_schedule|mode_device_explanation")
                                : _t("gsec_schedule|mode_server_explanation", { brand })}
                        </p>
                        <p className="gsec_hint">
                            {mode === "device"
                                ? _t("gsec_schedule|footer_device", { brand })
                                : _t("gsec_schedule|footer_server", { brand })}
                        </p>
                    </div>
                )}
                {error && <p className="gsec_error">{error}</p>}
            </div>
            <DialogButtons
                primaryButton={_t("gsec_schedule|save")}
                onPrimaryButtonClick={onSave}
                primaryDisabled={!valid || busy}
                cancelButton={_t("action|cancel")}
                onCancel={onFinished}
            />
        </BaseDialog>
    );
}

interface ListProps {
    room?: Room;
    onFinished: () => void;
}

/** GSEC (R-2612, L2-09): the waiting scheduled messages (of a room, or all) — edit, send now, cancel. */
export function ScheduledMessagesDialog({ room, onFinished }: ListProps): JSX.Element {
    const brand = SdkConfig.get().brand;
    const engine = gsecScheduleEngine;
    const [messages, setMessages] = useState<ScheduledMessage[]>(() => engine?.list(room?.roomId) ?? []);
    useEffect(() => {
        if (!engine) return;
        const update = (): void => setMessages(engine.list(room?.roomId));
        engine.on(SCHEDULE_CHANGED, update);
        void engine.tick(true);
        return () => {
            engine.off(SCHEDULE_CHANGED, update);
        };
    }, [engine, room]);

    const onEdit = (message: ScheduledMessage): void => {
        const target = MatrixClientPeg.safeGet().getRoom(message.roomId);
        if (target) Modal.createDialog(ScheduleMessageDialog, { room: target, existing: message });
    };
    const onCancel = (message: ScheduledMessage): void => {
        // Modal.createDialog replaces a caller's onFinished, so the answer is read from `finished`.
        const { finished } = Modal.createDialog(QuestionDialog, {
            title: _t("gsec_schedule|cancel_message"),
            description: _t("gsec_schedule|cancel_confirm"),
            button: _t("gsec_schedule|cancel_message"),
            danger: true,
        });
        void finished.then(([ok]) => {
            if (ok) void engine?.cancel(message.id);
        });
    };

    return (
        <BaseDialog className="gsec_ScheduledListDialog" title={_t("gsec_schedule|list_title")} onFinished={onFinished}>
            {messages.length === 0 ? (
                <p>{_t("gsec_schedule|list_empty")}</p>
            ) : (
                <ul className="gsec_ScheduledList">
                    {messages.map((m) => {
                        const next = nextDate(m);
                        return (
                            <li key={m.id}>
                                <div className="gsec_ScheduledList_body">{m.body}</div>
                                <div className="gsec_hint">
                                    {!room && <>{m.roomName} · </>}
                                    {next !== null ? formatFullDate(new Date(next), false, false) : "—"} ·{" "}
                                    {repeatLabel(m.repeatRule)} · {modeTitle(m.mode)}
                                </div>
                                {m.problem && <div className="gsec_error">{problemText(m.problem)}</div>}
                                <div className="gsec_ScheduledList_actions">
                                    <AccessibleButton kind="link_inline" onClick={() => onEdit(m)}>
                                        {_t("gsec_schedule|edit")}
                                    </AccessibleButton>
                                    <AccessibleButton
                                        kind="link_inline"
                                        onClick={() => void engine?.sendImmediately(m.id)}
                                    >
                                        {_t("gsec_schedule|send_now")}
                                    </AccessibleButton>
                                    <AccessibleButton kind="danger_inline" onClick={() => onCancel(m)}>
                                        {_t("gsec_schedule|cancel_message")}
                                    </AccessibleButton>
                                </div>
                            </li>
                        );
                    })}
                </ul>
            )}
            <p className="gsec_hint">{_t("gsec_schedule|list_footer", { brand })}</p>
            <DialogButtons primaryButton={_t("action|close")} onPrimaryButtonClick={onFinished} hasCancel={false} />
        </BaseDialog>
    );
}
