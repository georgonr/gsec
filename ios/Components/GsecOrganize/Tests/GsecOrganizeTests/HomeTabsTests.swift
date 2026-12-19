// GSEC (R-2701-IOS C): the iPhone bottom bar, the “+” menu and the “Channels” tab.
import Foundation
@testable import GsecOrganize
import Testing

@Suite struct HomeTabsTests {
    @Test func barHasThreeTabsInOrder() {
        #expect(GsecHomeTab.bar() == [.chats, .channels, .lora])
        #expect(GsecHomeTab.bar(showsLoRa: false) == [.chats, .channels])
    }

    @Test func everyTabHasALabelAndTheBarItemsHaveIcons() {
        for tab in GsecHomeTab.allCases {
            #expect(!tab.title.isEmpty && !tab.title.hasPrefix("home_tab_"), "\(tab)")
        }
        #expect(GsecHomeTab.chats.systemImage == nil) // the app's Compound chat icon
        #expect(GsecHomeTab.channels.systemImage != nil && GsecHomeTab.lora.systemImage != nil)
        #expect(Set(GsecHomeTab.allCases.compactMap(\.systemImage)).count == 2)
    }

    @Test func englishLabels() throws {
        let url = L10nTests.root.appendingPathComponent("Sources/GsecOrganize/Resources/en.lproj/Localizable.strings")
        let en = try #require(NSDictionary(contentsOf: url) as? [String: String])
        #expect(["chats", "channels", "lora"].map { en["home_tab_\($0)"] } == ["Chats", "Channels", "LoRa"])
    }

    @Test func searchTabOnlyWhereItLeavesTheBar() {
        #expect(GsecHomeTab.showsSearchTab(globalSearchEnabled: true, searchDetachesFromBar: true))
        #expect(!GsecHomeTab.showsSearchTab(globalSearchEnabled: true, searchDetachesFromBar: false))
        #expect(!GsecHomeTab.showsSearchTab(globalSearchEnabled: false, searchDetachesFromBar: true))
    }

    @Test func addMenuOffersChatGroupChannelAndCommunity() {
        #expect(GsecHomeAddAction.allCases == [.chat, .group, .channel, .community])
        for action in GsecHomeAddAction.allCases {
            #expect(!action.title.isEmpty && !action.title.hasPrefix("home_add"), "\(action)")
        }
        #expect(!GsecHomeAddAction.menuLabel.isEmpty)
    }

    @Test func channelsTabListsChannelsOutsideCommunities() {
        let chats = [
            GsecChatInfo(id: "!dm:x", name: "Anna", kind: .direct, isUnread: true),
            GsecChatInfo(id: "!g:x", name: "Team", kind: .group),
            GsecChatInfo(id: "!b:x", name: "beta", kind: .channel),
            GsecChatInfo(id: "!a:x", name: "Alfa", kind: .channel),
            GsecChatInfo(id: "!z:x", name: "Zeta", kind: .channel, isUnread: true),
            GsecChatInfo(id: "!ann:x", name: "Announcements", kind: .channel, isUnread: true),
            GsecChatInfo(id: "!left:x", name: "Left", kind: .channel, isJoined: false),
            GsecChatInfo(id: "!s:x", name: "Saved", kind: .saved)
        ]
        let rows = GsecChannelsTabList.channels(in: chats, excluding: ["!ann:x"])
        #expect(rows.map(\.id) == ["!z:x", "!a:x", "!b:x"])
        #expect(GsecChannelsTabList.channels(in: [], excluding: []).isEmpty)
    }

    @MainActor @Test func channelsAreDetectedWithoutAChannelFolder() async throws {
        let defaults = UserDefaults(suiteName: "gsec.organize.tests.\(UUID().uuidString)")!
        let model = GsecFoldersModel(channelCache: GsecChannelCache(defaults: defaults))
        model.channelLookup = { $0 == "!c:x" }
        model.detectsAllChannels = true
        model.updateChats([GsecChatInfo(id: "!g:x", name: "Team", kind: .group),
                           GsecChatInfo(id: "!c:x", name: "News", kind: .group)])
        for _ in 0..<100 where !model.chats.contains(where: { $0.kind == .channel }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(GsecChannelsTabList.channels(in: model.chats, excluding: []).map(\.id) == ["!c:x"])
        #expect(model.chats.first { $0.id == "!g:x" }?.kind == .group)
    }
}
