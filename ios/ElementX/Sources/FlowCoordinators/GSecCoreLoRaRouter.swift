//
// Copyright 2026 gsec
//
// SPDX-License-Identifier: AGPL-3.0-only
//

// GSEC (LORA-CORE, LORA-PHASE2): the “LoRa” tab (its own navigation stack) — the device, LoRa conversations, contacts,
// groups and the network (Components/GSecCore, GSecCoreTabView). LoRa is its own world: nothing of it is shown in the
// chats. The only way out is “Message over the internet” in the profile of a contact linked by a gsec card (its DM opens in
// “Chats”).
//

import GSecCoreUI
import GsecOrganize
import SwiftUI

final class GSecCoreLoRaTabCoordinator: CoordinatorProtocol {
    func toPresentable() -> AnyView {
        AnyView(GSecCoreTabView(session: GSecCore.session) { roomID in
            GsecHomeTabsRouter.shared.openChannel(roomID) // opens any room (here the DM) in “Chats”
        })
    }
}

@MainActor
enum GSecCoreLoRaRouter {
    /// A tapped LoRa notification (userInfo["lora_conversation"]): the LoRa tab with that conversation.
    static func openConversation(_ conversationID: String) {
        GsecHomeTabsRouter.shared.select(.lora)
        GSecCore.openConversation(conversationID)
    }
}
