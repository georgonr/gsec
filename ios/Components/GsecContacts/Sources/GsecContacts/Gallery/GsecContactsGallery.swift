// GSEC (L2-F): simulator gallery — every new screen with mock data, no network. The app shows these behind a debug
// launch argument and CI screenshots each one.
import SwiftUI

public enum GsecContactsGallery {
    @MainActor
    public static var screens: [(id: String, title: String, view: AnyView)] {
        [
            ("contacts.profile-nickname", "Profile with custom name", AnyView(Form {
                GsecNicknameSection(model: ContactsMockData.model(userID: ContactsMockData.jan, original: "Jan Novak"))
            })),
            ("contacts.profile-empty", "Profile without custom name", AnyView(Form {
                GsecNicknameSection(model: ContactsMockData.model(userID: ContactsMockData.eva, original: "Eva Mala"))
            })),
            ("contacts.profile-waiting-keys", "Profile, keys not here yet", AnyView(Form {
                GsecNicknameSection(model: ContactsMockData.model(userID: ContactsMockData.jan, original: "Jan Novak", status: .waitingForKeys))
            })),
            ("contacts.editor", "Edit name", AnyView(EditorPreview())),
            ("contacts.room-list", "Chats with custom names", AnyView(RoomListPreview()))
        ]
    }
}

@MainActor
enum ContactsMockData {
    static let jan = "@jan.novak:geopot.eu"
    static let eva = "@eva:geopot.eu"
    static let team = "@peter:geopot.eu"

    static let store: GsecNicknameStore = {
        let store = GsecNicknameStore(directory: nil)
        var map = GsecNicknameMap()
        map.set("Janko", for: jan, at: 1_764_000_000_000)
        store.replace(with: GsecNicknameLocalCopy(map: map))
        return store
    }()

    static func model(userID: String, original: String?, status: GsecNicknameSyncStatus = .synced) -> GsecNicknameProfileModel {
        GsecNicknameProfileModel(userID: userID, originalName: original, store: store, initialStatus: status) { _ in }
    }
}

private struct EditorPreview: View {
    @StateObject private var model: GsecNicknameProfileModel = {
        let model = ContactsMockData.model(userID: ContactsMockData.jan, original: "Jan Novak")
        model.draft = "Janko"
        return model
    }()

    var body: some View {
        GsecNicknameEditorView(model: model)
    }
}

/// How DMs and sender names look with a custom name (resolved by the same rules the app's hooks use).
private struct RoomListPreview: View {
    private struct Row: Identifiable {
        let id: String
        let isDM: Bool
        let heroes: [String]
        let computed: String
        let last: String
    }

    private let rows = [
        Row(id: "!dm-jan:geopot.eu", isDM: true, heroes: [ContactsMockData.jan], computed: "Jan Novak", last: "Jan Novak"),
        Row(id: "!dm-eva:geopot.eu", isDM: true, heroes: [ContactsMockData.eva], computed: "Eva Mala", last: "Eva Mala"),
        Row(id: "!team:geopot.eu", isDM: false, heroes: [ContactsMockData.jan, ContactsMockData.team], computed: "Team", last: "Jan Novak")
    ]

    var body: some View {
        NavigationStack {
            List(rows) { row in
                let map = ContactsMockData.store.map
                let name = GsecNameResolver.roomName(isDM: row.isDM, rawName: row.isDM ? nil : row.computed,
                                                     heroIDs: row.heroes, computedName: row.computed, nicknames: map) ?? row.computed
                let sender = GsecNameResolver.personName(userID: row.heroes[0], displayName: row.last, nicknames: map)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.headline)
                    Text(verbatim: "\(sender): …").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(contactsTr("contacts_gallery_chats"))
        }
    }
}
