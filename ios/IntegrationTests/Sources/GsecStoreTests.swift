//
// GSEC (D87): App Store material and review checks on the iOS simulator against production geopot.eu.
//
//   testStoreScreenshots  signs in an account whose chats were prepared from Element Web (fictional people),
//                         confirms the identity with the recovery key (GSEC_RECOVERY_KEY) so the encrypted history
//                         is readable, and saves full-screen PNGs (native resolution, status bar overridden by the
//                         workflow) to GSEC_SHOT_DIR: 1-chats, 2-group, 3-chat, 4-room-details.
//   testStoreReview       with the CI partner (scripts/audit/ios-partner.mjs): Report content on a partner message,
//                         Report room on a group the partner creates, and Settings → Manage account → Delete account.
//   testRegistrationScreen  (D88) signed out: "Create account" opens the MAS registration page without an invite
//                         code field, with hCaptcha and the mandatory "18+ and Terms" checkbox.
//   testMasBranding       (D89) the MAS pages (registration, sign-in, account management) show the gsec brand:
//                         title "gsec – …", the gsec logo text, no "matrix-authentication-service" / "Element".
//   testReviewAccount     (D90) Release build: the review account signs in (the system sign-in prompt names "gsec"),
//                         recovery key, the encrypted DM and group are readable, a chat by typing "review-partner",
//                         then signs out again (no device left on the review account).
//   testExactNameSearch   (D88) the user directory is off: a part of a name finds nobody, the short account name
//                         (GSEC_EXACT_TARGET, e.g. qa-d88b) and the full @name:geopot.eu find the person
//                         (GSEC_EXACT_TARGET_NAME); a DM invite is sent to them.
//
// Every check prints "GSEC-STORE|<id>|<ok|fail|na>|<note>". Test accounts only (qa-*), never real users.
//

import XCTest

@MainActor
final class GsecStoreTests: XCTestCase {
    private var app: XCUIApplication!
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.SafariViewService")
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() async throws {
        continueAfterFailure = true
        app = Application.launch()
    }

    // MARK: - helpers

    private func record(_ id: String, _ ok: Bool?, _ note: String) {
        let status = ok == nil ? "na" : (ok! ? "ok" : "fail")
        print("GSEC-STORE|\(id)|\(status)|\(note)")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "\(id)-\(status)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func diag(_ tag: String) {
        guard let root = try? app.snapshot() else { return }
        var out: [String] = []
        func walk(_ s: XCUIElementSnapshot) {
            if [.button, .staticText, .link, .textField, .secureTextField].contains(s.elementType), out.count < 90, !(s.label.isEmpty && s.identifier.isEmpty) {
                out.append("\(s.identifier)|\(s.label.prefix(60))")
            }
            for c in s.children { walk(c) }
        }
        walk(root)
        print("GSEC-DIAG|\(tag)|" + out.joined(separator: " ; "))
    }

    private func texts(_ fragment: String, in root: XCUIApplication? = nil) -> XCUIElementQuery {
        (root ?? app!).descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", fragment))
    }

    @discardableResult
    private func tapAny(_ labels: [String], in root: XCUIApplication? = nil, timeout: TimeInterval = 5) -> Bool {
        let r = root ?? app!
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for l in labels {
                for q in [r.buttons[l].firstMatch, r.links[l].firstMatch, r.staticTexts[l].firstMatch] where q.exists && q.isHittable {
                    q.tap(); return true
                }
            }
            usleep(400_000)
        } while Date() < deadline
        return false
    }

    @discardableResult
    private func tapContaining(_ fragments: [String], in root: XCUIApplication? = nil, timeout: TimeInterval = 5) -> Bool {
        let r = root ?? app!
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for f in fragments {
                let p = NSPredicate(format: "label CONTAINS[c] %@ OR identifier CONTAINS %@", f, f)
                for q in [r.buttons, r.links, r.staticTexts] {
                    if let b = q.matching(p).allElementsBoundByIndex.first(where: { $0.exists && $0.isHittable }) { b.tap(); return true }
                }
            }
            usleep(400_000)
        } while Date() < deadline
        return false
    }

    private func allowSystemAlerts() {
        for _ in 0..<3 { _ = tapAny(["Allow", "Allow While Using App", "OK"], in: springboard, timeout: 1) }
    }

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

    private func saveShot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let att = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        att.name = name
        att.lifetime = .keepAlways
        add(att)
        if let dir = env["GSEC_SHOT_DIR"], !dir.isEmpty {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? png.write(to: url)
            print("GSEC-STORE|shot_\(name)|ok|\(url.path)")
        }
    }

    // MARK: - sign-in

    private func login() -> Bool {
        let signIn = app.buttons[A11yIdentifiers.authenticationStartScreen.signIn]
        guard signIn.waitForExistence(timeout: 30) else { record("login", false, "Sign in is missing"); return false }
        signIn.tap()
        _ = tapAny([A11yIdentifiers.serverConfirmationScreen.continue, "Continue"], timeout: 8)
        _ = tapAny(["Continue"], in: springboard, timeout: 30)
        let user = safari.textFields["Username"].firstMatch
        guard user.waitForExistence(timeout: 60) else { record("login", false, "MAS form did not open"); return false }
        let pw = safari.secureTextFields["Password"].firstMatch
        for _ in 1...3 {
            setField(user, app.username, secure: false)
            _ = tapAny(["Done"], in: safari, timeout: 2)
            setField(pw, app.password, secure: true)
            _ = tapAny(["Done"], in: safari, timeout: 2)
            _ = tapAny(["Continue"], in: safari, timeout: 5)
            sleep(3)
            _ = tapAny(["Not Now"], timeout: 2) || tapAny(["Not Now"], in: springboard, timeout: 2) || tapAny(["Not Now"], in: safari, timeout: 2)
            let invalid = safari.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'invalid'")).firstMatch
            if !(invalid.exists && user.exists) { break }
        }
        _ = tapAny(["Not Now"], timeout: 5)
        _ = tapAny(["Continue"], in: safari, timeout: 20)
        allowSystemAlerts()
        return true
    }

    /// After sign-in: identity confirmation with the recovery key (if given), the gsec "Notifications & calls"
    /// screen that opens itself on first run, system alerts — until the room list is there.
    private func reachHome(recoveryKey: String?) -> Bool {
        let home = app.buttons[A11yIdentifiers.homeScreen.userAvatar]
        let deadline = Date().addingTimeInterval(300)
        var usedKey = false
        var homeSince: Date?
        while Date() < deadline {
            allowSystemAlerts()
            if let key = recoveryKey, !usedKey, tapContaining(["Enter recovery key", "Enter your recovery key", "Use recovery key", "recovery key"], timeout: 1) {
                let field = app.secureTextFields[A11yIdentifiers.secureBackupRecoveryKeyScreen.recoveryKeyField].firstMatch.exists
                    ? app.secureTextFields[A11yIdentifiers.secureBackupRecoveryKeyScreen.recoveryKeyField].firstMatch
                    : app.textFields[A11yIdentifiers.secureBackupRecoveryKeyScreen.recoveryKeyField].firstMatch
                if field.waitForExistence(timeout: 15) {
                    field.tap()
                    field.typeText(key)
                    _ = tapAny([A11yIdentifiers.secureBackupRecoveryKeyScreen.confirm, "Continue", "Confirm"], timeout: 5)
                    usedKey = true
                    record("recovery_key", true, "identity confirmed with the recovery key")
                    sleep(8)
                } else { diag("recovery-field") }
            }
            if tapAny(["gsec_nc-done"], timeout: 1) { sleep(1) }
            _ = tapAny(["Not now", "Close", "Remind me later", "Skip", "Later"], timeout: 1)
            // with a recovery key: the home screen can come first and the "Enter your recovery key" banner a bit later
            // (iPad) — wait for it up to 90 s after home appeared
            if home.exists, home.isHittable {
                if recoveryKey == nil || usedKey { return true }
                if homeSince == nil { homeSince = Date() }
                if let t = homeSince, Date().timeIntervalSince(t) > 90 { record("recovery_key", false, "recovery key prompt did not appear"); return true }
            }
            usleep(800_000)
        }
        diag("reach-home")
        return home.exists
    }

    private func openRoom(_ name: String) -> Bool {
        let row = texts(name).firstMatch
        guard row.waitForExistence(timeout: 60) else { diag("room-list"); return false }
        row.tap()
        return app.textViews[A11yIdentifiers.roomScreen.messageComposer].firstMatch.waitForExistence(timeout: 40)
    }

    private func back() {
        let b = app.navigationBars.buttons.element(boundBy: 0)
        if b.exists, b.isHittable { b.tap() } else { _ = tapAny(["Back", "Chats"], timeout: 3) }
        sleep(1)
    }

    // MARK: - App Store screenshots

    func testStoreScreenshots() {
        guard login() else { return }
        let key = env["GSEC_RECOVERY_KEY"]
        guard reachHome(recoveryKey: (key?.isEmpty ?? true) ? nil : key) else { record("home", false, "chat list did not appear"); return }
        // give the app time to download the room keys from the backup and decrypt the last messages
        let lastGroup = env["GSEC_SHOT_GROUP_LAST"] ?? "Can't wait"
        _ = texts(lastGroup).firstMatch.waitForExistence(timeout: 120)
        sleep(5)
        saveShot("1-chats")
        let group = env["GSEC_SHOT_GROUP"] ?? "Weekend in the Tatras"
        if openRoom(group) {
            _ = texts(lastGroup).firstMatch.waitForExistence(timeout: 60)
            app.swipeDown()  // keyboard / composer focus away
            sleep(3)
            saveShot("2-group")
            if tapAny([A11yIdentifiers.roomScreen.name], timeout: 5) {
                sleep(3)
                saveShot("4-room-details")
                back()
            }
            back()
        } else { record("group", false, "group \(group) not found") }
        let dm = env["GSEC_SHOT_DM"] ?? "Marek Nov\u{E1}k"
        if openRoom(dm) {
            _ = texts(env["GSEC_SHOT_DM_LAST"] ?? "Call after lunch").firstMatch.waitForExistence(timeout: 60)
            sleep(3)
            saveShot("3-chat")
            back()
        } else { record("dm", false, "chat \(dm) not found") }
        record("screens", true, "screenshots done")
    }

    // MARK: - review checks: report message, report room, delete account

    private var partner: String { env["GSEC_AUDIT_PARTNER"] ?? "" }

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
        let composer = app.textViews[A11yIdentifiers.roomScreen.messageComposer].firstMatch
        if composer.waitForExistence(timeout: 10) { return true }   // an existing DM opens directly
        _ = tapAny(["Send invite", "Create", "Start"], timeout: 8)
        return composer.waitForExistence(timeout: 60)
    }

    private func send(_ text: String) {
        let composer = app.textViews[A11yIdentifiers.roomScreen.messageComposer].firstMatch
        guard composer.waitForExistence(timeout: 20) else { return }
        for _ in 0..<4 {
            composer.tap()
            if app.keyboards.firstMatch.waitForExistence(timeout: 4) { composer.typeText(text); break }
        }
        app.buttons[A11yIdentifiers.roomScreen.sendButton].firstMatch.tap()
    }

    func testStoreReview() {
        guard login(), reachHome(recoveryKey: nil) else { record("home", false, "sign in failed"); return }
        let id = String(Int(Date().timeIntervalSince1970) % 100_000)

        // 1. report a message of the partner
        if startDirectChat() {
            send("ping:\(id) report test")
            let pong = texts("pong:\(id)").firstMatch
            if pong.waitForExistence(timeout: 120) {
                let bubble = texts("pong:\(id)").allElementsBoundByIndex.last { $0.exists && $0.isHittable } ?? pong
                bubble.press(forDuration: 1.2)
                sleep(1)
                if !tapContaining(["Report content"], timeout: 2) { app.swipeUp(); sleep(1) }
                if app.navigationBars.staticTexts["Report content"].exists || tapContaining(["Report content", "Report"], timeout: 6) {
                    sleep(2)
                    // the room composer stays in the hierarchy behind the sheet → take the other text view
                    let notComposer = NSPredicate(format: "identifier != %@", A11yIdentifiers.roomScreen.messageComposer)
                    let visible = (app.textViews.matching(notComposer).allElementsBoundByIndex + app.textFields.allElementsBoundByIndex)
                        .filter { $0.exists && $0.frame.height > 10 && $0.frame.width > 50 }
                    print("GSEC-DIAG|report-fields|\(visible.map { "\($0.elementType.rawValue) \($0.frame) \($0.identifier)" })")
                    if let reason = visible.last {
                        reason.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(1)
                        if app.keyboards.firstMatch.waitForExistence(timeout: 5) { app.typeText("Spam from iOS test (QA)") }
                    }
                    sleep(1)
                    saveShot("review-report-content")
                    let sent = tapAny(["Send"], timeout: 8)
                    sleep(4)
                    record("report_message", sent, sent ? "long-press message → Report content → reason → Send" : "Send button missing")
                } else { diag("report-menu"); record("report_message", false, "Report missing from the message menu") }
            } else { record("report_message", false, "partner did not reply (pong)") }
            // ask the partner for a group (it creates "QA ios group <id>" and invites us)
            send("MAKE-GROUP:\(id)")
            back()
        } else { record("report_message", false, "could not create the DM with the partner") }

        // 2. report a room (only offered for groups, not for DMs)
        let groupName = "QA ios group \(id)"
        let invite = texts(groupName).firstMatch
        if invite.waitForExistence(timeout: 120) {
            invite.tap()
            _ = tapAny(["Accept", "Join"], timeout: 15)
            sleep(5)
            if tapAny([A11yIdentifiers.roomScreen.name], timeout: 15) || tapContaining([groupName], timeout: 5) {
                sleep(2)
                let row = app.buttons["Report room"].firstMatch
                for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp(); sleep(1) }
                if row.exists, row.isHittable {
                    row.tap()
                    let reason = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
                    if reason.waitForExistence(timeout: 10) { reason.tap(); reason.typeText("Spam room from iOS test (QA)") }
                    sleep(1)
                    saveShot("review-report-room")
                    let ok = tapAny(["Report"], timeout: 8)
                    sleep(4)
                    record("report_room", ok, ok ? "group details → Report room → reason → Report" : "Report button missing")
                } else { diag("room-details"); record("report_room", false, "Report room missing from group details") }
                back(); back()
            } else { record("report_room", false, "group details did not open") }
        } else { record("report_room", false, "group invite from the partner did not arrive") }

        // 3. About: delete-account page and contact (D87)
        let avatar = app.buttons[A11yIdentifiers.homeScreen.userAvatar]
        if avatar.waitForExistence(timeout: 20) {
            avatar.tap()
            sleep(2)
            let about = app.buttons[A11yIdentifiers.settingsScreen.about].firstMatch
            for _ in 0..<4 where !(about.exists && about.isHittable) { app.swipeUp(); sleep(1) }
            if about.exists, about.isHittable {
                about.tap(); sleep(2)
                let del = texts("geopot.eu/delete-account").firstMatch.exists, contact = texts("info@geopot.eu").firstMatch.exists
                saveShot("review-about")
                record("about_links", del && contact, "About: account deletion \(del ? "present" : "missing"), contact \(contact ? "present" : "missing")")
                back()
            } else { diag("settings"); record("about_links", false, "About not found") }
            app.swipeDown(); sleep(1)

            // 4. delete the account: Settings → Manage account & devices → MAS account page → Delete account
            let manage = app.buttons[A11yIdentifiers.settingsScreen.account].firstMatch
            for _ in 0..<4 where !(manage.exists && manage.isHittable) { app.swipeDown(); sleep(1) }
            if manage.exists, manage.isHittable {
                let label = manage.label
                manage.tap()
                sleep(8)
                let roots: [XCUIApplication] = [app, safari]
                var found = false
                for _ in 0..<8 where !found {
                    for r in roots {
                        let el = r.descendants(matching: .any).matching(NSPredicate(format: "label == 'Delete account'")).firstMatch
                        if el.exists, el.frame.height > 0 { el.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); found = true; break }
                    }
                    if !found { safari.webViews.firstMatch.exists ? safari.webViews.firstMatch.swipeUp() : safari.swipeUp(); sleep(1) }
                }
                saveShot("review-delete-account")
                if found {
                    sleep(3)
                    // MAS asks to confirm (and may ask for the password or to type the username)
                    for r in roots {
                        let pw = r.secureTextFields.firstMatch
                        if pw.exists { pw.tap(); pw.typeText(app.password) }
                        let tf = r.textFields.firstMatch
                        if tf.exists, tf.isHittable { tf.tap(); tf.typeText(app.username) }
                    }
                    saveShot("review-delete-confirm")
                    var confirmed = false
                    for r in roots {
                        let b = r.descendants(matching: .any).matching(NSPredicate(format: "label IN {'Delete account', 'Delete', 'Confirm', 'Yes, delete'} AND elementType == %d", XCUIElement.ElementType.button.rawValue)).allElementsBoundByIndex.last
                        if let b, b.exists { b.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); confirmed = true; break }
                    }
                    if !confirmed { for r in roots { print("GSEC-DIAG|mas-confirm|\(r.descendants(matching: .any).allElementsBoundByIndex.prefix(80).map { "\($0.elementType.rawValue):\($0.label)" }.filter { !$0.hasSuffix(":") }.joined(separator: " ; "))") } }
                    sleep(8)
                    saveShot("review-deleted")
                    record("delete_account", confirmed, "Settings → \(label) → account page → Delete account → confirm (\(confirmed ? "sent" : "confirmation not found"); the server verifies the result)")
                } else {
                    for r in roots { print("GSEC-DIAG|mas-page|\(r.descendants(matching: .any).allElementsBoundByIndex.prefix(60).map { $0.label }.filter { !$0.isEmpty }.joined(separator: " ; "))") }
                    record("delete_account", false, "Delete account not found on the account page")
                }
            } else { diag("settings"); record("delete_account", false, "Manage account missing from Settings") }
        }
    }

    // MARK: - D88: open registration, exact-name search

    func testRegistrationScreen() {
        let create = app.buttons["Create account"].firstMatch
        guard create.waitForExistence(timeout: 30) else { diag("start"); record("register_button", false, "Create account is missing"); return }
        record("register_button", true, "Create account on the start screen")
        create.tap()
        _ = tapAny([A11yIdentifiers.serverConfirmationScreen.continue, "Continue"], timeout: 8)
        _ = tapAny(["Continue"], in: springboard, timeout: 30)
        let user = safari.textFields["Username"].firstMatch
        guard user.waitForExistence(timeout: 60) else { record("register_page", false, "MAS registration page did not open"); return }
        sleep(4)
        let all = safari.descendants(matching: .any)
        let tokenField = all.matching(NSPredicate(format: "label CONTAINS[c] 'token' OR label CONTAINS[c] 'invite'")).count
        record("register_page", tokenField == 0, "MAS registration: username, password; code fields: \(tokenField)")
        if !all.matching(NSPredicate(format: "label CONTAINS[c] 'hCaptcha'")).firstMatch.exists {
            safari.swipeUp(); sleep(2)
        }
        let captcha = all.matching(NSPredicate(format: "label CONTAINS[c] 'hCaptcha'")).firstMatch.waitForExistence(timeout: 30)
        record("register_hcaptcha", captcha, captcha ? "hCaptcha shown" : "hCaptcha not found")
        let terms = all.matching(NSPredicate(format: "label CONTAINS[c] '18 years'")).firstMatch
        record("register_terms_18", terms.exists, terms.exists ? String(terms.label.prefix(90)) : "18+ consent text not found")
        saveShot("register-screen")
    }

    private var exactTarget: String { env["GSEC_EXACT_TARGET"] ?? "" }
    private var exactTargetName: String { env["GSEC_EXACT_TARGET_NAME"] ?? "" }

    /// Types `query` into the start-chat search and reports whether the target's display name shows up.
    private func searchStartChat(_ query: String, expectFound: Bool) -> XCUIElement? {
        let search = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.textFields.firstMatch
        guard search.waitForExistence(timeout: 10) else { return nil }
        search.clearAndTypeText(query, app: app, verifyingValue: false)
        let result = texts(exactTargetName).firstMatch
        _ = result.waitForExistence(timeout: expectFound ? 30 : 8)
        return result.exists ? result : nil
    }

    func testExactNameSearch() {
        guard !exactTarget.isEmpty, !exactTargetName.isEmpty else { record("exact_env", false, "GSEC_EXACT_TARGET(_NAME) is missing"); return }
        // already signed in by an earlier test in this run (testMasBranding) → go on from the room list
        if !app.buttons[A11yIdentifiers.homeScreen.userAvatar].waitForExistence(timeout: 8) {
            guard login(), reachHome(recoveryKey: nil) else { record("home", false, "sign in failed"); return }
        }
        let start = app.buttons[A11yIdentifiers.homeScreen.startChat]
        guard start.waitForExistence(timeout: 20) else { record("start_chat", false, "Start chat is missing"); return }
        start.tap()
        let partial = String(exactTarget.dropLast(2))
        let p = searchStartChat(partial, expectFound: false)
        record("search_partial", p == nil, "\"\(partial)\" → \(p == nil ? "nobody" : "found \(exactTargetName)")")
        saveShot("search-partial")
        guard let short = searchStartChat(exactTarget, expectFound: true) else {
            diag("search-short"); record("search_short", false, "\"\(exactTarget)\" found nothing"); return
        }
        record("search_short", true, "\"\(exactTarget)\" → \(exactTargetName)")
        saveShot("search-short")
        let full = "@\(exactTarget):geopot.eu"
        let f = searchStartChat(full, expectFound: true)
        record("search_full", f != nil, "\"\(full)\" → \(f == nil ? "nothing" : exactTargetName)")
        guard let target = searchStartChat(exactTarget, expectFound: true) ?? Optional(short) else { return }
        target.tap()
        let composer = app.textViews[A11yIdentifiers.roomScreen.messageComposer].firstMatch
        if !composer.waitForExistence(timeout: 10) { _ = tapAny(["Send invite", "Create", "Start"], timeout: 8) }
        let ok = composer.waitForExistence(timeout: 60)
        if ok { send("Hello from iOS (D88)") }
        sleep(5)
        record("dm_invite", ok, ok ? "chat created, request sent to \(full)" : "chat was not created")
        saveShot("dm-created")
    }

    // MARK: - D89: gsec brand on the MAS pages

    private func masBrand(_ name: String) {
        sleep(4)
        // labels from a static snapshot (indexing live elements is flaky while the page changes)
        var labels: [String] = []
        var title = ""
        func walk(_ n: XCUIElementSnapshot) {
            if !n.label.isEmpty { labels.append(n.label) }
            if n.elementType == .webView, title.isEmpty, n.label.contains("gsec") || n.label.contains("matrix") { title = n.label }
            n.children.forEach(walk)
        }
        if let snap = try? safari.snapshot() { walk(snap) }
        if app.webViews.firstMatch.exists, let snap = try? app.webViews.firstMatch.snapshot() { walk(snap) }
        let joined = labels.joined(separator: " ; ")
        let forbidden = ["matrix-authentication-service", "Matrix Authentication Service", "Element"].first { joined.contains($0) }
        let brand = labels.contains("gsec")
        let keyLike = labels.first { $0.range(of: #"^(common|frontend|mas|action)\.[a-z_.]+$"#, options: .regularExpression) != nil }
        record("brand_\(name)", brand && forbidden == nil && keyLike == nil && (title.isEmpty || title.hasPrefix("gsec")),
               "title \"\(title)\", gsec logo \(brand ? "yes" : "no"), forbidden \(forbidden ?? "none"), key \(keyLike ?? "none")")
        saveShot("brand-\(name)")
    }

    func testMasBranding() {
        // registration
        let create = app.buttons["Create account"].firstMatch
        guard create.waitForExistence(timeout: 30) else { record("brand_start", false, "Create account is missing"); return }
        create.tap()
        _ = tapAny([A11yIdentifiers.serverConfirmationScreen.continue, "Continue"], timeout: 8)
        _ = tapAny(["Continue"], in: springboard, timeout: 30)
        if safari.textFields["Username"].firstMatch.waitForExistence(timeout: 60) { masBrand("register") } else { record("brand_register", false, "page did not open") }
        _ = tapAny(["Cancel"], in: safari, timeout: 5)
        sleep(3)
        // sign-in page, then sign in
        let signIn = app.buttons[A11yIdentifiers.authenticationStartScreen.signIn]
        guard signIn.waitForExistence(timeout: 30) else { record("brand_sign_in", false, "Sign in is missing"); return }
        signIn.tap()
        _ = tapAny([A11yIdentifiers.serverConfirmationScreen.continue, "Continue"], timeout: 8)
        _ = tapAny(["Continue"], in: springboard, timeout: 30)
        let user = safari.textFields["Username"].firstMatch
        guard user.waitForExistence(timeout: 60) else { record("brand_sign_in", false, "page did not open"); return }
        masBrand("sign_in")
        let pw = safari.secureTextFields["Password"].firstMatch
        setField(user, app.username, secure: false)
        _ = tapAny(["Done"], in: safari, timeout: 2)
        setField(pw, app.password, secure: true)
        _ = tapAny(["Done"], in: safari, timeout: 2)
        _ = tapAny(["Continue"], in: safari, timeout: 5)
        sleep(4)
        _ = tapAny(["Not Now"], in: safari, timeout: 3) || tapAny(["Not Now"], in: springboard, timeout: 2) || tapAny(["Not Now"], timeout: 2)
        sleep(1)
        if safari.exists, safari.buttons["Continue"].firstMatch.exists { masBrand("consent") }
        _ = tapAny(["Not Now"], timeout: 3)
        _ = tapAny(["Continue"], in: safari, timeout: 20)
        allowSystemAlerts()
        guard reachHome(recoveryKey: nil) else { record("brand_home", false, "sign in failed"); return }
        // account management
        let avatar = app.buttons[A11yIdentifiers.homeScreen.userAvatar]
        avatar.tap()
        sleep(2)
        let manage = app.buttons[A11yIdentifiers.settingsScreen.account].firstMatch
        for _ in 0..<4 where !(manage.exists && manage.isHittable) { app.swipeDown(); sleep(1) }
        guard manage.exists, manage.isHittable else { diag("settings"); record("brand_account", false, "Manage account not found"); return }
        manage.tap()
        sleep(3)
        // system prompt "<app> Wants to Use chat.geopot.eu to Sign In" — the app name shown there must be gsec
        let prompt = springboard.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Wants to Use'")).firstMatch
        if prompt.waitForExistence(timeout: 8) {
            let label = prompt.label
            record("brand_ios_prompt", label.contains("gsec") && !label.contains("Element"), label)
            _ = tapAny(["Continue"], in: springboard, timeout: 5)
        }
        sleep(8)
        masBrand("account")
    }

    // MARK: - D90: review account on the Release build

    /// iOS "Save Password?" sheet (Safari view or springboard) — dismiss it in the test, not in the app.
    private func dismissSavePassword() {
        for root in [safari, springboard, app!] {
            let b = root.buttons["Not Now"].firstMatch
            if b.exists, b.isHittable { b.tap(); sleep(1); return }
        }
    }

    func testReviewAccount() {
        let signIn = app.buttons[A11yIdentifiers.authenticationStartScreen.signIn]
        guard signIn.waitForExistence(timeout: 30) else { record("review_start", false, "Sign in is missing"); return }
        signIn.tap()
        _ = tapAny([A11yIdentifiers.serverConfirmationScreen.continue, "Continue"], timeout: 8)
        let prompt = springboard.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Wants to Use'")).firstMatch
        if prompt.waitForExistence(timeout: 30) {
            let label = prompt.label
            record("ios_signin_prompt", label.contains("gsec") && !label.contains("Element"), label)
            saveShot("review-signin-prompt")
        } else { record("ios_signin_prompt", nil, "system dialog did not appear") }
        _ = tapAny(["Continue"], in: springboard, timeout: 10)
        let user = safari.textFields["Username"].firstMatch
        guard user.waitForExistence(timeout: 60) else { record("review_login", false, "MAS form did not open"); return }
        let pw = safari.secureTextFields["Password"].firstMatch
        setField(user, app.username, secure: false)
        _ = tapAny(["Done"], in: safari, timeout: 2)
        setField(pw, app.password, secure: true)
        _ = tapAny(["Done"], in: safari, timeout: 2)
        _ = tapAny(["Continue"], in: safari, timeout: 5)
        sleep(4)
        dismissSavePassword()
        _ = tapAny(["Continue"], in: safari, timeout: 20)
        dismissSavePassword()
        allowSystemAlerts()
        guard reachHome(recoveryKey: env["GSEC_RECOVERY_KEY"]) else { record("review_login", false, "home screen did not appear"); return }
        record("review_login", true, "signed in as \(app.username)")
        for room in ["Review Partner", "Weekend trip"] {
            guard openRoom(room) else { record("room_\(room)", false, "room not found / did not open"); diag("rooms"); continue }
            sleep(6)
            let undecryptable = texts("Unable to decrypt").count + texts("Waiting for this message").count
            let bubbles = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'timeline_item'")).count
            record("room_\(room)", undecryptable == 0, "opened, undecrypted \(undecryptable), timeline items \(bubbles)")
            saveShot("review-room-\(room.replacingOccurrences(of: " ", with: "-"))")
            back()
        }
        // a chat by typing the account name
        let start = app.buttons[A11yIdentifiers.homeScreen.startChat]
        if start.waitForExistence(timeout: 20) {
            start.tap()
            let search = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.textFields.firstMatch
            if search.waitForExistence(timeout: 10) {
                search.clearAndTypeText("review-partner", app: app, verifyingValue: false)
                let hit = texts("Review Partner").firstMatch
                if hit.waitForExistence(timeout: 30) {
                    hit.tap()
                    let composer = app.textViews[A11yIdentifiers.roomScreen.messageComposer].firstMatch
                    if !composer.waitForExistence(timeout: 10) { _ = tapAny(["Send invite", "Create", "Start"], timeout: 8) }
                    record("start_chat_review_partner", composer.waitForExistence(timeout: 40), "\"review-partner\" → Review Partner → chat")
                    saveShot("review-start-chat")
                    back()
                } else { record("start_chat_review_partner", false, "\"review-partner\" found nothing") }
            }
        }
        // sign out again: no test device left on the review account
        let avatar = app.buttons[A11yIdentifiers.homeScreen.userAvatar]
        if avatar.waitForExistence(timeout: 10) {
            avatar.tap(); sleep(2)
            let logout = app.buttons[A11yIdentifiers.settingsScreen.logout].firstMatch
            for _ in 0..<6 where !(logout.exists && logout.isHittable) { app.swipeUp(); sleep(1) }
            if logout.exists, logout.isHittable {
                logout.tap(); sleep(2)
                for _ in 0..<3 { _ = tapAny(["Sign out", "Sign out anyway", "Remove this device", "Remove"], timeout: 4); sleep(2) }
                record("review_logout", app.buttons[A11yIdentifiers.authenticationStartScreen.signIn].waitForExistence(timeout: 30), "signed out")
            } else { record("review_logout", false, "Sign out not found") }
        }
    }
}
