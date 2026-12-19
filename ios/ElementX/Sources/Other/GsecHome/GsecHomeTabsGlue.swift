//
// GSEC (R-2701-IOS C): iPhone navigation — the bottom bar Chats · Channels · LoRa (GsecOrganize
// GsecHomeTab), the “+” menu of the chat list (GsecHomeAddAction) and the “Channels” tab (Element's spaces tab, now
// my communities and the channels outside them). The tabs themselves are built in UserSessionFlowCoordinator; this
// router lets screens of one tab reach the others without new coordinator actions.
//

import Foundation
import GsecOrganize

@MainActor
final class GsecHomeTabsRouter {
    static let shared = GsecHomeTabsRouter()

    private var selectTab: ((GsecHomeTab) -> Void)?
    private var openRoute: ((AppRoute) -> Void)?
    private var createGroup: (() -> Void)?
    private weak var channelsSplitCoordinator: NavigationSplitCoordinator?

    /// Called by UserSessionFlowCoordinator, which owns the tab bar.
    func register(selectTab: @escaping (GsecHomeTab) -> Void, openRoute: @escaping (AppRoute) -> Void) {
        self.selectTab = selectTab
        self.openRoute = openRoute
    }

    /// Called by ChatsTabFlowCoordinator: “New group” opens Element's create-room screen directly.
    func register(createGroup: @escaping () -> Void) {
        self.createGroup = createGroup
    }

    /// Called by SpacesTabFlowCoordinator, which owns the split coordinator of the “Channels” tab.
    func register(channelsSplitCoordinator: NavigationSplitCoordinator) {
        self.channelsSplitCoordinator = channelsSplitCoordinator
    }

    /// Selects `tab`; false when there is no tab bar yet.
    @discardableResult
    func select(_ tab: GsecHomeTab) -> Bool {
        guard let selectTab else { return false }
        selectTab(tab)
        return true
    }

    /// The “+” of the chat list. `startChat` is the home screen's own “New chat” (Element's start chat screen).
    func perform(_ action: GsecHomeAddAction, startChat: () -> Void) {
        switch action {
        case .chat:
            startChat()
        case .group:
            if let createGroup {
                createGroup()
            } else {
                startChat() // the start chat screen offers „create room“ too
            }
        case .channel:
            GsecRoomsRouter.shared.openCreateChannel()
        case .community:
            GsecCommunitiesRouter.shared.createFromChats()
        }
    }

    // MARK: “Channels” tab

    /// “New channel” from the “Channels” tab: the sheet there, then the new channel opens in “Chats”.
    func createChannelFromChannelsTab() {
        GsecRoomsRouter.shared.openCreateChannel(on: channelsSplitCoordinator) { [weak self] roomID in
            self?.openChannel(roomID)
        }
    }

    /// A channel row of the “Channels” tab: the channel opens in “Chats” (where its posts and comments are).
    func openChannel(_ roomID: String) {
        openRoute?(.room(roomID: roomID, via: []))
    }
}
