// GSEC (L2-B): simulator gallery — every new screen with mock data, no network. The app shows these behind a debug
// launch argument and CI screenshots each one.
import SwiftUI

public enum GsecOrganizeGallery {
    @MainActor
    public static var screens: [(id: String, title: String, view: AnyView)] {
        [
            ("organize.folder-tabs", "Folder tabs", AnyView(FolderTabsPreview())),
            ("organize.folders-manager", "Folders", AnyView(GsecFoldersManagerView(model: MockData.foldersModel()))),
            ("organize.folder-editor", "Folder editor", AnyView(GsecFolderEditorView(model: MockData.foldersModel().makeEditor(for: MockData.workFolder)))),
            ("organize.folder-editor-new", "New folder", AnyView(GsecFolderEditorView(model: MockData.foldersModel().makeEditor(for: nil)))),
            ("organize.chat-picker", "Folder chats", AnyView(NavigationStack {
                GsecChatPickerView(model: MockData.foldersModel().makeEditor(for: MockData.workFolder), mode: .include)
            })),
            ("organize.saved-pinned", "Saved pinned row", AnyView(SavedPinnedPreview())),
            ("organize.no-forward-admin", "No forwarding (admin)", AnyView(Form {
                GsecNoForwardSection(model: MockData.noForwardModel(enabled: true, canEdit: true))
            })),
            ("organize.no-forward-member", "No forwarding (member)", AnyView(Form {
                GsecNoForwardSection(model: MockData.noForwardModel(enabled: true, canEdit: false))
            })),
            ("organize.no-forward-menu", "Message menu, no forwarding", AnyView(NoForwardMenuPreview()))
        ]
    }
}

// MARK: - Mock data

@MainActor
enum MockData {
    static let chats: [GsecChatInfo] = [
        GsecChatInfo(id: "!saved:geopot.eu", name: GsecOrganizeL10n.tr("org_saved_title"), kind: .group),
        GsecChatInfo(id: "!anna:geopot.eu", name: "Anna", kind: .direct, isUnread: true),
        GsecChatInfo(id: "!peter:geopot.eu", name: "Peter", kind: .direct),
        GsecChatInfo(id: "!team:geopot.eu", name: "Team", kind: .group, isUnread: true),
        GsecChatInfo(id: "!family:geopot.eu", name: "Family", kind: .group, isMuted: true),
        GsecChatInfo(id: "!news:geopot.eu", name: "gsec News", kind: .group, isUnread: true),
        GsecChatInfo(id: "!boss:geopot.eu", name: "Boss", kind: .direct, isUnread: true)
    ]

    static let workFolder = GsecFolder(id: "work", name: "Work", emoji: "💼",
                                       includedRoomIDs: ["!boss:geopot.eu"], includeGroups: true,
                                       excludedRoomIDs: ["!family:geopot.eu"])
    static let unreadFolder = GsecFolder(id: "unread", name: "Unread", includeDirect: true, includeGroups: true,
                                         includeChannels: true, excludeRead: true)
    static let channelsFolder = GsecFolder(id: "channels", name: "Channels", emoji: "📣", includeChannels: true)

    static func foldersModel(selected: String? = nil) -> GsecFoldersModel {
        let defaults = UserDefaults(suiteName: "gsec.organize.gallery") ?? .standard
        let cache = GsecChannelCache(defaults: defaults)
        cache.record(roomID: "!news:geopot.eu", isChannel: true)
        let model = GsecFoldersModel(folderSet: GsecFolderSet(folders: [workFolder, unreadFolder, channelsFolder]),
                                     channelCache: cache)
        model.savedRoomID = "!saved:geopot.eu"
        model.updateChats(chats)
        model.selectedFolderID = selected
        return model
    }

    static func noForwardModel(enabled: Bool, canEdit: Bool) -> GsecNoForwardSettingModel {
        let store = GsecNoForwardStore(defaults: UserDefaults(suiteName: "gsec.organize.gallery") ?? .standard)
        store.apply(roomID: "!team:geopot.eu", enabled: enabled, timestamp: 0)
        return GsecNoForwardSettingModel(roomID: "!team:geopot.eu", canEdit: canEdit, store: store)
    }

    static func savedModel(exists: Bool) -> GsecSavedMessagesModel {
        GsecSavedMessagesModel(row: exists
            ? GsecSavedRowState(roomID: "!saved:geopot.eu", lastMessage: "> Meeting moved to 15:00 — Anna · Team", lastMessageDate: .now)
            : GsecSavedRowState())
    }
}

// MARK: - Composite previews

private struct MockRoomRow: View {
    let chat: GsecChatInfo

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(Color.secondary.opacity(0.25))
                .frame(width: 52, height: 52)
                .overlay(Image(systemName: GsecChatPickerView.icon(for: chat.kind)).foregroundStyle(.secondary))
            Text(chat.name).font(.body.weight(chat.isUnread ? .semibold : .regular))
            Spacer()
            if chat.isUnread { Circle().fill(Color.accentColor).frame(width: 12, height: 12) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

private struct FolderTabsPreview: View {
    @StateObject private var model = MockData.foldersModel(selected: "work")

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                GsecFolderTabsView(model: model)
                Divider().padding(.top, 8)
                ForEach(model.chats.filter { model.filterRoomIDs?.contains($0.id) ?? ($0.kind != .saved) }) { chat in
                    MockRoomRow(chat: chat)
                }
            }
        }
    }
}

private struct SavedPinnedPreview: View {
    @StateObject private var saved = MockData.savedModel(exists: true)
    @StateObject private var notYet = MockData.savedModel(exists: false)

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                GsecSavedMessagesRow(model: saved)
                Divider()
                ForEach(MockData.chats.dropFirst().prefix(4)) { MockRoomRow(chat: $0) }
                Divider().padding(.vertical, 24)
                GsecSavedMessagesRow(model: notYet)
            }
        }
    }
}

/// What the long-press menu of a message looks like in a room with no-forwarding on: reply, react, pin, copy link
/// stay; forward, copy, save, translate and "Save to Saved" are gone, and the notice explains why.
private struct NoForwardMenuPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(["arrowshape.turn.up.left", "pin", "link", "exclamationmark.bubble"], id: \.self) { icon in
                HStack(spacing: 16) {
                    Image(systemName: icon).frame(width: 24)
                    RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.25)).frame(width: 120, height: 12)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            Divider()
            GsecNoForwardMenuNotice()
            Spacer()
        }
        .padding(.top, 24)
    }
}
