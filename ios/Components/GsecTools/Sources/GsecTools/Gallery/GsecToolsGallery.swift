// GSEC (L2-D): simulator gallery — every new screen with mock data, no network.
import SwiftUI

public enum GsecToolsGallery {
    @MainActor
    public static var screens: [(id: String, title: String, view: AnyView)] {
        [
            ("tools-schedule-device", "Schedule sheet (encrypted chat, on this phone)",
             AnyView(ScheduleMessageSheet(roomName: "Mom", mode: .device, initialBody: "Happy name day! 🎉",
                                          initialDate: MockData.date(daysAhead: 1, hour: 8), initialRepeat: .never,
                                          onSave: { _, _, _ in nil }, onCancel: {}))),
            ("tools-schedule-server", "Schedule sheet (unencrypted chat, gsec server)",
             AnyView(ScheduleMessageSheet(roomName: "Building notices", mode: .server, initialBody: "Reminder: bin collection tomorrow morning.",
                                          initialDate: MockData.date(daysAhead: 6, hour: 19), initialRepeat: .weekly,
                                          onSave: { _, _, _ in nil }, onCancel: {}))),
            ("tools-scheduled-list", "Scheduled messages", AnyView(ScheduledMessagesList(engine: MockData.engine(), onClose: {}))),
            ("tools-gif-picker", "GIF picker (mock)", AnyView(GifPickerView(model: MockData.gifModel(), onSend: { _, _ in }, onCancel: {}))),
            ("tools-search", "Search", AnyView(GsecSearchView(model: GsecSearchModel(index: MockData.searchIndex(), query: "waiting"),
                                                              onOpen: { _, _ in }, onClose: {}))),
            ("tools-search-filters", "Search with filters (photos in one chat)",
             AnyView(GsecSearchView(model: MockData.filteredSearchModel(), onOpen: { _, _ in }, onClose: {})))
        ]
    }
}

enum MockData {
    static func date(daysAhead: Int, hour: Int) -> Date {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: daysAhead, to: calendar.startOfDay(for: Date())) ?? Date()
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
    }

    @MainActor
    static func engine() -> ScheduledMessagesEngine {
        let store = ScheduledMessageStore(url: nil)
        let account = "@me:geopot.eu"
        var birthday = ScheduledMessage(accountID: account, roomID: "!mom:geopot.eu", roomName: "Mom",
                                        body: "Happy name day! 🎉", anchor: date(daysAhead: 1, hour: 8),
                                        repeatRule: .never, mode: .device)
        birthday.createdAt = Date()
        let pills = ScheduledMessage(accountID: account, roomID: "!grandma:geopot.eu", roomName: "Grandma",
                                     body: "Don't forget your pills 💊", anchor: date(daysAhead: 0, hour: 20),
                                     repeatRule: .daily, mode: .device)
        var bins = ScheduledMessage(accountID: account, roomID: "!building:geopot.eu", roomName: "Building notices",
                                    body: "Reminder: bin collection tomorrow morning.", anchor: date(daysAhead: 2, hour: 19),
                                    repeatRule: .weekly, mode: .server)
        bins.serverDelays = (0..<10).map { ServerDelay(delayID: "syd_\($0)", index: $0, date: date(daysAhead: 2 + 7 * $0, hour: 19)) }
        bins.nextServerIndex = 10
        var rent = ScheduledMessage(accountID: account, roomID: "!flat:geopot.eu", roomName: "Rent",
                                    body: "This month's rent has been sent.", anchor: date(daysAhead: 3, hour: 9),
                                    repeatRule: .monthly, mode: .device)
        rent.problem = .sendFailed
        for message in [birthday, pills, bins, rent] { store.upsert(message) }
        return ScheduledMessagesEngine(accountID: account, store: store, delayedEvents: nil, sendNow: { _, _ in true })
    }

    struct GifProvider: GifProviding {
        func search(_ query: String) async throws -> [GifItem] {
            let names = ["Dancing cat", "Fireworks", "Wave", "Rainbow", "Carousel", "Stars", "Rain", "Sun", "Bubbles"]
            return names.enumerated().map { index, name in
                let url = URL(string: CommonsGifAPI.mediaPrefix() + "mock/\(index).gif")!
                return GifItem(id: index, title: "File:\(name).gif", mediaURL: url, thumbnailURL: url, width: 220, height: 220,
                               size: 120_000, artist: index.isMultiple(of: 2) ? "Jane Smith" : nil,
                               license: index.isMultiple(of: 3) ? "Public domain" : "CC BY-SA 4.0")
            }
        }

        func data(for url: URL) async throws -> Data {
            let seed = Double(Int(url.deletingPathExtension().lastPathComponent) ?? 0)
            let colors = (0..<6).map { step in
                CGColor(red: 0.2 + 0.1 * ((seed + Double(step)).truncatingRemainder(dividingBy: 7)),
                        green: 0.3 + 0.08 * seed.truncatingRemainder(dividingBy: 8), blue: 0.8 - 0.05 * Double(step), alpha: 1)
            }
            return GifAnimation.makeGIF(width: 120, height: 120, colors: colors) ?? Data()
        }
    }

    @MainActor
    static func gifModel() -> GifPickerModel {
        let model = GifPickerModel(provider: GifProvider(), initialQuery: "cat")
        return model
    }

    static func messages() -> [IndexedMessage] {
        let now = Date()
        func message(_ id: Int, _ room: (String, String), _ sender: (String, String), _ minutesAgo: Double,
                     _ kind: IndexedMessageKind, _ body: String) -> IndexedMessage {
            IndexedMessage(eventID: "$e\(id)", roomID: room.0, roomName: room.1, senderID: sender.0, senderName: sender.1,
                           timestamp: now.addingTimeInterval(-minutesAgo * 60), kind: kind, body: body)
        }
        let family = ("!family:geopot.eu", "Family"), work = ("!work:geopot.eu", "Work"), luke = ("!luke:geopot.eu", "Luke")
        let mom = ("@mom:geopot.eu", "Mom"), lukeSmith = ("@luke:geopot.eu", "Luke Smith"), me = ("@me:geopot.eu", "Me"), boss = ("@susan:geopot.eu", "Susan")
        return [
            message(1, family, mom, 12, .text, "I'm waiting for you outside the house at five, don't forget the keys."),
            message(2, luke, lukeSmith, 40, .text, "I'm waiting for you at the Clover cafe, do you still have time?"),
            message(3, work, boss, 90, .text, "The presentation is here: https://docs.geopot.eu/presentation — please review it by Friday."),
            message(4, family, me, 200, .image, "mountain-trip.jpg"),
            message(5, family, mom, 260, .image, "Another photo from the cabin"),
            message(6, work, boss, 1_000, .file, "budget-2027.xlsx"),
            message(7, luke, me, 1_440, .text, "Not waiting any longer, heading home."),
            message(8, work, me, 3_000, .text, "Meeting link: www.geopot.eu/meeting"),
            message(9, family, lukeSmith, 5_000, .video, "Fireworks over the river")
        ]
    }

    static func searchIndex() -> MessageSearchIndex? {
        let index = try? MessageSearchIndex(url: nil)
        index?.upsert(messages())
        return index
    }

    @MainActor
    static func filteredSearchModel() -> GsecSearchModel {
        let model = GsecSearchModel(index: searchIndex(), roomID: "!family:geopot.eu")
        model.setCategory(.photos)
        return model
    }
}
