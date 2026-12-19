// GSEC (L2c): checklist codec, fallback body and reaction aggregation.
import Foundation
@testable import GsecContent
import Testing

@Suite struct ChecklistCodecTests {
    @Test func makeNormalizesAndDeduplicates() throws {
        let checklist = try #require(GsecChecklist.make(title: "  Shopping \n", itemTexts: ["  milk ", "", "Milk", "fresh\nbread", String(repeating: "x", count: 300)],
                                                        allowOthersToAdd: true))
        #expect(checklist.title == "Shopping")
        #expect(checklist.items.map(\.text) == ["milk", "fresh bread", String(repeating: "x", count: GsecChecklist.maxItemLength)])
        #expect(Set(checklist.items.map(\.id)).count == 3)
        #expect(GsecChecklist.make(title: "x", itemTexts: ["  ", ""], allowOthersToAdd: false) == nil)
    }

    @Test func roundTripThroughEventJSON() throws {
        let checklist = GsecChecklist(id: "abc", title: "Trip <weekend>", items: [.init(id: "1", text: "Tent & sleeping bags")], allowOthersToAdd: false)
        let content = checklist.contentJSONObject
        let event: [String: Any] = ["type": "m.room.message", "sender": "@a:geopot.eu", "content": content]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: event, options: [.prettyPrinted]), as: UTF8.self)
        #expect(GsecChecklist.decode(eventJSON: json) == checklist)
        // content only works too
        let contentJSON = String(decoding: try JSONSerialization.data(withJSONObject: content), as: UTF8.self)
        #expect(GsecChecklist.decode(eventJSON: contentJSON) == checklist)
    }

    @Test func wireFormatUsesSnakeCaseAndNamespacedKey() throws {
        let checklist = GsecChecklist(id: "abc", title: "T", items: [.init(id: "1", text: "a")], allowOthersToAdd: true)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(checklist.extraContentJSON.utf8)) as? [String: Any])
        let inner = try #require(object["eu.geopot.gsec.checklist"] as? [String: Any])
        #expect(inner["allow_others_to_add"] as? Bool == true)
        #expect(inner["id"] as? String == "abc")
        #expect((inner["items"] as? [[String: Any]])?.first?["text"] as? String == "a")
        #expect(object.count == 1)
    }

    @Test func readableFallbackBody() {
        let checklist = GsecChecklist(id: "x", title: "Shopping", items: [.init(id: "1", text: "milk"), .init(id: "2", text: "<b>bread</b>")], allowOthersToAdd: true)
        #expect(checklist.body == "📋 Shopping\n☐ milk\n☐ <b>bread</b>")
        #expect(checklist.formattedBody == "<p><strong>📋 Shopping</strong></p><ul><li>☐ milk</li><li>☐ &lt;b&gt;bread&lt;/b&gt;</li></ul>")
        #expect(checklist.contentJSONObject["msgtype"] as? String == "m.text")
        #expect(GsecChecklist.bodyMayBeChecklist(checklist.body))
        let untitled = GsecChecklist(id: "x", title: "", items: [.init(id: "1", text: "a")], allowOthersToAdd: true)
        #expect(untitled.body == "☐ a")
    }

    @Test func rejectsForeignOrBrokenContent() {
        #expect(GsecChecklist.decode(eventJSON: nil) == nil)
        #expect(GsecChecklist.decode(eventJSON: "not json") == nil)
        #expect(GsecChecklist.decode(eventJSON: #"{"content":{"msgtype":"m.text","body":"☐ a"}}"#) == nil)
        #expect(GsecChecklist.decode(eventJSON: #"{"content":{"eu.geopot.gsec.checklist":{"id":"x","items":[]}}}"#) == nil)
        #expect(GsecChecklist.decode(eventJSON: #"{"content":{"eu.geopot.gsec.checklist":"x"}}"#) == nil)
        // missing optional fields default, duplicates are dropped
        let decoded = GsecChecklist.decode(eventJSON: #"{"content":{"eu.geopot.gsec.checklist":{"id":"x","items":[{"id":"1","text":"a"},{"id":"2","text":"A"}]}}}"#)
        #expect(decoded?.items.count == 1)
        #expect(decoded?.allowOthersToAdd == false)
        #expect(decoded?.title == "")
    }
}

@Suite struct ChecklistAggregationTests {
    let author = "@author:geopot.eu"
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    func checklist(allowOthers: Bool) -> GsecChecklist {
        GsecChecklist(id: "c", title: "T", items: [.init(id: "1", text: "Milk"), .init(id: "2", text: "Bread")], allowOthersToAdd: allowOthers)
    }

    @Test func ticksShowWhoAndWhen() {
        let reactions = [
            GsecReaction(key: "✅ Milk", senders: [.init(userID: "@b:geopot.eu", date: t0.addingTimeInterval(20)),
                                                    .init(userID: "@a:geopot.eu", date: t0.addingTimeInterval(10))]),
            GsecReaction(key: "👍", senders: [.init(userID: "@a:geopot.eu", date: t0)])
        ]
        let state = GsecChecklistAggregator.aggregate(checklist: checklist(allowOthers: false), authorID: author, reactions: reactions)
        #expect(state.items[0].isDone)
        #expect(state.items[0].ticks.map(\.userID) == ["@a:geopot.eu", "@b:geopot.eu"]) // oldest first
        #expect(state.items[0].isTicked(by: "@b:geopot.eu"))
        #expect(!state.items[1].isDone)
        #expect(state.doneCount == 1)
        #expect(state.consumedReactionKeys == ["✅ Milk"]) // 👍 stays in the normal reaction strip
    }

    @Test func tickMatchingIsCaseInsensitiveAndIgnoresUnknownItems() {
        let reactions = [GsecReaction(key: "✅ milk", senders: [.init(userID: "@a:geopot.eu", date: t0)]),
                         GsecReaction(key: "✅ Butter", senders: [.init(userID: "@a:geopot.eu", date: t0)])]
        let state = GsecChecklistAggregator.aggregate(checklist: checklist(allowOthers: false), authorID: author, reactions: reactions)
        #expect(state.items[0].isDone)
        #expect(!state.consumedReactionKeys.contains("✅ Butter"))
    }

    @Test func additionsRespectTheSetting() {
        let reactions = [
            GsecReaction(key: "➕ Butter", senders: [.init(userID: "@other:geopot.eu", date: t0.addingTimeInterval(5))]),
            GsecReaction(key: "➕ Cheese", senders: [.init(userID: author, date: t0.addingTimeInterval(1))]),
            GsecReaction(key: "✅ Butter", senders: [.init(userID: author, date: t0.addingTimeInterval(9))])
        ]
        let closed = GsecChecklistAggregator.aggregate(checklist: checklist(allowOthers: false), authorID: author, reactions: reactions)
        #expect(closed.items.map(\.text) == ["Milk", "Bread", "Cheese"])
        #expect(closed.items[2].addedBy == author)
        #expect(!closed.consumedReactionKeys.contains("➕ Butter")) // not hidden: still visible as a plain reaction
        #expect(!closed.consumedReactionKeys.contains("✅ Butter"))
        #expect(!closed.canAdd(userID: "@other:geopot.eu"))
        #expect(closed.canAdd(userID: author))

        let open = GsecChecklistAggregator.aggregate(checklist: checklist(allowOthers: true), authorID: author, reactions: reactions)
        #expect(open.items.map(\.text) == ["Milk", "Bread", "Cheese", "Butter"]) // ordered by time of addition
        #expect(open.items[3].addedBy == "@other:geopot.eu")
        #expect(open.items[3].isDone)
        #expect(open.consumedReactionKeys == ["➕ Butter", "➕ Cheese", "✅ Butter"])
    }

    @Test func duplicateAdditionsAreMerged() {
        let reactions = [GsecReaction(key: "➕ milk", senders: [.init(userID: author, date: t0)]),
                         GsecReaction(key: "➕ Eggs", senders: [.init(userID: "@x:geopot.eu", date: t0.addingTimeInterval(3)),
                                                                  .init(userID: "@y:geopot.eu", date: t0.addingTimeInterval(2))])]
        let state = GsecChecklistAggregator.aggregate(checklist: checklist(allowOthers: true), authorID: author, reactions: reactions)
        #expect(state.items.map(\.text) == ["Milk", "Bread", "Eggs"])
        #expect(state.items[2].addedBy == "@y:geopot.eu") // earliest adder
        #expect(state.consumedReactionKeys.contains("➕ milk"))
    }

    @Test func addReactionKeyValidation() {
        let state = GsecChecklistAggregator.aggregate(checklist: checklist(allowOthers: false), authorID: author, reactions: [])
        #expect(state.addReactionKey(text: "  Butter ", userID: author) == "➕ Butter")
        #expect(state.addReactionKey(text: "milk", userID: author) == nil)
        #expect(state.addReactionKey(text: "  ", userID: author) == nil)
        #expect(state.addReactionKey(text: "Butter", userID: "@other:geopot.eu") == nil)
        #expect(state.items[0].tickKey == "✅ Milk")
    }
}

@Suite @MainActor struct ChecklistComposerTests {
    @Test func composerBuildsChecklist() {
        let model = GsecChecklistComposerModel()
        #expect(!model.canCreate)
        model.title = "Shopping"
        model.items[0].text = "milk"
        #expect(model.canCreate)
        model.addItem()
        #expect(model.items.count == 3)
        model.remove(model.items[1])
        #expect(model.items.count == 2)
        model.allowOthersToAdd = false
        #expect(model.checklist?.items.map(\.text) == ["milk"])
        #expect(model.checklist?.allowOthersToAdd == false)
    }
}
