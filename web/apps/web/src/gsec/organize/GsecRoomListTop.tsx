/*
Copyright 2026 MACET, s.r.o. (gsec)

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import React, { type JSX, useCallback, useEffect, useState } from "react";
import { KnownMembership } from "matrix-js-sdk/src/types";
import { logger } from "matrix-js-sdk/src/logger";
import { FolderIcon, SaveIcon } from "@vector-im/compound-design-tokens/assets/web/icons";

import { _t } from "../../languageHandler";
import AccessibleButton from "../../components/views/elements/AccessibleButton";
import Modal from "../../Modal";
import ErrorDialog from "../../components/views/dialogs/ErrorDialog";
import dis from "../../dispatcher/dispatcher";
import { Action } from "../../dispatcher/actions";
import { type ViewRoomPayload } from "../../dispatcher/payloads/ViewRoomPayload";
import { useMatrixClientContext } from "../../contexts/MatrixClientContext";
import RoomListStoreV3, { LISTS_UPDATE_EVENT } from "../../stores/room-list-v3/RoomListStoreV3";
import { folderTitle } from "./folders";
import { GSEC_ORGANIZE_UPDATE, GsecOrganizeStore } from "./GsecOrganizeStore";
import { GsecFoldersDialog } from "./GsecFoldersDialog";
import { GsecChannelCreateDialog } from "../rooms/GsecChannelCreateDialog";
import { communityUnreadCount, joinedCommunities, useCommunitiesVersion } from "../communities/GsecCommunityList";

/** Re-renders on folder / saved changes and on room list updates (unread counts). */
function useOrganizeVersion(): number {
    const [version, setVersion] = useState(0);
    useEffect(() => {
        const bump = (): void => setVersion((v) => v + 1);
        GsecOrganizeStore.instance.on(GSEC_ORGANIZE_UPDATE, bump);
        RoomListStoreV3.instance.on(LISTS_UPDATE_EVENT, bump);
        return () => {
            GsecOrganizeStore.instance.off(GSEC_ORGANIZE_UPDATE, bump);
            RoomListStoreV3.instance.off(LISTS_UPDATE_EVENT, bump);
        };
    }, []);
    return version;
}

/**
 * GSEC (R-2612): above the room list filters — the Saved row while the Saved room doesn't exist yet (L2-10; once it
 * exists it is pinned at the top of the list), the folder tabs "All" + folders (L2-11), "Edit folders" and
 * "New channel" (L2-02).
 */
export function GsecRoomListTop({ inCommunity = false }: { inCommunity?: boolean }): JSX.Element {
    const client = useMatrixClientContext();
    useOrganizeVersion();
    useCommunitiesVersion();
    const store = GsecOrganizeStore.instance;
    const [creatingSaved, setCreatingSaved] = useState(false);

    const joinedRooms = useCallback(
        () => client.getVisibleRooms().filter((r) => r.getMyMembership() === KnownMembership.Join && !r.isSpaceRoom()),
        [client],
    );

    const openSaved = async (): Promise<void> => {
        setCreatingSaved(true);
        try {
            const roomId = await store.resolveSavedRoom(true);
            if (!roomId) throw new Error("no saved room");
            dis.dispatch<ViewRoomPayload>({ action: Action.ViewRoom, room_id: roomId, metricsTrigger: "RoomList" });
        } catch (e) {
            logger.warn("gsec: creating the Saved room failed", e);
            Modal.createDialog(ErrorDialog, {
                title: _t("common|error"),
                description: _t("gsec_organize|saved_create_failed"),
            });
        } finally {
            setCreatingSaved(false);
        }
    };

    const folders = store.folders;
    // GSEC (R-2701): "Communities" tab (shown when the user is in a community or has folders)
    const communities = joinedCommunities(client);
    // GSEC (R-2701-UX, B2): inside a community there is no "Communities" tab (it would list every community)
    const communitiesSelected = store.communitiesSelected && !inCommunity;
    const selected = communitiesSelected ? "gsec:communities" : store.selectedFolderId;
    const communitiesUnread = communities.reduce((sum, space) => sum + communityUnreadCount(space.roomId), 0);

    return (
        <div className="mx_GsecRoomListTop">
            {!store.savedRoomId && (
                <AccessibleButton
                    className="mx_GsecSavedRow"
                    onClick={() => void openSaved()}
                    disabled={creatingSaved}
                    data-testid="gsec-saved-row"
                >
                    <SaveIcon className="mx_GsecSavedRow_icon" />
                    <span className="mx_GsecSavedRow_text">
                        <span className="mx_GsecSavedRow_title">{_t("gsec_organize|saved_title")}</span>
                        <span className="mx_GsecSavedRow_subtitle">{_t("gsec_organize|saved_create_hint")}</span>
                    </span>
                </AccessibleButton>
            )}
            <div className="mx_GsecFolderTabs" role="tablist" aria-label={_t("gsec_organize|folders_title")}>
                {(folders.length > 0 || (!inCommunity && (communities.length > 0 || communitiesSelected))) && (
                    <>
                        <AccessibleButton
                            role="tab"
                            aria-selected={!selected}
                            className={"mx_GsecTab" + (!selected ? " mx_GsecSelected" : "")}
                            onClick={() => store.selectFolder(null)}
                        >
                            {_t("gsec_organize|folder_all")}
                        </AccessibleButton>
                        {folders.map((folder) => {
                            const unread = store.unreadCount(folder);
                            return (
                                <AccessibleButton
                                    key={folder.id}
                                    role="tab"
                                    aria-selected={selected === folder.id}
                                    className={"mx_GsecTab" + (selected === folder.id ? " mx_GsecSelected" : "")}
                                    onClick={() => store.selectFolder(folder.id)}
                                >
                                    {folderTitle(folder)}
                                    {unread > 0 && <span className="mx_GsecTab_count">{unread}</span>}
                                </AccessibleButton>
                            );
                        })}
                        {!inCommunity && (
                            <AccessibleButton
                                role="tab"
                                aria-selected={communitiesSelected}
                                className={"mx_GsecTab" + (communitiesSelected ? " mx_GsecSelected" : "")}
                                onClick={() => store.selectCommunities()}
                                data-testid="gsec-communities-tab"
                            >
                                {_t("gsec_communities|communities")}
                                {communitiesUnread > 0 && <span className="mx_GsecTab_count">{communitiesUnread}</span>}
                            </AccessibleButton>
                        )}
                    </>
                )}
                <span className="mx_GsecFolderTabs_spacer" />
                <AccessibleButton
                    className="mx_GsecIconButton"
                    onClick={() => {
                        Modal.createDialog(GsecFoldersDialog, { rooms: joinedRooms() });
                    }}
                    title={_t("gsec_organize|folders_edit")}
                    aria-label={_t("gsec_organize|folders_edit")}
                >
                    <FolderIcon />
                </AccessibleButton>
                <AccessibleButton
                    className="mx_GsecIconButton"
                    onClick={() => {
                        Modal.createDialog(GsecChannelCreateDialog, {});
                    }}
                    title={_t("gsec_rooms|home_new_channel")}
                    aria-label={_t("gsec_rooms|home_new_channel")}
                >
                    📣
                </AccessibleButton>
            </div>
        </div>
    );
}
