// GSEC (R-2701-IOS C): iPhone navigation — the bottom bar (Chats · Channels · LoRa), the “+” menu of the
// chat list and the “Channels” tab (my communities and the channels outside them). The app (UserSessionFlowCoordinator,
// HomeScreen, SpacesScreen, GsecHomeTabsGlue.swift) only wires these to its coordinators.
import Foundation
import SwiftUI

// MARK: - Bottom bar

public enum GsecHomeTab: String, CaseIterable, Sendable {
    case chats
    case channels
    case lora

    /// The tabs of the bottom bar, in order. LoRa (gSecCore over Bluetooth) has no feature flag: it is
    /// always available, so the bar always has three items.
    public static func bar(showsLoRa: Bool = true) -> [GsecHomeTab] {
        allCases.filter { $0 != .lora || showsLoRa }
    }

    /// Element's global search is a tab with the `.search` role. iOS 26 detaches it from the bar (a separate search
    /// button), older systems would make it a fourth item; there the chat list keeps its own search field instead.
    public static func showsSearchTab(globalSearchEnabled: Bool, searchDetachesFromBar: Bool) -> Bool {
        globalSearchEnabled && searchDetachesFromBar
    }

    public var title: String {
        switch self {
        case .chats: GsecOrganizeL10n.tr("home_tab_chats")
        case .channels: GsecOrganizeL10n.tr("home_tab_channels")
        case .lora: GsecOrganizeL10n.tr("home_tab_lora")
        }
    }

    /// SF Symbol of the tab; nil = the app's own (Compound) icon.
    public var systemImage: String? {
        switch self {
        case .chats: nil
        case .channels: "megaphone"
        case .lora: "point.3.connected.trianglepath.dotted"
        }
    }
}

// MARK: - “+” of the chat list

public enum GsecHomeAddAction: String, CaseIterable, Sendable {
    case chat
    case group
    case channel
    case community

    public var title: String {
        switch self {
        case .chat: GsecOrganizeL10n.tr("home_add_chat")
        case .group: GsecOrganizeL10n.tr("home_add_group")
        case .channel: GsecOrganizeL10n.tr("home_add_channel")
        case .community: GsecOrganizeL10n.tr("home_add_community")
        }
    }

    public var systemImage: String {
        switch self {
        case .chat: "person"
        case .group: "person.3"
        case .channel: "megaphone"
        case .community: "building.2"
        }
    }

    /// Accessibility label of the “+” button itself.
    public static var menuLabel: String { GsecOrganizeL10n.tr("home_add") }
}

/// The “+” menu: new chat, group, channel and community.
public struct GsecHomeAddMenu<Label: View>: View {
    let actions: [GsecHomeAddAction]
    let perform: (GsecHomeAddAction) -> Void
    let label: () -> Label

    public init(actions: [GsecHomeAddAction] = GsecHomeAddAction.allCases,
                perform: @escaping (GsecHomeAddAction) -> Void,
                @ViewBuilder label: @escaping () -> Label) {
        self.actions = actions
        self.perform = perform
        self.label = label
    }

    public var body: some View {
        Menu {
            ForEach(actions, id: \.self) { action in
                Button {
                    perform(action)
                } label: {
                    SwiftUI.Label(action.title, systemImage: action.systemImage)
                }
            }
        } label: {
            label()
        }
        .accessibilityLabel(GsecHomeAddAction.menuLabel)
    }
}

// MARK: - “Channels” tab

/// The rooms of my joined communities (the app fills it from the space service); their channels are shown inside the
/// community, so the channel list of the tab leaves them out.
@MainActor
public final class GsecChannelsTabModel: ObservableObject {
    public static let shared = GsecChannelsTabModel()

    @Published public var communityRoomIDs: Set<String> = []

    public init() { }
}

public enum GsecChannelsTabList {
    /// The joined channels outside my communities: unread first, then by name.
    public static func channels(in chats: [GsecChatInfo], excluding communityRoomIDs: Set<String>) -> [GsecChatInfo] {
        chats
            .filter { $0.kind == .channel && $0.isJoined && !communityRoomIDs.contains($0.id) }
            .sorted { lhs, rhs in
                if lhs.isUnread != rhs.isUnread { return lhs.isUnread }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }

    public static var communitiesHeader: String { GsecOrganizeL10n.tr("channels_tab_communities") }
    public static var channelsHeader: String { GsecOrganizeL10n.tr("channels_tab_channels") }
    public static var channelsFooter: String { GsecOrganizeL10n.tr("channels_tab_channels_footer") }
    public static var emptyTitle: String { GsecOrganizeL10n.tr("channels_tab_empty") }
}

/// A section title of the “Channels” tab (grows with the text size, marked as a header for VoiceOver).
public struct GsecHomeSectionHeader: View {
    let title: String

    public init(_ title: String) {
        self.title = title
    }

    public var body: some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// “Channels”: the channels outside my communities; nothing when there are none.
public struct GsecChannelsTabSection: View {
    @ObservedObject var folders: GsecFoldersModel
    @ObservedObject var model: GsecChannelsTabModel
    let onOpen: (String) -> Void

    public init(folders: GsecFoldersModel, model: GsecChannelsTabModel = .shared, onOpen: @escaping (String) -> Void) {
        self.folders = folders
        self.model = model
        self.onOpen = onOpen
    }

    public var body: some View {
        let channels = GsecChannelsTabList.channels(in: folders.chats, excluding: model.communityRoomIDs)
        if !channels.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                GsecHomeSectionHeader(GsecChannelsTabList.channelsHeader)
                ForEach(channels) { chat in
                    Button {
                        onOpen(chat.id)
                    } label: {
                        GsecChannelsTabRow(chat: chat)
                    }
                    .buttonStyle(.plain)
                }
                Text(GsecChannelsTabList.channelsFooter)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
        }
    }
}

struct GsecChannelsTabRow: View {
    let chat: GsecChatInfo

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "megaphone.fill")
                .font(.body)
                .foregroundStyle(Color.accentColor)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
                .accessibilityHidden(true)
            Text(chat.name)
                .font(.body.weight(chat.isUnread ? .semibold : .regular))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 8)
            if chat.isUnread {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 10, height: 10)
                    .accessibilityLabel(GsecOrganizeL10n.tr("channels_tab_unread"))
            }
            Image(systemName: "chevron.right")
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
