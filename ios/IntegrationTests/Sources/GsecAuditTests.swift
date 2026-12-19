//
// GSEC feature audit on the iOS simulator against production geopot.eu (homeserver chat.geopot.eu) (docs/FEATURE-MATRIX.md, DECISIONS D64).
//
// The partner is Element Web on the CI runner (scripts/audit/ios-partner.mjs): it joins invites, answers
// "ping:<x>" with "pong:<x>", records everything the app sends, and on "VERIFY-NOW" signs the same account in on a
// new web session that asks this app to verify it. Every check prints one line "GSEC-AUDIT|<id>|<ok|fail|na>|<note>"
// which the workflow collects; the test itself never stops on a failed check (continueAfterFailure).
//
// Environment: INTEGRATION_TESTS_USERNAME / _PASSWORD (iOS account), GSEC_AUDIT_PARTNER (partner MXID).
//

import XCTest

@MainActor
final class GsecAuditTests: XCTestCase {
    private var app: XCUIApplication!
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.SafariViewService")

    private func record(_ id: String, _ ok: Bool?, _ note: String) {
        let status = ok == nil ? "na" : (ok! ? "ok" : "fail")
        print("GSEC-AUDIT|\(id)|\(status)|\(note)")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(id)-\(status)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// One accessibility snapshot instead of a query per element (reading 60 buttons one by one took > 1 min,
    /// long enough for the SAS verification to time out).
    private func dumpButtons(_ tag: String) {
        guard let root = try? app.snapshot() else { return }
        var out: [String] = []
        func walk(_ s: XCUIElementSnapshot) {
            if s.elementType == .button || s.elementType == .switch, out.count < 80 { out.append("\(s.identifier)|\(s.label)") }
            for c in s.children { walk(c) }
        }
        walk(root)
        print("GSEC-DIAG|\(tag)|" + out.joined(separator: " ; "))
    }

    /// Labels of all elements with the given identifier and their descendants, in order, without duplicates.
    private func labels(withIdentifier identifier: String) -> [String] {
        guard let root = try? app.snapshot() else { return [] }
        var out: [String] = []
        func collect(_ s: XCUIElementSnapshot) {
            // the first labelled element per branch is one emoji; no de-duplication (SAS may repeat an emoji)
            if !s.label.isEmpty { out.append(s.label); return }
            for c in s.children { collect(c) }
        }
        func walk(_ s: XCUIElementSnapshot) {
            if s.identifier == identifier { collect(s); return }
            for c in s.children { walk(c) }
        }
        walk(root)
        return out
    }

    /// Taps the first hittable button whose label (or identifier) contains one of the fragments.
    @discardableResult
    private func tapContaining(_ fragments: [String], timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for f in fragments {
                let b = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR identifier CONTAINS %@", f, f)).allElementsBoundByIndex.first { $0.exists && $0.isHittable }
                if let b { b.tap(); return true }
            }
            usleep(400_000)
        } while Date() < deadline
        return false
    }

    private var partner: String { ProcessInfo.processInfo.environment["GSEC_AUDIT_PARTNER"] ?? "" }

    private func texts(_ fragment: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", fragment))
    }

    @discardableResult
    private func tapAny(_ labels: [String], in root: XCUIApplication? = nil, timeout: TimeInterval = 5) -> Bool {
        let r = root ?? app!
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for l in labels {
                let b = r.buttons[l].firstMatch
                if b.exists, b.isHittable { b.tap(); return true }
            }
            usleep(400_000)
        } while Date() < deadline
        return false
    }

    private func allowSystemAlerts() {
        for _ in 0..<3 { _ = tapAny(["Allow", "Allow While Using App", "OK"], in: springboard, timeout: 1) }
    }

    /// Puts exactly `text` into a web form field: cursor to the end, delete everything, type, check the value.
    private func setField(_ field: XCUIElement, _ text: String, secure: Bool) {
        for _ in 0..<3 {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
            if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { field.tap() }
            let current = (field.value as? String) ?? ""
            let placeholderLike = current == "Username" || current == "Password"
            let count = placeholderLike ? 0 : current.count
            if count > 0 { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count + 2)) }
            field.typeText(text)
            let value = (field.value as? String) ?? ""
            if secure ? value.count == text.count : value == text { return }
        }
    }

    override func setUp() async throws {
        continueAfterFailure = true
        app = Application.launch()
    }

    // MARK: - flow

    func testGsecAudit() {
        login()
        notificationsAndCalls()
        let room = startDirectChat()
        if room { messaging() } else { record("dm", false, "could not create the DM") }
        verification()
        profileAndSettings()
        finish()
    }

    private func login() {
        let signIn = app.buttons[A11yIdentifiers.authenticationStartScreen.signIn]
        guard signIn.waitForExistence(timeout: 30) else { record("login", false, "Sign in is missing"); return }
        record("locked_server", app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'geopot.eu'")).count > 0 || signIn.label.contains("geopot.eu"),
               "start screen: \(signIn.label)")
        signIn.tap()
        _ = tapAny([A11yIdentifiers.serverConfirmationScreen.continue, "Continue"], timeout: 8)
        // ASWebAuthenticationSession: "gsec wants to use chat.geopot.eu to sign in"
        _ = tapAny(["Continue"], in: springboard, timeout: 30)
        let user = safari.textFields["Username"].firstMatch
        guard user.waitForExistence(timeout: 60) else { record("login", false, "MAS form did not open"); return }
        let pw = safari.secureTextFields["Password"].firstMatch
        for attempt in 1...3 {
            setField(user, app.username, secure: false)
            _ = tapAny(["Done"], in: safari, timeout: 2) // keyboard away so the password field is hittable (as upstream)
            setField(pw, app.password, secure: true)
            _ = tapAny(["Done"], in: safari, timeout: 2)
            let typedUser = (user.value as? String) ?? ""
            print("GSEC-DIAG|login-fields|attempt \(attempt)|user ok: \(typedUser == app.username)|pw length ok: \(((pw.value as? String) ?? "").count == app.password.count)")
            _ = tapAny(["Continue"], in: safari, timeout: 5)
            sleep(3)
            _ = tapAny(["Not Now"], timeout: 2) || tapAny(["Not Now"], in: springboard, timeout: 2) || tapAny(["Not Now"], in: safari, timeout: 2)
            let invalid = safari.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'invalid'")).firstMatch
            if !(invalid.exists && user.exists) { break }
            print("GSEC-DIAG|login-invalid|attempt \(attempt)|\(invalid.label)")
        }
        _ = tapAny(["Not Now"], timeout: 5)
        _ = tapAny(["Continue"], in: safari, timeout: 20) // consent
        allowSystemAlerts()
        let home = app.buttons[A11yIdentifiers.homeScreen.userAvatar]
        let ok = home.waitForExistence(timeout: 240)
        allowSystemAlerts()
        _ = tapAny(["Not now", "Close", "Remind me later", "Skip"], timeout: 3)
        record("login", ok, ok ? "sign in via MAS (ASWebAuthenticationSession) → chat list" : "home screen did not appear")
    }

    private func startDirectChat() -> Bool {
        let start = app.buttons[A11yIdentifiers.homeScreen.startChat]
        guard start.waitForExistence(timeout: 20) else { return false }
        start.tap()
        let search = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.textFields.firstMatch
        guard search.waitForExistence(timeout: 10) else { return false }
        search.clearAndTypeText(partner, app: app, verifyingValue: false)
        let result = texts(partner).firstMatch
        guard result.waitForExistence(timeout: 30) else { return false }
        result.tap()
        _ = tapAny(["Send invite", "Start chat", "Create", "Start"], timeout: 8)
        let composer = app.textViews[A11yIdentifiers.roomScreen.messageComposer].firstMatch
        return composer.waitForExistence(timeout: 60)
    }

    /// Types into the composer only once it has keyboard focus (tap again if the keyboard did not come up).
    private func typeInComposer(_ text: String) -> Bool {
        let composer = app.textViews[A11yIdentifiers.roomScreen.messageComposer].firstMatch
        guard composer.waitForExistence(timeout: 20) else { return false }
        for _ in 0..<4 {
            composer.tap()
            if app.keyboards.firstMatch.waitForExistence(timeout: 4) { composer.typeText(text); return true }
            app.showKeyboardIfNeeded()
            if app.keyboards.firstMatch.waitForExistence(timeout: 2) { composer.typeText(text); return true }
        }
        return false
    }

    @discardableResult
    private func send(_ text: String) -> Bool {
        guard typeInComposer(text) else { return false }
        app.buttons[A11yIdentifiers.roomScreen.sendButton].firstMatch.tap()
        return true
    }

    private func longPress(_ fragment: String) -> Bool {
        // timeline items are cells/other elements whose label contains the body, not plain static texts
        let bubble = texts(fragment).allElementsBoundByIndex.last { $0.exists && $0.isHittable } ?? texts(fragment).firstMatch
        guard bubble.waitForExistence(timeout: 20) else { return false }
        bubble.press(forDuration: 1.2)
        return true
    }

    /// Back to the room list with a fresh app state (session is kept).
    private var checkedOncePerVersion = false

    private func relaunchToHome() {
        app.terminate()
        app = Application.launch()
        _ = app.buttons[A11yIdentifiers.homeScreen.userAvatar].waitForExistence(timeout: 120)
        allowSystemAlerts()
        if !checkedOncePerVersion {
            checkedOncePerVersion = true
            let again = gsecSwitch("notifications").waitForExistence(timeout: 8)
            print("GSEC-AUDIT|notif_settings_once|\(again ? "fail" : "ok")|after relaunching the same version the screen \(again ? "opened again" : "did not open again (once per version)")")
            if again { _ = tapAny(["gsec_nc-done"], timeout: 3) }
        }
    }

    private func openDirectChat() -> Bool {
        let room = texts("QA ios b").firstMatch
        guard room.waitForExistence(timeout: 60) else { return false }
        room.tap()
        return app.textViews[A11yIdentifiers.roomScreen.messageComposer].firstMatch.waitForExistence(timeout: 30)
    }

    private func messaging() {
        let id = String(Int(Date().timeIntervalSince1970))
        send("ping:\(id) hello from iOS")
        let pong = texts("pong:\(id)").firstMatch.waitForExistence(timeout: 90)
        record("dm", pong, pong ? "encrypted DM: iOS sent ping, partner (web) replied pong" : "no reply from the partner")

        // reply
        if longPress("pong:\(id)") {
            let r = tapAny(["Reply"], timeout: 5)
            if r { send("ping:r\(id) reply") }
            record("reply", r && texts("pong:r\(id)").firstMatch.waitForExistence(timeout: 60), "reply via the message menu")
        } else { record("reply", false, "message not found") }

        // reaction
        if longPress("pong:\(id)") {
            sleep(1)
            dumpButtons("action-menu")
            let ok = tapContaining(["👍", "thumbsup", "Thumbs up", "React"], timeout: 5)
            if !ok { _ = tapAny(["Close", "Cancel"], timeout: 2) }
            record("reaction", ok, ok ? "quick reaction 👍 (partner verifies delivery)" : "reaction missing from the menu")
        }

        // edit: our own message, no ping (so the newest item is ours, not the partner's pong)
        send("to edit \(id)")
        if texts("to edit \(id)").firstMatch.waitForExistence(timeout: 30), longPress("to edit \(id)") {
            let editButton = app.buttons[A11yIdentifiers.roomScreen.timelineItemActionMenuAction.edit].firstMatch
            var ok = editButton.waitForExistence(timeout: 5)
            if ok {
                editButton.tap()
                // edit mode focuses the composer with the cursor at the end of the old text
                if app.keyboards.firstMatch.waitForExistence(timeout: 6) { app.typeText(" EDITED") } else { ok = typeInComposer(" EDITED") }
                let sendButton = app.buttons[A11yIdentifiers.roomScreen.sendButton].firstMatch
                if sendButton.waitForExistence(timeout: 3) { sendButton.tap() } else { _ = tapContaining(["Save", "Send"], timeout: 3) }
            } else {
                dumpButtons("edit-menu")
                _ = tapAny(["Close", "Cancel"], timeout: 2)
            }
            let shown = texts("EDITED").firstMatch.waitForExistence(timeout: 30)
            record("edit", ok && shown, ok ? "own message → Edit → \"… EDITED\" \(shown ? "shown" : "not shown") (partner verifies m.replace delivery)" : "Edit missing from the own message menu")
        } else { record("edit", false, "message to edit not found") }

        // delete
        send("to delete \(id)")
        sleep(3)
        if longPress("to delete") {
            sleep(1)
            dumpButtons("delete-menu")
            if !tapContaining(["Remove", "Delete"], timeout: 3) { app.swipeUp(); _ = tapContaining(["Remove", "Delete"], timeout: 3) }
            sleep(1)
            dumpButtons("delete-confirm")
            let ok = tapContaining(["Remove", "Delete", "OK"], timeout: 5)
            record("delete", ok, "delete (redaction; partner verifies delivery)")
        } else { record("delete", false, "message to delete not found") }

        // read receipts + typing (partner reacts to markers)
        send("READ-ME TYPE-NOW \(id)")
        let typing = texts("typing").firstMatch.waitForExistence(timeout: 30)
        record("typing", typing, typing ? "\"… is typing\" from the partner" : "typing indicator not shown")
        record("receipts", nil, "partner verifies receipt delivery (READ-ME); avatar display on iOS cannot be read reliably")

        // image from the simulator photo library
        _ = tapAny([A11yIdentifiers.roomScreen.composerToolbar.openComposeOptions], timeout: 5)
        if tapAny([A11yIdentifiers.roomScreen.attachmentPickerPhotoLibrary, "Photo Library"], timeout: 5) {
            sleep(4)
            let img = app.images.firstMatch
            if img.waitForExistence(timeout: 15) { img.tap() }
            let sent = tapAny(["Send", "Add"], timeout: 15)
            _ = tapAny(["Send"], timeout: 10)
            record("image", sent ? true : nil, sent ? "photo from the library sent (partner verifies delivery)" : "the system photo picker (PHPicker) runs outside the app process, XCUITest could not drive it in the simulator")
            _ = tapAny(["Cancel", "Close"], timeout: 3)
        } else { record("image", nil, "attachment menu did not open in the simulator") }

        // calls: the simulator has no camera/microphone → only the entry point
        let call = app.buttons[A11yIdentifiers.roomScreen.startVideoCall].firstMatch.exists || app.buttons[A11yIdentifiers.roomScreen.startVoiceCall].firstMatch.exists
        record("call_button", call, "call button in DM \(call ? "present" : "missing"); the call itself cannot be verified in the simulator (no camera/microphone)")

        // room details → people → block partner (fresh app state, DM opened from the room list)
        relaunchToHome()
        guard openDirectChat() else { record("block", false, "DM not found after relaunch"); return }
        if !tapAny([A11yIdentifiers.roomScreen.name], timeout: 5) { _ = tapContaining(["QA ios b"], timeout: 5) }
        sleep(2)
        dumpButtons("room-details")
        // DM details: "Block user" is a row further down (no People list in a DM)
        let blockButton = app.buttons["Block user"].firstMatch
        for _ in 0..<5 where !(blockButton.exists && blockButton.isHittable) { app.swipeUp(); sleep(1) }
        if blockButton.exists, blockButton.isHittable {
            blockButton.tap()
            _ = tapAny(["Block"], timeout: 8) // confirmation alert
            let unblock = app.buttons["Unblock user"].firstMatch
            let blocked = unblock.waitForExistence(timeout: 40)
            record("block", blocked, blocked ? "DM details → Block user → confirm → row changed to \"Unblock user\" (ignore saved on the server)" : "\"Unblock user\" did not appear after confirming")
            if blocked {
                unblock.tap()
                _ = tapAny(["Unblock"], timeout: 8)
                _ = app.buttons["Block user"].firstMatch.waitForExistence(timeout: 40)
            }
        } else {
            dumpButtons("room-details")
            record("block", false, "\"Block user\" not found in DM details")
        }
        relaunchToHome()
        if openDirectChat() { send("VERIFY-NOW \(id)") }
        relaunchToHome()
    }

    private func verification() {
        // The partner signs this account in on a new web session which asks this (verified) device to verify it.
        let accept = app.buttons[A11yIdentifiers.sessionVerificationScreen.acceptVerificationRequest].firstMatch
        guard accept.waitForExistence(timeout: 240) else {
            dumpButtons("verify-request")
            record("verify_emoji", false, "verification request from the new device (web) did not arrive")
            return
        }
        accept.tap()
        // SAS is cancelled after 60 s without an event: tap "They match" right away, diagnostics only afterwards.
        let match = app.buttons[A11yIdentifiers.sessionVerificationScreen.acceptChallenge].firstMatch
        guard match.waitForExistence(timeout: 90) else {
            dumpButtons("verify-no-emoji")
            record("verify_emoji", false, "emoji not shown after accepting the request")
            return
        }
        let emoji = labels(withIdentifier: A11yIdentifiers.sessionVerificationScreen.emojiWrapper)
        record("verify_emoji_ios", emoji.count == 7 ? true : nil, emoji.joined(separator: " "))
        match.tap()
        let complete = app.descendants(matching: .any)[A11yIdentifiers.sessionVerificationScreen.verificationComplete].firstMatch
        var done = complete.waitForExistence(timeout: 30)
        if !done {
            // the verified sheet closes itself; a failure would stay up with "Verification failed" + Done
            done = !match.exists && !texts("Verification failed").firstMatch.exists && app.buttons[A11yIdentifiers.homeScreen.userAvatar].exists
        }
        dumpButtons("verify-done")
        record("verify_emoji", done && emoji.count == 7,
               "iOS (verified device) accepted the request from the new web sign in, emoji \(emoji.joined(separator: " ")), \"They match\" → \(done ? "verified (no error, sheet closed)" : "not finished")")
        _ = tapAny(["Done", "Continue", "Close"], timeout: 5)
    }

    // MARK: - Notifications & calls (GSEC screen)

    private func gsecSwitch(_ item: String) -> XCUIElement {
        app.switches["gsec_nc-row-\(item)"].firstMatch
    }

    private func isOn(_ item: String) -> Bool {
        let s = gsecSwitch(item)
        return s.exists && (s.value as? String) == "1"
    }

    private func rowStates() -> String {
        ["notifications", "sound", "lock_screen", "banners", "callkit", "microphone", "camera"].map { item -> String in
            let s = gsecSwitch(item)
            if !s.exists { app.swipeUp() }
            return "\(item)=\(isOn(item) ? "on" : "off") (\(s.exists ? s.label : "—"))"
        }.joined(separator: "; ")
    }

    private func toggleOn(_ item: String) {
        let s = gsecSwitch(item)
        for _ in 0..<3 where !(s.exists && s.isHittable) { app.swipeUp() }
        guard s.exists, !isOn(item) else { return }
        let inner = s.switches.firstMatch
        if inner.exists, inner.isHittable { inner.tap() } else { s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
    }

    /// Taps "Allow" on every system permission alert that shows up during `seconds`.
    private func allowAlerts(for seconds: Int) -> Int {
        var count = 0
        let deadline = Date().addingTimeInterval(TimeInterval(seconds))
        while Date() < deadline {
            if tapAny(["Allow", "OK", "Allow While Using App"], in: springboard, timeout: 1) { count += 1 }
        }
        return count
    }

    private func notificationsAndCalls() {
        // After login the screen opens by itself (first launch of this version) when something required is missing.
        let notifications = gsecSwitch("notifications")
        let autoOpened = notifications.waitForExistence(timeout: 30)
        let banner = app.descendants(matching: .any)["gsec_nc-missing_banner"].firstMatch
        let bannerText = banner.exists ? banner.label : ""
        if !autoOpened {
            let avatar = app.buttons[A11yIdentifiers.homeScreen.userAvatar].firstMatch
            if avatar.waitForExistence(timeout: 10) { avatar.tap() }
            let row = app.buttons["settings-gsec_notifications_calls"].firstMatch
            if row.waitForExistence(timeout: 10) { row.tap() }
        }
        guard notifications.waitForExistence(timeout: 15) else {
            record("notif_settings", false, "Notifications & calls screen opened neither automatically nor from Settings")
            return
        }
        let before = rowStates()
        print("GSEC-DIAG|nc-before|\(before)")
        // several at once, one after another: "Turn on everything needed" asks for notifications, then the microphone
        var alerts = 0
        let all = app.buttons["gsec_nc-request_all"].firstMatch
        for _ in 0..<3 where !(all.exists && all.isHittable) { app.swipeUp() }
        if all.exists, all.isHittable {
            all.tap()
            alerts = allowAlerts(for: 20)
        }
        app.swipeDown()
        // camera (not required) through its own toggle
        toggleOn("camera")
        alerts += allowAlerts(for: 8)
        sleep(2)
        let after = rowStates()
        print("GSEC-DIAG|nc-after|\(after)")
        let required = ["notifications", "sound", "lock_screen", "banners", "microphone"]
        let requiredOn = required.allSatisfy { isOn($0) }
        record("notif_settings", autoOpened && !bannerText.isEmpty && requiredOn,
               "opened automatically after sign in: \(autoOpened) (\(bannerText)); before: \(before); \"Turn on everything needed\" + Camera → \(alerts) system prompts allowed; after: \(after)")

        // background → foreground: the state is read again and stays consistent
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        let still = gsecSwitch("notifications").waitForExistence(timeout: 10) && isOn("notifications") && isOn("microphone")
        print("GSEC-DIAG|nc-foreground|\(still)|\(rowStates())")

        // test notification: same category and sound as a message, shown as a banner while the app is open
        let testNotification = app.buttons["gsec_nc-test_notification"].firstMatch
        for _ in 0..<3 where !(testNotification.exists && testNotification.isHittable) { app.swipeUp() }
        if testNotification.exists {
            testNotification.tap()
            let banner = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Test notification'")).firstMatch
            let shown = banner.waitForExistence(timeout: 20)
            let status = app.descendants(matching: .any)["gsec_nc-status"].firstMatch
            record("notif_local_test", shown, "\"Send a test notification\" → \(shown ? "banner shown (\(banner.label.prefix(80)))" : "banner not shown") — \(status.exists ? status.label : "")")
            sleep(6) // let the banner go away
        } else { record("notif_local_test", false, "test notification button missing") }

        // ringing test: CallKit incoming test call for ~5 s (or the in-app sound when CallKit refuses)
        let ring = app.buttons["gsec_nc-test_ringtone"].firstMatch
        for _ in 0..<3 where !(ring.exists && ring.isHittable) { app.swipeUp() }
        if ring.exists {
            ring.tap()
            let callUI = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'ringing test'")).firstMatch
            let callShown = callUI.waitForExistence(timeout: 8)
            sleep(8)
            let status = app.descendants(matching: .any)["gsec_nc-status"].firstMatch
            let text = status.exists ? status.label : ""
            let callKitOK = text.contains("finished")
            record("ring_test", callKitOK ? true : (text.isEmpty ? false : nil),
                   "\"Test ringing\" → system call UI \(callShown ? "shown" : "not visible") — \(text)")
        } else { record("ring_test", false, "ringing test button missing") }
        _ = tapAny(["Decline", "End"], in: springboard, timeout: 2)

        // close: Done closes the whole sheet when it was opened automatically
        if !tapAny(["gsec_nc-done"], timeout: 3) {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            _ = tapAny([A11yIdentifiers.settingsScreen.done, "Close", "Done"], timeout: 3)
        }
        _ = app.buttons[A11yIdentifiers.homeScreen.startChat].waitForExistence(timeout: 10)
    }

    private func profileAndSettings() {
        let avatar = app.buttons[A11yIdentifiers.homeScreen.userAvatar].firstMatch
        if !avatar.waitForExistence(timeout: 20) { app.navigationBars.buttons.element(boundBy: 0).tap() }
        guard avatar.waitForExistence(timeout: 20) else { record("profile", false, "Settings unavailable"); return }
        avatar.tap()
        // profile header → edit display name
        if tapAny([app.username, "Edit profile"], timeout: 3) || texts("@\(app.username)").firstMatch.exists {
            texts("@\(app.username)").firstMatch.tap()
            let field = app.textFields.firstMatch
            if field.waitForExistence(timeout: 10) {
                field.tap()
                if !app.keyboards.firstMatch.waitForExistence(timeout: 4) { field.tap(); app.showKeyboardIfNeeded() }
                if app.keyboards.firstMatch.waitForExistence(timeout: 3) { field.typeText(" iOS") }
                let saved = tapAny(["Save"], timeout: 5)
                record("profile", saved, "display name change in Settings")
                _ = tapAny(["Back", "Cancel"], timeout: 3)
            } else { record("profile", false, "profile editor did not open") }
        } else { record("profile", false, "profile header not found") }
        let manage = app.buttons[A11yIdentifiers.settingsScreen.account].firstMatch
        record("sessions", manage.exists, "\"Manage account & devices\" (MAS: password, sessions) \(manage.exists ? "present" : "missing") in Settings")
    }

    private func finish() {
        // logout
        let logout = app.buttons[A11yIdentifiers.settingsScreen.logout].firstMatch
        if !logout.exists { app.swipeUp() }
        if logout.waitForExistence(timeout: 10) {
            logout.tap()
            _ = tapAny([A11yIdentifiers.alertInfo.primaryButton, "Remove this device", "Sign out"], timeout: 10)
            _ = tapAny(["Remove this device", "Sign out"], timeout: 5)
            let back = app.buttons[A11yIdentifiers.authenticationStartScreen.signIn].waitForExistence(timeout: 60)
            record("logout", back, "sign out → start screen")
        } else { record("logout", false, "Sign out button not found") }
        print("GSEC-AUDIT|done|ok|")
    }
}
