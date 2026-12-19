import Foundation
@testable import GsecTools
import Testing

func indexWithMockData() throws -> MessageSearchIndex {
    let index = try MessageSearchIndex(url: nil)
    index.upsert(MockData.messages())
    return index
}

@Suite struct NormalizationTests {
    @Test func foldingIsCaseAndDiacriticsInsensitive() {
        #expect(TextNormalizer.fold("Wàiting for Zoë at the Crème Fête") == "waiting for zoe at the creme fete")
        #expect(TextNormalizer.fold("ÀÖÑÜ àöñü ÈÏÛ") == "aonu aonu eiu")
        #expect(TextNormalizer.tokens("  Whàt, yöu?! 2027 ") == ["what", "you", "2027"])
        #expect(TextNormalizer.matchExpression("Wàiting \"x\" luk") == #""waiting"* "x"* "luk"*"#)
        #expect(TextNormalizer.matchExpression(" .,! ") == nil)
    }

    @Test func linkDetection() {
        #expect(TextNormalizer.containsLink("see https://geopot.eu/x"))
        #expect(TextNormalizer.containsLink("www.geopot.eu"))
        #expect(!TextNormalizer.containsLink("httpsnot a link"))
    }

    @Test func snippetHighlightsOriginalTextWithDiacritics() {
        let snippet = TextNormalizer.snippet("Hi, wàiting by the house. Wàiting long!", query: "waiting")
        #expect(snippet.text == "Hi, wàiting by the house. Wàiting long!")
        #expect(snippet.highlights == [4..<11, 26..<33])
        let characters = Array(snippet.text)
        #expect(String(characters[4..<11]) == "wàiting" && String(characters[26..<33]) == "Wàiting")
        // Only word starts match ("iting" does not light up inside "wàiting")
        #expect(TextNormalizer.snippet("wàiting", query: "iting").highlights.isEmpty)
    }

    @Test func longSnippetIsCutAroundTheMatch() {
        let body = String(repeating: "word ", count: 40) + "Zürich " + String(repeating: "end ", count: 40)
        let snippet = TextNormalizer.snippet(body, query: "zur", radius: 30)
        #expect(snippet.text.hasPrefix("…") && snippet.text.hasSuffix("…"))
        let characters = Array(snippet.text)
        let highlight = try! #require(snippet.highlights.first)
        #expect(String(characters[highlight]) == "Zür")
    }
}

@Suite struct MessageSearchIndexTests {
    @Test func diacriticsInsensitivePrefixSearch() throws {
        let index = try indexWithMockData()
        #expect(Set(index.search("waiting for", filter: SearchFilter()).map(\.message.eventID)) == ["$e1", "$e2"])
        #expect(index.search("WÀITING FÖR", filter: SearchFilter()).count == 2)
        #expect(index.search("clov", filter: SearchFilter()).map(\.message.eventID) == ["$e2"])
        #expect(index.search("forg key", filter: SearchFilter()).map(\.message.eventID) == ["$e1"]) // all words, prefixes
        #expect(index.search("not wait", filter: SearchFilter()).map(\.message.eventID) == ["$e7"])
        #expect(index.search("xyz", filter: SearchFilter()).isEmpty)
        #expect(index.search("", filter: SearchFilter()).isEmpty)
        // newest first
        #expect(index.search("waiting for", filter: SearchFilter()).map(\.message.eventID) == ["$e1", "$e2"])
    }

    @Test func filters() throws {
        let index = try indexWithMockData()
        #expect(index.search("waiting for", filter: SearchFilter(roomID: "!luke:geopot.eu")).map(\.message.eventID) == ["$e2"])
        #expect(index.search("waiting for", filter: SearchFilter(senderID: "@mom:geopot.eu")).map(\.message.eventID) == ["$e1"])
        #expect(index.search("", filter: SearchFilter(category: .photos)).map(\.message.eventID) == ["$e4", "$e5", "$e9"])
        #expect(index.search("", filter: SearchFilter(roomID: "!family:geopot.eu", category: .photos)).count == 3)
        #expect(index.search("", filter: SearchFilter(category: .files)).map(\.message.eventID) == ["$e6"])
        #expect(index.search("", filter: SearchFilter(category: .links)).map(\.message.eventID) == ["$e3", "$e8"])
        #expect(index.search("present", filter: SearchFilter(category: .links)).map(\.message.eventID) == ["$e3"])
        #expect(index.search("mountain", filter: SearchFilter(category: .photos)).map(\.message.eventID) == ["$e4"]) // file name
        #expect(index.search("", filter: SearchFilter(category: .all)).isEmpty)
        #expect(index.search("", filter: SearchFilter(category: .photos), limit: 1, offset: 1).map(\.message.eventID) == ["$e5"])
    }

    @Test func facets() throws {
        let index = try indexWithMockData()
        #expect(index.count() == 9)
        #expect(index.rooms().map(\.id) == ["!family:geopot.eu", "!luke:geopot.eu", "!work:geopot.eu"])
        #expect(index.senders(roomID: "!luke:geopot.eu").map(\.name) == ["Luke Smith", "Me"])
        #expect(index.senders(roomID: nil).count == 4)
    }

    @Test func editsReplaceAndRedactionsRemove() throws {
        let index = try indexWithMockData()
        var edited = try #require(MockData.messages().first { $0.eventID == "$e1" })
        edited.body = "I'll be late, sorry."
        index.upsert([edited])
        #expect(index.count() == 9)
        #expect(index.search("forget", filter: SearchFilter()).isEmpty)
        #expect(index.search("late", filter: SearchFilter()).map(\.message.eventID) == ["$e1"])
        index.remove(eventIDs: ["$e1", "$unknown"])
        #expect(index.search("late", filter: SearchFilter()).isEmpty)
        #expect(!index.contains(eventID: "$e1"))
        index.removeRoom("!work:geopot.eu")
        #expect(index.count() == 5)
        index.wipe()
        #expect(index.count() == 0 && index.search("waiting for", filter: SearchFilter()).isEmpty)
    }

    @Test func quotesAndOperatorsInQueriesAreSafe() throws {
        let index = try indexWithMockData()
        for query in ["\"", "AND", "OR NOT", "*", "a\"b", "(", "waiting)", "NEAR(x y)", "'; DROP TABLE messages; --"] {
            _ = index.search(query, filter: SearchFilter())
        }
        #expect(index.count() == 9)
    }

    @Test func persistsInAProtectedFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gsec-tools-search-\(UUID().uuidString)")
        try ProtectedStorage.prepare(directory)
        let url = directory.appendingPathComponent("search.sqlite")
        do {
            let index = try MessageSearchIndex(url: url)
            index.upsert(MockData.messages())
        }
        let reopened = try MessageSearchIndex(url: url)
        #expect(reopened.search("waiting for", filter: SearchFilter()).count == 2)
        #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func feederDedupesAndRemoves() throws {
        let index = try MessageSearchIndex(url: nil)
        let feeder = SearchIndexFeeder(makeIndex: { _ in index })
        let messages = MockData.messages()
        feeder.feed(accountID: "@a", items: messages.map { .message($0) })
        feeder.feed(accountID: "@a", items: messages.map { .message($0) })
        feeder.flush()
        #expect(index.count() == 9)
        feeder.feed(accountID: "@a", items: [.removed(eventID: "$e2")])
        feeder.flush()
        #expect(index.count() == 8)
        #expect(feeder.index(accountID: "@a") === index)
        feeder.wipe(accountID: "@a")
        #expect(index.count() == 0)
    }

    @Test func accountFileNamesAreStableAndDistinct() {
        #expect(ProtectedStorage.accountFileStem("@a:geopot.eu") == ProtectedStorage.accountFileStem("@a:geopot.eu"))
        #expect(ProtectedStorage.accountFileStem("@a:geopot.eu") != ProtectedStorage.accountFileStem("@b:geopot.eu"))
        #expect(ProtectedStorage.accountFileStem("@a:geopot.eu").count == 16)
    }
}

@MainActor
@Suite struct SearchModelTests {
    @Test func modelAppliesFilters() throws {
        let model = GsecSearchModel(index: try indexWithMockData(), query: "waiting for")
        #expect(model.hits.count == 2)
        model.setRoom("!family:geopot.eu")
        #expect(model.hits.map(\.message.eventID) == ["$e1"])
        #expect(model.roomName == "Family")
        model.setSender("@luke:geopot.eu")
        #expect(model.hits.isEmpty)
        model.setRoom("!work:geopot.eu") // Luke never wrote there → sender filter dropped
        #expect(model.filter.senderID == nil)
        model.query = ""
        model.setCategory(.links)
        #expect(model.hits.map(\.message.eventID) == ["$e3", "$e8"])
    }

    @Test func fixedRoomCannotBeChanged() throws {
        let model = GsecSearchModel(index: try indexWithMockData(), query: "waiting for", roomID: "!luke:geopot.eu")
        model.setRoom(nil)
        #expect(model.filter.roomID == "!luke:geopot.eu")
        #expect(model.hits.map(\.message.eventID) == ["$e2"])
    }
}

@Suite struct FeederRoomRemovalTests {
    @Test func removeRoomDropsItsMessages() throws {
        let index = try MessageSearchIndex(url: nil)
        let feeder = SearchIndexFeeder(makeIndex: { _ in index })
        feeder.feed(accountID: "@a", items: MockData.messages().map { .message($0) })
        feeder.removeRoom(accountID: "@a", roomID: "!family:geopot.eu")
        feeder.flush()
        #expect(index.count() == 5)
        // After the removal the same items can be indexed again (the dedupe cache was reset).
        feeder.feed(accountID: "@a", items: MockData.messages().map { .message($0) })
        feeder.flush()
        #expect(index.count() == 9)
    }
}

/// GSEC (L2-E): "Clear history" removes the chat's rows up to the cutoff, newer ones and other chats stay.
@Suite struct ClearHistoryIndexRemovalTests {
    @Test func removeRoomUpToCutoffKeepsNewerMessagesAndOtherRooms() throws {
        let index = try MessageSearchIndex(url: nil)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        func message(_ id: String, _ room: String, _ secondsAfterBase: Double) -> IndexedMessage {
            IndexedMessage(eventID: id, roomID: room, roomName: "R", senderID: "@a:geopot.eu", senderName: "A",
                           timestamp: base.addingTimeInterval(secondsAfterBase), kind: .text, body: "message \(id)")
        }
        index.upsert([message("$old1", "!r:geopot.eu", -60), message("$cut", "!r:geopot.eu", 0),
                      message("$new", "!r:geopot.eu", 1), message("$other", "!o:geopot.eu", -60)])
        let feeder = SearchIndexFeeder(makeIndex: { _ in index })
        feeder.removeRoom(accountID: "@a", roomID: "!r:geopot.eu", upTo: UInt64(base.timeIntervalSince1970 * 1000))
        feeder.flush()
        #expect(!index.contains(eventID: "$old1"))
        #expect(!index.contains(eventID: "$cut"))
        #expect(index.contains(eventID: "$new"))
        #expect(index.contains(eventID: "$other"))
        #expect(index.count() == 2)
    }
}
