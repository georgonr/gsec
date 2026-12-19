// GSEC (L2-B): saved messages record / race resolution / copied contents, and the no-forwarding codec and store.
import Foundation
@testable import GsecOrganize
import Testing

@Suite struct SavedRecordTests {
    @Test func roundTrip() {
        let record = GsecSavedMessagesRecord(roomID: "!s:geopot.eu", createdTimestamp: 1_764_000_000_000)
        let json = record.encoded()
        #expect(json == #"{"created_ts":1764000000000,"room_id":"!s:geopot.eu","version":1}"#)
        #expect(GsecSavedMessagesRecord.decode(json) == record)
    }

    @Test func invalidRecords() {
        #expect(GsecSavedMessagesRecord.decode(nil) == nil)
        #expect(GsecSavedMessagesRecord.decode("{}") == nil)
        #expect(GsecSavedMessagesRecord.decode(##"{"room_id":"#alias:x"}"##) == nil)
        #expect(GsecSavedMessagesRecord.decode(#"{"room_id":"!a:x"}"#)?.createdTimestamp == 0)
    }

    @Test func oldestWinsThenSmallerID() {
        let a = GsecSavedMessagesRecord(roomID: "!b:x", createdTimestamp: 100)
        let b = GsecSavedMessagesRecord(roomID: "!a:x", createdTimestamp: 200)
        #expect(GsecSavedMessagesRecord.winner(a, b) == a)
        #expect(GsecSavedMessagesRecord.winner(b, a) == a)
        let c = GsecSavedMessagesRecord(roomID: "!a:x", createdTimestamp: 100)
        #expect(GsecSavedMessagesRecord.winner(a, c) == c)
        #expect(GsecSavedMessagesRecord.winner(c, a) == c)
    }

    @Test func resolution() {
        let older = GsecSavedMessagesRecord(roomID: "!old:x", createdTimestamp: 100)
        let newer = GsecSavedMessagesRecord(roomID: "!new:x", createdTimestamp: 200)
        #expect(GsecSavedMessagesResolution.resolve(server: nil, createdHere: nil) == .create)
        #expect(GsecSavedMessagesResolution.resolve(server: older, createdHere: nil) == .use(older))
        #expect(GsecSavedMessagesResolution.resolve(server: nil, createdHere: newer) == .useAndWrite(newer))
        #expect(GsecSavedMessagesResolution.resolve(server: older, createdHere: older) == .use(older))
        // Device B (created the newer room) sees A's older one: adopts it, writes nothing.
        #expect(GsecSavedMessagesResolution.resolve(server: older, createdHere: newer) == .use(older))
        // Device A (created the older room) sees B's newer one overwrite: writes its own back.
        #expect(GsecSavedMessagesResolution.resolve(server: newer, createdHere: older) == .useAndWrite(older))
    }

    @Test func bothDevicesConverge() {
        // Simulates the race: both create, writes interleave in any order — both end on the same room.
        let a = GsecSavedMessagesRecord(roomID: "!a:x", createdTimestamp: 100)
        let b = GsecSavedMessagesRecord(roomID: "!b:x", createdTimestamp: 150)
        for firstWriter in [a, b] {
            var server: GsecSavedMessagesRecord? = firstWriter
            for _ in 0..<3 {
                for local in [a, b] {
                    let resolution = GsecSavedMessagesResolution.resolve(server: server, createdHere: local)
                    if case .useAndWrite(let record) = resolution { server = record }
                }
            }
            #expect(server == a)
        }
    }
}

@Suite struct SavedContentTests {
    let source = GsecSavedMessageSource(roomID: "!r:x", roomName: "Team", eventID: "$e", senderID: "@anna:x",
                                        senderName: "Anna", date: Date(timeIntervalSince1970: 1_764_331_200))

    @Test func quoteHasReadableFallbackBody() throws {
        let content = GsecSavedMessageContent.quote(text: "Hello <b>\n\nsecond", source: source,
                                                    locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)
        #expect(content["msgtype"] as? String == "m.text")
        let body = try #require(content["body"] as? String)
        #expect(body.hasPrefix("> Hello <b>\n>\n> second\n\n— Anna · Team · "))
        let html = try #require(content["formatted_body"] as? String)
        #expect(html.hasPrefix("<blockquote>Hello &lt;b&gt;<br><br>second</blockquote><p>— Anna · Team · "))
        #expect(content["format"] as? String == "org.matrix.custom.html")
        let meta = try #require(content[GsecSavedMessageContent.sourceKey] as? [String: Any])
        #expect(meta["room_id"] as? String == "!r:x")
        #expect(meta["event_id"] as? String == "$e")
        #expect(meta["origin_server_ts"] as? UInt64 == 1_764_331_200_000)
        // serialises
        #expect(GsecSavedMessageContent.json(content).contains(#""msgtype":"m.text""#))
    }

    @Test func mediaAttributionIsANotice() throws {
        let content = GsecSavedMessageContent.mediaAttribution(source: source)
        #expect(content["msgtype"] as? String == "m.notice")
        #expect((content["body"] as? String)?.hasPrefix("↑ Anna · Team · ") == true)
    }

    @Test func senderIDWhenNoName() {
        var anonymous = source
        anonymous.senderName = ""
        #expect(anonymous.attribution().hasPrefix("@anna:x · Team"))
    }
}

@Suite struct NoForwardTests {
    @Test func codec() {
        #expect(GsecNoForwardContent.isEnabled(json: #"{"enabled":true}"#))
        #expect(GsecNoForwardContent.isEnabled(json: #"{"enabled":1}"#))
        #expect(!GsecNoForwardContent.isEnabled(json: #"{"enabled":false}"#))
        #expect(!GsecNoForwardContent.isEnabled(json: "{}"))
        #expect(!GsecNoForwardContent.isEnabled(json: nil))
        #expect(!GsecNoForwardContent.isEnabled(json: "garbage"))
        for enabled in [true, false] {
            #expect(GsecNoForwardContent.isEnabled(json: GsecNoForwardContent.json(enabled: enabled)) == enabled)
        }
        #expect(GsecNoForwardContent.timelineText(contentJSON: #"{"enabled":true}"#, senderName: "Anna").contains("Anna"))
        #expect(GsecNoForwardContent.timelineText(contentJSON: #"{"enabled":true}"#, senderName: "A")
            != GsecNoForwardContent.timelineText(contentJSON: #"{"enabled":false}"#, senderName: "A"))
    }

    @Test func policy() {
        for action in GsecRestrictedAction.allCases {
            #expect(!GsecNoForwardPolicy.isAllowed(action, noForward: true))
            #expect(GsecNoForwardPolicy.isAllowed(action, noForward: false))
        }
    }

    @Test func storeOrderingAndPersistence() {
        let suite = "gsec.organize.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = GsecNoForwardStore(defaults: defaults)
        #expect(!store.isEnabled("!r:x"))
        store.apply(roomID: "!r:x", enabled: true, timestamp: 200)
        #expect(store.isEnabled("!r:x"))
        store.apply(roomID: "!r:x", enabled: false, timestamp: 100) // older timeline event: ignored
        #expect(store.isEnabled("!r:x"))
        store.apply(roomID: "!r:x", enabled: false, timestamp: 0) // current state read: wins
        #expect(!store.isEnabled("!r:x"))
        store.apply(roomID: "!r:x", enabled: true, timestamp: 150) // still older than the newest event seen
        #expect(!store.isEnabled("!r:x"))
        store.apply(roomID: "!r:x", enabled: true, timestamp: 300)
        #expect(GsecNoForwardStore(defaults: defaults).isEnabled("!r:x"))
    }

    /// SDK state listeners call `apply` on their own threads: observers must still be notified on the main thread.
    @MainActor @Test func backgroundApplyNotifiesOnMain() async throws {
        let store = GsecNoForwardStore(defaults: UserDefaults(suiteName: "gsec.organize.tests.\(UUID().uuidString)")!)
        let model = GsecNoForwardSettingModel(roomID: "!r:x", canEdit: false, store: store)
        await Task.detached { store.apply(roomID: "!r:x", enabled: true, timestamp: 5) }.value
        for _ in 0..<100 where !model.isEnabled { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.isEnabled)
    }

    @MainActor @Test func settingModel() async throws {
        let store = GsecNoForwardStore(defaults: UserDefaults(suiteName: "gsec.organize.tests.\(UUID().uuidString)")!)
        let model = GsecNoForwardSettingModel(roomID: "!r:x", canEdit: false, store: store)
        var sent: [Bool] = []
        model.send = { sent.append($0); return sent.count == 1 }
        model.setEnabled(true) // not an admin
        #expect(sent.isEmpty)
        model.canEdit = true
        model.setEnabled(true)
        for _ in 0..<100 where model.isSending { try await Task.sleep(for: .milliseconds(10)) }
        #expect(sent == [true])
        #expect(store.isEnabled("!r:x"))
        model.setEnabled(false) // fails → reverted
        for _ in 0..<100 where model.isSending { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.isEnabled)
        #expect(model.errorMessage != nil)
    }
}

@MainActor @Suite struct SavedModelTests {
    @Test func opensExistingRoom() {
        var opened: [String] = []
        let model = GsecSavedMessagesModel(row: GsecSavedRowState(roomID: "!s:x"))
        model.resolveRoom = { _ in Issue.record("must not create"); return nil }
        model.openRoom = { opened.append($0) }
        model.open()
        #expect(opened == ["!s:x"])
    }

    @Test func createsOnFirstTap() async throws {
        var opened: [String] = []
        var creates: [Bool] = []
        let model = GsecSavedMessagesModel()
        model.resolveRoom = { creates.append($0); return "!new:x" }
        model.openRoom = { opened.append($0) }
        #expect(!model.row.exists)
        #expect(model.row.subtitle == GsecOrganizeL10n.tr("org_saved_create_hint"))
        model.open()
        for _ in 0..<100 where opened.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(creates == [true])
        #expect(opened == ["!new:x"])
        #expect(model.roomID == "!new:x")
    }

    @Test func rowTexts() {
        let now = Date(timeIntervalSince1970: 1_764_331_200)
        let row = GsecSavedRowState(roomID: "!s:x", lastMessage: nil, lastMessageDate: now)
        #expect(row.subtitle == GsecOrganizeL10n.tr("org_saved_empty_hint"))
        #expect(row.timeText(now: now) != nil)
        #expect(GsecSavedRowState(roomID: "!s:x", lastMessage: "hi").subtitle == "hi")
    }
}
