//
// Copyright 2026 gsec
//
// SPDX-License-Identifier: AGPL-3.0-only
//

// GSEC (L2): gsec lab — gallery of the new screens with mock data (no account, no network), for simulator screenshots
// in CI (.github/workflows/ios-lab.yml in georgonr/gsec-server):
//   -GsecGallery list   writes Documents/gsec-gallery.json ([{id, title}]) and shows the list
//   -GsecGallery <id>   shows that one screen
// Only reacts to the launch argument; a normal start never sees it.

import Foundation
import GsecCommunities
import GsecContacts
import GsecContent
import GsecHistory
import GsecOrganize
import GsecRooms
import GsecTools
import SwiftUI

enum GsecLabGallery {
    /// The value after `-GsecGallery`, if the app was launched with it.
    static var requestedID: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-GsecGallery"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    @MainActor
    static var screens: [(id: String, title: String, view: AnyView)] {
        GsecRoomsGallery.screens + GsecOrganizeGallery.screens + GsecContentGallery.screens + GsecToolsGallery.screens
            + GsecHistoryGallery.screens
            + GsecContactsGallery.screens
            + GsecCommunitiesGallery.screens // GSEC (R-2701)
    }

    @MainActor
    static func writeList() {
        let list = screens.map { ["id": $0.id, "title": $0.title] }
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let data = try? JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted]) else {
            return
        }
        try? FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        try? data.write(to: documents.appendingPathComponent("gsec-gallery.json"), options: .atomic)
        print("GSEC gallery: \(list.count) screens written to \(documents.path)")
    }
}

struct GsecLabGalleryView: View {
    let requestedID: String

    var body: some View {
        if requestedID == "list" {
            NavigationStack {
                List(GsecLabGallery.screens, id: \.id) { screen in
                    NavigationLink(screen.title) { screen.view }
                }
                .navigationTitle("gsec gallery")
            }
            .onAppear { GsecLabGallery.writeList() }
        } else if let screen = GsecLabGallery.screens.first(where: { $0.id == requestedID }) {
            screen.view
        } else {
            Text("Unknown gallery screen: \(requestedID)")
        }
    }
}
