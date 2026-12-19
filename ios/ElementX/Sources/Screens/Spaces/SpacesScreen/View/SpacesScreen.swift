//
// Copyright 2025 Element Creations Ltd.
// Copyright 2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import GsecOrganize
import SwiftUI

// GSEC (R-2701-IOS C): this is the “Channels” tab of the bottom bar — my communities (spaces, opening the community
// screen in this tab) and the channels outside them (opening in “Chats”), “+” = New channel / New community.
struct SpacesScreen: View {
    @Bindable var context: SpacesScreenViewModel.Context
    /// GSEC (R-2701-IOS C): the channels of the room list and the rooms of my communities.
    @ObservedObject var gsecFolders = GsecOrganizeSession.shared.folders
    @ObservedObject var gsecChannelsTab = GsecChannelsTabModel.shared
    
    var body: some View {
        mainContent
            .navigationTitle(GsecHomeTab.channels.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .toolbarRole(Compound.supportsGlass ? .editor : .automatic)
            .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
            .toolbarBloom(hasSearchBar: false)
    }
    
    @ViewBuilder
    private var mainContent: some View {
        if context.viewState.topLevelSpaces.isEmpty, gsecChannels.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    header
                    if !context.viewState.topLevelSpaces.isEmpty {
                        GsecHomeSectionHeader(GsecChannelsTabList.communitiesHeader)
                    }
                    spaces
                    GsecChannelsTabSection(folders: gsecFolders, model: gsecChannelsTab) { roomID in
                        GsecHomeTabsRouter.shared.openChannel(roomID)
                    }
                }
            }
        }
    }
    
    /// GSEC (R-2701-IOS C): the joined channels outside my communities.
    private var gsecChannels: [GsecChatInfo] {
        GsecChannelsTabList.channels(in: gsecFolders.chats, excluding: gsecChannelsTab.communityRoomIDs)
    }
    
    private var emptyState: some View {
        FullscreenDialog(horizontalPadding: 24) {
            TitleAndIcon(title: GsecChannelsTabList.emptyTitle,
                         icon: \.spaceSolid,
                         iconStyle: .defaultSolid)
        } bottomContent: {
            VStack(spacing: 16) {
                Button(GsecHomeAddAction.channel.title) {
                    GsecHomeTabsRouter.shared.createChannelFromChannelsTab()
                }
                .buttonStyle(.compound(.primary))
                
                Button(GsecHomeAddAction.community.title) {
                    context.send(viewAction: .createSpace)
                }
                .buttonStyle(.compound(.secondary))
            }
        }
    }
    
    /// GSEC (R-2701-IOS C): the tab's title (“Channels”) instead of Element's spaces header.
    private var header: some View {
        Text(GsecHomeTab.channels.title)
            .font(.compound.headingLGBold)
            .foregroundStyle(.compound.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }
    
    private var spaces: some View {
        ForEach(context.viewState.topLevelSpaces, id: \.id) { spaceServiceRoom in
            SpaceRoomCell(spaceServiceRoom: spaceServiceRoom,
                          isSelected: spaceServiceRoom.id == context.viewState.selectedSpaceID,
                          mediaProvider: context.mediaProvider) { action in
                context.send(viewAction: .spaceAction(action))
            }
        }
    }
    
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        // Use the title placement on iOS 26 to match the chats tab and fix a weird animation.
        ToolbarItem(placement: Compound.supportsGlass ? .title : .navigationBarLeading) {
            AvatarSettingsButton(userProfile: context.viewState.userProfile,
                                 mediaProvider: context.mediaProvider) {
                context.send(viewAction: .showSettings)
            }
            .buttonStyle(.borderless)
        }
        .backportSharedBackgroundVisibility(.hidden)
        
        // No need to hide the title on iOS 26, as we use the .title placement for the settings
        // button to workaround a weird liquid glass transition.
        if #unavailable(iOS 26) {
            ToolbarItem(placement: .principal) {
                // Hides the navigationTitle (which is set for the navigation stack label).
                Text("").accessibilityHidden(true)
            }
        }
        
        // GSEC (R-2701-IOS C): “+” = New channel / New community (a community is a space, see startCreateSpaceFlow).
        ToolbarItem(placement: .primaryAction) {
            GsecHomeAddMenu(actions: [.channel, .community], perform: { action in
                if action == .channel {
                    GsecHomeTabsRouter.shared.createChannelFromChannelsTab()
                } else {
                    context.send(viewAction: .createSpace)
                }
            }) {
                CompoundIcon(\.plus)
            }
        }
    }
}

// MARK: - Previews

struct SpacesScreen_Previews: PreviewProvider, TestablePreview {
    static let viewModel = makeViewModel()
    static let emptyViewModel = makeViewModel(isEmpty: true)
    
    static var previews: some View {
        ElementNavigationStack {
            SpacesScreen(context: viewModel.context)
        }
        
        ElementNavigationStack {
            SpacesScreen(context: emptyViewModel.context)
        }
        .previewDisplayName("Empty")
    }
    
    static func makeViewModel(isEmpty: Bool = false) -> SpacesScreenViewModel {
        let clientProxy = ClientProxyMock(.init())
        clientProxy.spaceService = SpaceServiceProxyMock(.init(topLevelSpaces: isEmpty ? [] : .mockJoinedSpaces))
        
        return SpacesScreenViewModel(userSession: UserSessionMock(.init(clientProxy: clientProxy)),
                                     selectedSpacePublisher: .init(nil),
                                     userIndicatorController: UserIndicatorControllerMock())
    }
}
