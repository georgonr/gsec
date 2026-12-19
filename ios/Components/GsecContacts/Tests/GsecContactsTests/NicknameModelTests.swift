// GSEC (L2-F): codec round trips, the merge rule and name resolution precedence.
import Foundation
@testable import GsecContacts
import Testing

let jan = "@jan:geopot.eu"
let eva = "@eva:geopot.eu"

func map(_ pairs: [(String, String?, UInt64)]) -> GsecNicknameMap {
    GsecNicknameMap(entries: Dictionary(uniqueKeysWithValues: pairs.map { ($0.0, GsecNicknameEntry(name: $0.1, timestamp: $0.2)) }))
}

@Suite struct CodecTests {
    @Test func messageContentRoundTrip() throws {
        let original = map([(jan, "Johnny", 1000), (eva, nil, 2000)])
        let json = GsecNicknameCodec.messageContentJSON(original)
        #expect(GsecNicknameCodec.decode(json) == original)

        let object = try #require(GsecJSON.object(json))
        #expect(object["msgtype"] as? String == "m.notice")
        #expect((object["body"] as? String)?.isEmpty == false)
        let payload = try #require(object[GsecContactsEventType.nicknamesField] as? [String: Any])
        #expect(payload["version"] as? Int == 1)
        #expect((payload["updated_ts"] as? NSNumber)?.uint64Value == 2000)
        let names = try #require(payload["names"] as? [String: [String: Any]])
        #expect(names[jan]?["name"] as? String == "Johnny")
        #expect(names[eva]?["name"] == nil) // tombstone: restored
    }

    @Test func decodesTheWholeEventFromTheTimeline() {
        let content = GsecNicknameCodec.messageContentJSON(map([(jan, "Johnny", 5)]))
        let event = #"{"type":"m.room.message","sender":"@me:geopot.eu","event_id":"$x","content":\#(content)}"#
        #expect(GsecNicknameCodec.decode(event, ownUserID: "@me:geopot.eu")?.nickname(for: jan) == "Johnny")
        // Somebody else wrote into the room: ignored.
        #expect(GsecNicknameCodec.decode(event, ownUserID: "@mallory:geopot.eu") == nil)
        // Other event types are ignored.
        let reaction = #"{"type":"m.reaction","sender":"@me:geopot.eu","content":\#(content)}"#
        #expect(GsecNicknameCodec.decode(reaction) == nil)
    }

    @Test func acceptsThePlainStringForm() {
        let json = #"{"msgtype":"m.notice","body":"x","eu.geopot.gsec.nicknames":{"version":1,"names":{"@jan:geopot.eu":"  Johnny  "},"updated_ts":77}}"#
        let decoded = GsecNicknameCodec.decode(json)
        #expect(decoded?.entries[jan] == GsecNicknameEntry(name: "Johnny", timestamp: 77))
    }

    @Test func ignoresGarbage() {
        #expect(GsecNicknameCodec.decode(nil) == nil)
        #expect(GsecNicknameCodec.decode("not json") == nil)
        #expect(GsecNicknameCodec.decode(#"{"msgtype":"m.text","body":"hi"}"#) == nil)
        let badIDs = #"{"eu.geopot.gsec.nicknames":{"names":{"jan":"X","@ok:geopot.eu":"Ok"}}}"#
        #expect(GsecNicknameCodec.decode(badIDs)?.names == ["@ok:geopot.eu": "Ok"])
    }

    @Test func pointerRoundTrip() {
        let record = GsecPrivateStoreRecord(roomID: "!abc:geopot.eu", createdTimestamp: 42)
        #expect(GsecPrivateStoreRecord.decode(record.encoded()) == record)
        #expect(GsecPrivateStoreRecord.decode(#"{"room_id":"nope"}"#) == nil)
        #expect(GsecPrivateStoreRecord.decode(#"{"version":1,"room_id":"!a:geopot.eu"}"#)?.createdTimestamp == 0)
    }

    @Test func localCopyRoundTrip() {
        let copy = GsecNicknameLocalCopy(map: map([(jan, "Johnny", 1), (eva, nil, 2)]), needsPublish: true, roomID: "!r:geopot.eu")
        #expect(GsecNicknameLocalCopy.decode(copy.encoded()) == copy)
    }
}

@Suite struct MergeTests {
    @Test func newerEntryWinsPerContact() {
        let a = map([(jan, "Johnny", 10), (eva, "Eve", 1)])
        let b = map([(jan, "Jack", 5), (eva, "Evie", 20)])
        let merged = a.merged(with: b)
        #expect(merged.names == [jan: "Johnny", eva: "Evie"])
    }

    @Test func mergeIsCommutativeAssociativeIdempotent() {
        let a = map([(jan, "A", 3), (eva, nil, 9)])
        let b = map([(jan, "B", 3), (eva, "E", 8)])
        let c = map([("@x:geopot.eu", "X", 1), (jan, nil, 2)])
        #expect(a.merged(with: b) == b.merged(with: a))
        #expect(a.merged(with: b).merged(with: c) == a.merged(with: b.merged(with: c)))
        #expect(a.merged(with: a) == a)
        // Equal timestamps: the deterministic tie-break picks the same entry everywhere.
        #expect(a.merged(with: b).nickname(for: jan) == "B")
    }

    @Test func restoreWinsOverAnOlderName() {
        let phone = map([(jan, nil, 50)]) // restored later
        let tablet = map([(jan, "Johnny", 40)])
        #expect(phone.merged(with: tablet).nickname(for: jan) == nil)
        #expect(tablet.merged(with: phone).nickname(for: jan) == nil)
    }

    @Test func localEditBeatsWhatIsKnownEvenWithASkewedClock() {
        var m = map([(jan, "Johnny", 1_000)])
        m.set("Jack", for: jan, at: 10) // the clock is behind
        #expect(m.entries[jan]?.timestamp == 1_001)
        #expect(m.nickname(for: jan) == "Jack")
        m.set("   ", for: jan, at: 10)
        #expect(m.nickname(for: jan) == nil)
        #expect(m.entries[jan] != nil) // tombstone kept for the merge
    }

    @Test func hasNews() {
        let remote = map([(jan, "Johnny", 10)])
        #expect(!remote.hasNews(comparedTo: remote))
        #expect(map([(jan, "Johnny", 10), (eva, "E", 1)]).hasNews(comparedTo: remote))
        #expect(!map([(jan, "Old", 5)]).hasNews(comparedTo: remote))
    }

    @Test func validation() {
        #expect(GsecNicknameValidation.normalized("  John \n  Smith ") == "John Smith")
        #expect(GsecNicknameValidation.normalized("\u{0007}") == nil)
        #expect(GsecNicknameValidation.normalized(String(repeating: "a", count: 100))?.count == GsecNicknameValidation.maxLength)
        #expect(GsecNicknameValidation.isTooLong(String(repeating: "a", count: 65)))
    }
}

@Suite struct ResolutionTests {
    let names = map([(jan, "Johnny", 1), (eva, nil, 2)])

    @Test func personNamePrecedence() {
        #expect(GsecNameResolver.personName(userID: jan, displayName: "John Smith", nicknames: names) == "Johnny")
        #expect(GsecNameResolver.personName(userID: eva, displayName: "Eva", nicknames: names) == "Eva") // restored
        #expect(GsecNameResolver.personName(userID: "@x:geopot.eu", displayName: "", nicknames: names) == "@x:geopot.eu")
    }

    @Test func dmNamePrecedence() {
        // 1:1 DM without a room name: my custom name.
        #expect(GsecNameResolver.roomName(isDM: true, rawName: nil, heroIDs: [jan], computedName: "John Smith", nicknames: names) == "Johnny")
        #expect(GsecNameResolver.roomName(isDM: true, rawName: "", heroIDs: [jan], computedName: "John Smith", nicknames: names) == "Johnny")
        // The DM was given a name: everybody's choice wins.
        #expect(GsecNameResolver.roomName(isDM: true, rawName: "Project", heroIDs: [jan], computedName: "Project", nicknames: names) == "Project")
        // Groups and DMs with more people keep the SDK name.
        #expect(GsecNameResolver.roomName(isDM: false, rawName: nil, heroIDs: [jan], computedName: "John Smith", nicknames: names) == "John Smith")
        #expect(GsecNameResolver.roomName(isDM: true, rawName: nil, heroIDs: [jan, eva], computedName: "John and Eva", nicknames: names) == "John and Eva")
        // No custom name for the partner.
        #expect(GsecNameResolver.roomName(isDM: true, rawName: nil, heroIDs: [eva], computedName: "Eva", nicknames: names) == "Eva")
    }

    @Test func storeHooks() {
        let store = GsecNicknameStore(directory: nil)
        store.replace(with: GsecNicknameLocalCopy(map: names, roomID: "!private:geopot.eu"))
        #expect(store.displayName(for: jan, original: "John Smith") == "Johnny")
        #expect(store.originalName(for: jan) == "John Smith") // remembered for the profile screen
        #expect(store.displayName(for: eva, original: "Eva") == "Eva")
        #expect(store.displayName(for: "@x:geopot.eu", original: nil) == nil)

        #expect(store.roomName(roomID: "!dm:geopot.eu", isDM: true, rawName: nil, heroIDs: [jan], computedName: "John Smith") == "Johnny")
        _ = store.roomName(roomID: "!group:geopot.eu", isDM: false, rawName: "G", heroIDs: [jan], computedName: "G")
        #expect(store.directRoomIDs(matchingSearch: "john") == ["!dm:geopot.eu"])
        #expect(store.directRoomIDs(matchingSearch: "JÖHN") == ["!dm:geopot.eu"]) // case + diacritics
        #expect(store.directRoomIDs(matchingSearch: "Smith").isEmpty) // the original name is matched by the SDK itself
        #expect(store.directRoomIDs(matchingSearch: " ").isEmpty)
        #expect(store.isPrivateStoreRoom("!private:geopot.eu"))
        #expect(!store.isPrivateStoreRoom("!dm:geopot.eu"))
    }

    @Test func storePersistsPerAccount() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gsec-contacts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = GsecNicknameStore(directory: dir)
        store.configure(accountID: "@me:geopot.eu")
        store.setLocal("Johnny", for: jan, now: 5)
        #expect(store.localCopy.needsPublish)

        let again = GsecNicknameStore(directory: dir)
        again.configure(accountID: "@me:geopot.eu")
        #expect(again.nickname(for: jan) == "Johnny")
        again.configure(accountID: "@other:geopot.eu")
        #expect(again.nickname(for: jan) == nil)
    }
}
