//
// GSEC (L2-E): gsec lab — room details row "Clear history" (keeps the chat; Leave stays a separate option below).
//

import Compound
import GsecHistory
import SwiftUI

struct GsecHistoryRoomSection: View {
    let roomID: String

    var body: some View {
        Section {
            ListRow(label: .action(title: GsecHistoryTexts.action, icon: \.delete, role: .destructive),
                    kind: .button { GsecHistoryRouter.shared.presentClearHistory(roomID: roomID) })
        } footer: {
            Text(GsecHistoryTexts.roomDetailsFooter)
                .compoundListSectionFooter()
        }
    }
}
