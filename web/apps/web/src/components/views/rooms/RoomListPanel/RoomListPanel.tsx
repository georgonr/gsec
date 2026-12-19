/*
Copyright 2025 New Vector Ltd.

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import React, { useState, useCallback, useContext } from "react";
import { Flex, RoomListHeaderView, useCreateAutoDisposedViewModel } from "@element-hq/web-shared-components";

import { shouldShowComponent } from "../../../../customisations/helpers/UIComponents";
import { UIComponent } from "../../../../settings/UIFeature";
import { RoomListSearch } from "./RoomListSearch";
import { RoomListView } from "./RoomListView";
import { _t } from "../../../../languageHandler";
import { getKeyBindingsManager } from "../../../../KeyBindingsManager";
import { KeyBindingAction } from "../../../../accessibility/KeyboardShortcuts";
import { Landmark, LandmarkNavigation } from "../../../../accessibility/LandmarkNavigation";
import { type IState as IRovingTabIndexState } from "../../../../accessibility/RovingTabIndex";
import { RoomListHeaderViewModel } from "../../../../viewmodels/room-list/RoomListHeaderViewModel";
import { useMatrixClientContext } from "../../../../contexts/MatrixClientContext";
import { SDKContext } from "../../../../contexts/SDKContext.ts";
import { GsecRoomListTop } from "../../../../gsec/organize/GsecRoomListTop";
import { GsecCommunityList } from "../../../../gsec/communities/GsecCommunityList";
import { GSEC_ORGANIZE_UPDATE, GsecOrganizeStore } from "../../../../gsec/organize/GsecOrganizeStore";
import { useEventEmitterState } from "../../../../hooks/useEventEmitter";
import { isMetaSpace } from "../../../../stores/spaces";
import { GsecBackHome } from "../../../../gsec/communities/GsecBackHome";

type RoomListPanelProps = {
    /**
     * Current active space
     * See {@link RoomListSearch}
     */
    activeSpace: string;
};

/**
 * The panel of the room list
 */
export const RoomListPanel: React.FC<RoomListPanelProps> = ({ activeSpace }) => {
    const sdkContext = useContext(SDKContext);
    const displayRoomSearch = shouldShowComponent(UIComponent.FilterContainer);
    const [focusedElement, setFocusedElement] = useState<Element | null>(null);

    const onFocus = useCallback((ev: React.FocusEvent): void => {
        setFocusedElement(ev.target);
    }, []);

    const onBlur = useCallback((): void => {
        setFocusedElement(null);
    }, []);

    const onKeyDown = useCallback(
        (ev: React.KeyboardEvent, state?: IRovingTabIndexState): void => {
            if (!focusedElement) return;
            const navAction = getKeyBindingsManager().getNavigationAction(ev);
            if (navAction === KeyBindingAction.PreviousLandmark || navAction === KeyBindingAction.NextLandmark) {
                ev.stopPropagation();
                ev.preventDefault();
                LandmarkNavigation.findAndFocusNextLandmark(
                    Landmark.ROOM_SEARCH,
                    navAction === KeyBindingAction.PreviousLandmark,
                );
            }
        },
        [focusedElement],
    );

    const matrixClient = useMatrixClientContext();
    const gsecCommunitiesTab = useEventEmitterState(
        GsecOrganizeStore.instance,
        GSEC_ORGANIZE_UPDATE,
        () => GsecOrganizeStore.instance.communitiesSelected,
    );
    const inCommunity = !!activeSpace && !isMetaSpace(activeSpace) && activeSpace.startsWith("!");
    const vm = useCreateAutoDisposedViewModel(
        () => new RoomListHeaderViewModel({ matrixClient, spaceStore: sdkContext.spaceStore }),
    );

    return (
        <Flex
            as="nav"
            className="mx_RoomListPanel"
            direction="column"
            align="stretch"
            aria-label={_t("room_list|list_title")}
            onFocus={onFocus}
            onBlur={onBlur}
            onKeyDown={onKeyDown}
        >
            {displayRoomSearch && <RoomListSearch activeSpace={activeSpace} />}
            <RoomListHeaderView vm={vm} />
            {/* GSEC (R-2701-UX, B2): inside a community — its name is the header; a clear way back to Home */}
            {inCommunity && <GsecBackHome />}
            {/* GSEC (R-2612): Saved, folder tabs, edit folders, new channel */}
            <GsecRoomListTop inCommunity={inCommunity} />
            {/* GSEC (R-2701): the "Communities" tab lists the joined communities instead of the chats;
                GSEC (R-2701-UX, B2): inside a community the list always shows its groups and channels */}
            {gsecCommunitiesTab && !inCommunity ? <GsecCommunityList /> : <RoomListView />}
        </Flex>
    );
};
