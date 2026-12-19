/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

/**
 * GSEC (R-2612): gsec tools in the composer's "more" menu — GIF (L2-13), round video (L2-06), schedule a message
 * and the waiting scheduled messages (L2-09), search with filters (L2-14).
 */

import React, { type JSX, type ReactElement, useContext, useId } from "react";
import { type IEventRelation, type Room, THREAD_RELATION_TYPE } from "matrix-js-sdk/src/matrix";
import {
    CalendarIcon,
    ImageIcon,
    SearchIcon,
    TimeIcon,
    VideoCallIcon,
} from "@vector-im/compound-design-tokens/assets/web/icons";

import { _t } from "../languageHandler";
import Modal from "../Modal";
import { CollapsibleButton, OverflowMenuContext } from "../components/views/rooms/CollapsibleButton";
import GifPickerDialog from "./gif/GifPickerDialog";
import RoundVideoRecorderDialog, { roundVideoBlockerText } from "./media/RoundVideoRecorderDialog";
import { currentRecordingEnvironment, roundVideoRecordingSupport } from "./media/roundVideo";
import SdkConfig from "../SdkConfig";
import AccessibleButton from "../components/views/elements/AccessibleButton";
import { IconizedContextMenuOption } from "../components/views/context_menus/IconizedContextMenu";
import { ScheduleMessageDialog, ScheduledMessagesDialog } from "./schedule/ScheduleDialogs";
import GsecSearchDialog from "./search/GsecSearchDialog";

interface ToolProps {
    room: Room;
    relation?: IEventRelation;
}

function useCloseMenu(): () => void {
    const close = useContext(OverflowMenuContext);
    return () => close?.();
}

function GifButton({ room, relation }: ToolProps): JSX.Element {
    const closeMenu = useCloseMenu();
    return (
        <CollapsibleButton
            className="mx_MessageComposer_button"
            title={_t("gsec_gif|attach")}
            onClick={() => {
                closeMenu();
                Modal.createDialog(GifPickerDialog, { room, relation });
            }}
        >
            <ImageIcon />
        </CollapsibleButton>
    );
}

function RoundVideoButton({ room, relation }: ToolProps): JSX.Element {
    const closeMenu = useCloseMenu();
    const inOverflowMenu = !!useContext(OverflowMenuContext);
    const reasonId = useId();
    // GSEC (R-2701): no camera / MediaRecorder / MP4 recording here → no record action; a disabled entry says why
    const support = roundVideoRecordingSupport(currentRecordingEnvironment());
    if (!support.supported) {
        const reason = roundVideoBlockerText(support.blocker, SdkConfig.get().brand);
        const title = _t("gsec_media|round_video_unavailable");
        return inOverflowMenu ? (
            <IconizedContextMenuOption
                className="gsec_RoundVideo_unavailable"
                data-testid="gsec-round-video-unavailable"
                icon={<VideoCallIcon />}
                label={title}
                title={title}
                caption={reason}
                aria-describedby={reasonId}
                disabled
                onClick={null}
            >
                <span id={reasonId} hidden>
                    {reason}
                </span>
            </IconizedContextMenuOption>
        ) : (
            <AccessibleButton
                className="mx_MessageComposer_button gsec_RoundVideo_unavailable"
                data-testid="gsec-round-video-unavailable"
                title={title}
                caption={reason}
                aria-describedby={reasonId}
                disabled
                onClick={null}
            >
                <VideoCallIcon />
                <span id={reasonId} hidden>
                    {reason}
                </span>
            </AccessibleButton>
        );
    }
    return (
        <CollapsibleButton
            className="mx_MessageComposer_button"
            title={_t("gsec_media|round_video")}
            onClick={() => {
                closeMenu();
                Modal.createDialog(RoundVideoRecorderDialog, { room, relation });
            }}
        >
            <VideoCallIcon />
        </CollapsibleButton>
    );
}

function ScheduleButton({ room }: ToolProps): JSX.Element {
    const closeMenu = useCloseMenu();
    return (
        <CollapsibleButton
            className="mx_MessageComposer_button"
            title={_t("gsec_schedule|attach")}
            onClick={() => {
                closeMenu();
                Modal.createDialog(ScheduleMessageDialog, { room });
            }}
        >
            <TimeIcon />
        </CollapsibleButton>
    );
}

function ScheduledListButton({ room }: ToolProps): JSX.Element {
    const closeMenu = useCloseMenu();
    return (
        <CollapsibleButton
            className="mx_MessageComposer_button"
            title={_t("gsec_schedule|list_title")}
            onClick={() => {
                closeMenu();
                Modal.createDialog(ScheduledMessagesDialog, { room });
            }}
        >
            <CalendarIcon />
        </CollapsibleButton>
    );
}

function SearchButton({ room }: ToolProps): JSX.Element {
    const closeMenu = useCloseMenu();
    return (
        <CollapsibleButton
            className="mx_MessageComposer_button"
            title={_t("gsec_search|entry")}
            onClick={() => {
                closeMenu();
                Modal.createDialog(GsecSearchDialog, { room });
            }}
        >
            <SearchIcon />
        </CollapsibleButton>
    );
}

/** The gsec tools for the composer's "more" menu. */
export function gsecComposerTools(room: Room, relation?: IEventRelation): ReactElement[] {
    const inThread = relation?.rel_type === THREAD_RELATION_TYPE.name;
    const tools = [
        <GifButton key="gsec_gif" room={room} relation={relation} />,
        <RoundVideoButton key="gsec_round_video" room={room} relation={relation} />,
    ];
    // Scheduled messages go to the main timeline (like iOS).
    if (!inThread) {
        tools.push(<ScheduleButton key="gsec_schedule" room={room} />);
        tools.push(<ScheduledListButton key="gsec_scheduled" room={room} />);
    }
    tools.push(<SearchButton key="gsec_search" room={room} />);
    return tools;
}
