import XCTest

/// Walks the app the way a new user would — make a vault, add an
/// identity, open every tile — and keeps a screenshot of each screen.
///
/// Less a test of behaviour than a way to *look* at the app without a
/// hand on the simulator: the assertions are only that each screen it
/// expects is reached. The pictures and a dump of each screen's elements
/// go to `$SHOTS_DIR` when it is set (pass `TEST_RUNNER_SHOTS_DIR=…` to
/// `xcodebuild test`), and are attached to the test result either way.
final class WalkthroughTests: XCTestCase {

    private var app: XCUIApplication!
    private var step = 0

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    private func snap(_ name: String) {
        step += 1
        let label = String(format: "%02d-%@", step, name)
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = label
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"], !dir.isEmpty else { return }
        let base = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: base.appendingPathComponent(label + ".png"))
        try? app.debugDescription.write(
            to: base.appendingPathComponent(label + ".txt"), atomically: true, encoding: .utf8
        )
    }

    /// The part of the screen where the home grid's tiles can be seen and
    /// tapped: below the pinned card and checklist, which XCUITest's hit
    /// test does not count as covering the tiles. Measured once per test.
    private var gridBand: ClosedRange<CGFloat>?

    /// Scrolls the home grid until `tile` can be tapped. The grid opens
    /// at its end, as Android's does, so the first rows are above it.
    ///
    /// Few queries on purpose: each one logs a burst in the app, and
    /// enough of them get its log throttled, which crashes XCTest's own
    /// logging callback there.
    @discardableResult
    private func reveal(_ tile: XCUIElement) -> Bool {
        let grid = app.scrollViews["home.grid"].firstMatch
        if gridBand == nil {
            guard grid.waitForExistence(timeout: 5) else { return false }
            gridBand = app.otherElements["home.pinned"].firstMatch.frame.maxY...grid.frame.maxY
        }
        guard let band = gridBand else { return false }
        for attempt in 0..<14 {
            // Not built yet: the grid is lazy. Look above first, where it
            // opens scrolled away from, then below.
            let frame: CGRect? = tile.exists ? tile.frame : nil
            if let frame, band.contains(frame.minY), band.contains(frame.maxY) {
                // Let the scroll come to rest: a tap while it glides only stops it.
                sleep(1)
                return true
            }
            let down = frame.map { $0.minY < band.lowerBound } ?? (attempt < 6)
            // In the grid's own part of the screen: the middle of the
            // scroll view is under the pinned card.
            let (from, to): (CGFloat, CGFloat) = down ? (0.7, 0.92) : (0.92, 0.7)
            grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
                .press(forDuration: 0.05, thenDragTo: grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)))
        }
        return false
    }

    private enum AfterPassword { case chooser, home, neither }

    /// What the password leads to: the chooser, or Home when the vault holds
    /// a single identity.
    private func chooserOrHome(timeout: TimeInterval = 30) -> AfterPassword {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if app.staticTexts["Choose identity"].exists { return .chooser }
            if app.buttons["Lock vault"].exists { return .home }
            usleep(300_000)
        }
        return .neither
    }

    private func typePassword() {
        let password = app.secureTextFields["Password"]
        XCTAssertTrue(password.waitForExistence(timeout: 20), "the password screen")
        password.tap()
        password.typeText("walkthrough-vault-1")
        app.buttons["Check password"].tap()
    }

    /// One identity: the password goes straight to Home. Two or more: the
    /// chooser, with the one entered last as its bottom row.
    func testChooserLastAtBottom() {
        // English whatever the language picker was left on: the queries are English.
        app.launchArguments += ["-AppleLanguages", "(en)"]
        app.launch()
        reachHome()

        // Make sure there are at least two identities, the newest entered last.
        app.buttons["Identity — switch the live FID"].tap()
        let quit = app.buttons["Quit Main FID"]
        for _ in 0..<4 where !(quit.waitForExistence(timeout: 3) && quit.isHittable) { app.swipeUp() }
        quit.tap()
        XCTAssertTrue(app.staticTexts["Choose identity"].waitForExistence(timeout: 10), "the chooser, after Quit Main FID")
        let rows = app.otherElements.matching(identifier: "chooser.row")
        let rowsBefore = rows.count
        app.buttons["Add"].tap()
        XCTAssertTrue(app.textFields["Label (optional)"].waitForExistence(timeout: 10), "the add-identity form")
        app.textFields["Label (optional)"].tap()
        app.textFields["Label (optional)"].typeText("newest")
        let confirm = app.buttons["Add identity"].firstMatch
        for _ in 0..<4 where !(confirm.exists && confirm.isHittable) { app.swipeUp() }
        confirm.tap()
        XCTAssertTrue(app.buttons["Lock vault"].waitForExistence(timeout: 40), "home, as the new identity")

        app.buttons["Lock vault"].tap()
        typePassword()
        XCTAssertEqual(chooserOrHome(), .chooser, "several identities: the chooser")
        sleep(1)
        snap("chooser-last-at-bottom")
        XCTAssertEqual(rows.count, rowsBefore + 1)
        let all = (0..<rows.count).map { rows.element(boundBy: $0) }
        let bottom = all.max { $0.frame.maxY < $1.frame.maxY }
        XCTAssertTrue(bottom?.staticTexts["newest"].exists == true, "the identity entered last is the bottom row")
        // At the bottom of the screen, where the thumb is.
        XCTAssertGreaterThan(bottom?.frame.maxY ?? 0, app.frame.height * 0.8, "rows sit at the bottom")
    }

    /// Unlock, creating the vault and its first identity on a fresh install.
    private func reachHome() {
        let password = app.secureTextFields["Password"]
        XCTAssertTrue(password.waitForExistence(timeout: 20), "the password screen")
        password.tap()
        password.typeText("walkthrough-vault-1")

        // A rerun opens the vault made last time; a fresh install has
        // none, so it makes one on Create new password, typed twice.
        app.buttons["Check password"].tap()
        // A vault with only one identity opens it without the chooser.
        if chooserOrHome() == .home { return }
        if !app.staticTexts["Choose identity"].exists {
            app.buttons["Create new password"].tap()
            let first = app.secureTextFields["Password"]
            XCTAssertTrue(first.waitForExistence(timeout: 10), "the create-password screen")
            snap("create-password")
            first.tap()
            first.typeText("walkthrough-vault-1")
            let second = app.secureTextFields["Confirm password"]
            second.tap()
            second.typeText("walkthrough-vault-1")
            app.buttons["Create"].tap()
            // A new vault comes with its first identity, and opens it.
            if chooserOrHome() == .home { return }
        }
        XCTAssertTrue(app.staticTexts["Choose identity"].waitForExistence(timeout: 30), "the identity chooser")
        snap("choose-identity")

        let add = app.buttons["Add identity"]
        if add.waitForExistence(timeout: 2) {
            add.tap()
            XCTAssertTrue(app.textFields["Label (optional)"].waitForExistence(timeout: 10), "the add-identity form")
            snap("add-identity")
            // The button is the form's last row, under ten candidate FIDs.
            let confirm = app.buttons["Add identity"].firstMatch
            for _ in 0..<4 where !(confirm.exists && confirm.isHittable) { app.swipeUp() }
            confirm.tap()
        } else {
            // Rerun: open an identity made last time.
            app.otherElements.matching(identifier: "chooser.row").firstMatch.buttons.firstMatch.tap()
        }
        XCTAssertTrue(app.buttons["Lock vault"].waitForExistence(timeout: 40), "the home screen")
    }

    func testWalkthrough() {
        // By name, in English, whatever language the simulator is set to.
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        snap("launch")
        reachHome()
        snap("home")

        // The backup sheet, from the getting-started card while it still
        // asks: its icon rows, and the cipher row once there is a cipher.
        let backup = app.buttons["Back up now"]
        if backup.waitForExistence(timeout: 3), backup.isHittable {
            backup.tap()
            sleep(2)
            snap("backup-prikey")
            let vault = app.secureTextFields["Vault password"]
            if vault.waitForExistence(timeout: 3) {
                vault.tap()
                vault.typeText("walkthrough-vault-1\n")
                _ = app.buttons["Copy cipher"].waitForExistence(timeout: 30)
                snap("backup-prikey-cipher")
                if app.buttons["QR code"].firstMatch.exists {
                    app.buttons["QR code"].firstMatch.tap()
                    sleep(1)
                    app.swipeUp()
                    snap("backup-prikey-qr")
                }
            }
            app.buttons["Back"].firstMatch.tap()
            sleep(1)
        }

        reveal(app.buttons["Todo"].firstMatch)
        snap("home-scrolled")

        // Every tile, in grid order.
        let tiles = ["News", "Convert", "Tools", "Protocol", "Service", "Code",
                     "Proof", "Token", "APP", "Text", "Image", "Video",
                     "Sound", "Secret", "Files", "Todo", "TX", "Cash",
                     "Carve", "Receive", "Pay", "Square", "Team", "Room",
                     "Contact", "Cmail", "Talk"]
        for title in tiles {
            let tile = app.buttons[title].firstMatch
            guard reveal(tile) else {
                snap("missing-" + title)
                XCTFail("tile \(title) is not on screen")
                continue
            }
            tile.tap()
            sleep(2)
            snap("pane-" + title.replacingOccurrences(of: " ", with: "-"))
            // Back is the last button of the bottom bar; Receive is a
            // sheet of the shared package's, with its own Done.
            if app.buttons["Back"].exists {
                app.buttons["Back"].firstMatch.tap()
            } else if app.buttons["Done"].exists {
                app.buttons["Done"].firstMatch.tap()
            } else {
                XCTFail("no way back from \(title)")
                return
            }
            sleep(1)
        }

        // The gear is a menu: a page of settings per row, then the two
        // panes that have no tile.
        app.swipeDown()
        app.buttons["Settings"].firstMatch.tap()
        sleep(1)
        snap("settings-menu")
        app.buttons["Identity"].firstMatch.tap()
        sleep(2)
        snap("pane-Settings-Identity")
        app.buttons["Back"].firstMatch.tap()
        sleep(1)
        for item in ["Appearance", "Cmail", "Security", "Maintenance", "First FCH", "Logs"] {
            app.buttons["Settings"].firstMatch.tap()
            sleep(1)
            let row = app.buttons[item].firstMatch
            guard row.waitForExistence(timeout: 3) else {
                XCTFail("\(item) is not in the settings menu")
                continue
            }
            row.tap()
            sleep(2)
            snap("pane-Settings-" + item.replacingOccurrences(of: " ", with: "-"))
            app.buttons["Back"].firstMatch.tap()
            sleep(1)
        }
        app.buttons["Identity — switch the live FID"].tap()
        sleep(1)
        snap("person-menu")
    }

    /// The getting-started list can be put away: an open backup stays, a
    /// backed-up list goes altogether, and the settings menu brings it back.
    func testHideGettingStarted() {
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        reachHome()
        let title = app.staticTexts["Getting started"].firstMatch
        let fch = app.staticTexts["Get your first FCH"].firstMatch
        let hide = app.buttons["Hide"].firstMatch
        let pinned = app.otherElements["home.pinned"].firstMatch
        func bringBack() {
            app.buttons["Settings"].firstMatch.tap()
            let row = app.buttons["Getting started"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), "the way back, in the settings menu")
            snap("hide-settings-menu")
            row.tap()
            XCTAssertTrue(hide.waitForExistence(timeout: 5), "the whole list again")
        }
        func putAway() {
            hide.tap()
            let confirm = app.alerts.buttons["Hide"].firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the question before hiding")
            snap("hide-alert")
            confirm.tap()
            XCTAssertTrue(hide.waitForNonExistence(timeout: 5), "hidden")
            sleep(1)
        }
        // A rerun may find it put away last time.
        if !hide.waitForExistence(timeout: 5) { bringBack() }
        let fullHeight = pinned.frame.height
        snap("hide-full")
        putAway()

        let backup = app.buttons["Back up now"].firstMatch
        if backup.exists {
            XCTAssertTrue(title.exists, "the backup step stays")
            XCTAssertFalse(fch.exists, "the other steps do not")
            snap("hide-backup-only")
            backup.tap()
            let done = app.buttons["I have my copy"].firstMatch
            for _ in 0..<4 where !(done.waitForExistence(timeout: 2) && done.isHittable) { app.swipeUp() }
            done.tap()
        }
        XCTAssertTrue(title.waitForNonExistence(timeout: 8), "nothing left to show")
        sleep(1)
        snap("hide-gone")
        XCTAssertLessThan(pinned.frame.height, fullHeight - 60, "no gap where the card was")
        bringBack()
        snap("hide-back")
    }

    /// A pane's bottom bar and a sheet's: opens a few panes, and from
    /// each the sheet its primary button presents, then backs out of both
    /// with the bars' own Back. Run after ``testWalkthrough()`` has made
    /// the vault.
    func testBottomBarScreens() {
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        reachHome()
        // The topmost Back: a sheet's, when one is up over a pane.
        func back() {
            let all = app.buttons.matching(identifier: "Back").allElementsBoundByIndex
            XCTAssertFalse(all.isEmpty, "a Back button")
            all.last?.tap()
            sleep(1)
        }
        let stops = [("Cash", "More"), ("Contact", "Add"), ("Cmail", "Write"), ("Token", "Deploy"),
                     ("Text", "Publish"), ("Secret", "Add"), ("Carve", "History"),
                     ("Pay", "Advanced")]
        for (title, primary) in stops {
            let tile = app.buttons[title].firstMatch
            reveal(tile)
            tile.tap()
            sleep(2)
            snap("bar-" + title)
            let button = app.buttons[primary].firstMatch
            XCTAssertTrue(button.exists, "\(primary) in the bottom bar of \(title)")
            if button.isEnabled {
                button.tap()
                sleep(1)
                snap("bar-" + title + "-" + primary)
                if title == "Cash" {
                    app.buttons["Refresh"].firstMatch.tap()
                    sleep(1)
                } else {
                    back()
                }
            }
            back()
        }
        XCTAssertTrue(app.buttons["Lock vault"].exists, "home again")
    }

    /// Convert and Tools: a form's operation and Clear are in the pane's
    /// bottom bar, and follow the form when a chip changes it. Run after
    /// ``testWalkthrough()`` has made the vault.
    func testWorkbenchBars() {
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        reachHome()
        let convertTile = app.buttons["Convert"].firstMatch
        reveal(convertTile)
        convertTile.tap()
        sleep(2)
        let convert = app.buttons["Convert"].firstMatch
        XCTAssertTrue(convert.exists, "Convert in the bottom bar")
        XCTAssertFalse(convert.isEnabled, "nothing to convert yet")
        app.buttons["Use my FID"].firstMatch.tap()
        XCTAssertTrue(convert.isEnabled, "an address to convert")
        // A tap in the editor brings the keyboard; one outside it, on
        // the form's heading, sends it away again.
        app.textViews.firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard")
        snap("convert-keyboard")
        app.staticTexts["Addresses across chains"].tap()
        sleep(1)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard is gone")
        convert.tap()
        sleep(1)
        snap("convert-address")
        app.buttons["Clear"].firstMatch.tap()
        XCTAssertFalse(convert.isEnabled, "cleared")
        // Another form: its own button, not the one that left.
        app.buttons["String"].firstMatch.tap()
        sleep(1)
        XCTAssertTrue(app.buttons["Decode"].exists, "Decode in the bottom bar")
        XCTAssertFalse(app.buttons["Convert"].exists, "the address form's button is gone")
        snap("convert-string")
        app.buttons["Time"].firstMatch.tap()
        app.buttons["Now"].firstMatch.tap()
        sleep(1)
        snap("convert-time")
        app.buttons["Back"].firstMatch.tap()
        sleep(1)

        app.buttons["Tools"].firstMatch.tap()
        sleep(2)
        XCTAssertTrue(app.buttons["Encrypt"].exists, "Encrypt in the bottom bar")
        app.buttons["Hash"].firstMatch.tap()
        sleep(1)
        snap("tools-hash")
        app.buttons["Random"].firstMatch.tap()
        app.buttons["New"].firstMatch.tap()
        sleep(1)
        snap("tools-random")
        app.buttons["Back"].firstMatch.tap()
    }

    /// A chat list with something in it: makes a room, which needs no
    /// chain, and opens the Room tile on the list that now has a row.
    /// The other walks only ever see these lists empty. Run after
    /// ``testWalkthrough()`` has made the vault.
    func testRoomList() {
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        reachHome()
        let tile = app.buttons["Room"].firstMatch
        reveal(tile)
        tile.tap()
        sleep(2)
        snap("room-list-before")
        if !app.buttons["Select"].exists {
            app.buttons["New room"].firstMatch.tap()
            sleep(1)
            let name = app.textFields.firstMatch
            XCTAssertTrue(name.waitForExistence(timeout: 5), "the room form")
            name.tap()
            name.typeText("Walkthrough room")
            snap("room-form")
            app.buttons["Create room"].firstMatch.tap()
            sleep(3)
            snap("room-created")
        }
        // Out to the grid and in again, as a tap on the tile arrives.
        for _ in 0..<3 where !app.buttons["Lock vault"].exists {
            let backs = app.buttons.matching(identifier: "Back").allElementsBoundByIndex
            backs.last?.tap()
            sleep(1)
        }
        XCTAssertTrue(app.buttons["Lock vault"].exists, "home again")
        reveal(tile)
        tile.tap()
        sleep(3)
        snap("room-list")
        XCTAssertTrue(app.buttons["Select"].waitForExistence(timeout: 10), "a list with a room in it")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Lock vault"].waitForExistence(timeout: 10), "home, and the app still answers")
    }

    /// A transaction's details, a cash in it, the transaction behind that
    /// one, and the order of the cash chooser. A walkthrough identity has
    /// no transactions, so this watches one that does: pass
    /// `TEST_RUNNER_WATCH_FID=F…`, an FID with a few on the chain.
    func testTransactionDetails() throws {
        guard let fid = ProcessInfo.processInfo.environment["WATCH_FID"], !fid.isEmpty else {
            throw XCTSkip("set TEST_RUNNER_WATCH_FID to run")
        }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        reachHome()
        func back() {
            app.buttons.matching(identifier: "Back").allElementsBoundByIndex.last?.tap()
            sleep(1)
        }
        let person = app.buttons["Identity — switch the live FID"]
        person.tap()
        sleep(1)
        app.swipeUp()
        sleep(1)
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", String(fid.suffix(8)))).firstMatch
        if !entry.exists {
            let watched = app.staticTexts["My Watched FIDs"]
            XCTAssertTrue(watched.waitForExistence(timeout: 5), "the Watched section")
            let y = watched.frame.midY
            let add = app.buttons.matching(identifier: "plus.circle").allElementsBoundByIndex
                .first { abs($0.frame.midY - y) < 14 }
            try XCTUnwrap(add, "the + of Watched").tap()
            let field = app.textFields["F… or CID"]
            XCTAssertTrue(field.waitForExistence(timeout: 10), "the watched-FID form")
            field.tap()
            field.typeText(fid)
            snap("watch-form")
            app.buttons.matching(identifier: "Add").allElementsBoundByIndex.last?.tap()
            sleep(3)
            person.tap()
            sleep(1)
            app.swipeUp()
            sleep(1)
        }
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "the watched FID in the menu")
        entry.tap()
        sleep(3)

        let tile = app.buttons["TX"].firstMatch
        reveal(tile)
        tile.tap()
        // A row is found by its chevron: its avatar and ids have taps of their own.
        let row = app.images.matching(NSPredicate(format: "label == 'Forward'")).matching(identifier: "tx.row")
        XCTAssertTrue(row.firstMatch.waitForExistence(timeout: 30), "a transaction")
        snap("tx-list")
        row.firstMatch.tap()
        let cashes = app.images.matching(NSPredicate(format: "label == 'Forward'")).matching(identifier: "tx.cash")
        XCTAssertTrue(cashes.firstMatch.waitForExistence(timeout: 20), "its inputs and outputs")
        snap("tx-detail")
        for _ in 0..<6 where !cashes.firstMatch.isHittable { app.swipeUp() }
        cashes.firstMatch.tap()
        let open = app.buttons["Open transaction"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 20), "the cash's transactions")
        sleep(2)
        snap("tx-cash")
        open.tap()
        XCTAssertTrue(cashes.firstMatch.waitForExistence(timeout: 20), "the transaction behind the cash")
        sleep(2)
        snap("tx-behind")
        back()
        XCTAssertTrue(open.waitForExistence(timeout: 5), "Back goes one page")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(row.firstMatch.waitForExistence(timeout: 5), "Close leaves the sheet")

        app.buttons["New transaction"].firstMatch.tap()
        let choose = app.buttons["Choose cash…"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10), "the composer")
        for _ in 0..<20 where !choose.isEnabled { sleep(1) }
        choose.tap()
        XCTAssertTrue(app.buttons["Amount ↓"].waitForExistence(timeout: 5), "opens largest first")
        snap("chooser-amount")
        app.buttons["CoinDays"].tap()
        XCTAssertTrue(app.buttons["CoinDays ↓"].waitForExistence(timeout: 5))
        app.buttons["CoinDays ↓"].tap()
        XCTAssertTrue(app.buttons["CoinDays ↑"].waitForExistence(timeout: 5), "tap again: fewest first")
        sleep(1)
        snap("chooser-cd-ascending")
    }

    /// The same app in Simplified Chinese: the unlock screen, the home
    /// grid and a few panes, to see that the translation is found and fits.
    ///
    /// Run after ``testWalkthrough()`` has made the vault. Controls are
    /// found by position or by their Chinese names, since the English
    /// ones are exactly what is absent here.
    func testChineseScreens() {
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let password = app.secureTextFields.firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 20), "the password screen")
        snap("zh-password")
        password.tap()
        password.typeText("walkthrough-vault-1")
        // The vault testWalkthrough() made.
        app.buttons["验证密码"].tap()
        XCTAssertTrue(app.staticTexts["选择身份"].waitForExistence(timeout: 30), "the identity chooser")
        snap("zh-choose-identity")
        app.otherElements.matching(identifier: "chooser.row").firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["锁定密钥库"].waitForExistence(timeout: 40), "the home screen")
        sleep(3)
        snap("zh-home")
        for title in ["对话", "钞票", "支付", "密信", "协议"] {
            let tile = app.buttons[title].firstMatch
            guard reveal(tile) else {
                XCTFail("tile \(title) is not on screen")
                continue
            }
            tile.tap()
            sleep(2)
            snap("zh-" + title)
            app.buttons["返回"].firstMatch.tap()
            sleep(1)
        }
        app.swipeDown()
        app.buttons["设置"].firstMatch.tap()
        sleep(1)
        snap("zh-设置")
        app.buttons["外观"].firstMatch.tap()
        sleep(1)
        snap("zh-外观")

        // The language picker: choose English, and the note about
        // restarting appears. Then put the choice back, so the next run
        // starts as this one did.
        let language = app.staticTexts["语言"]
        // Short drags, not swipes: the form only holds the rows on screen,
        // and a flick can carry the one being looked for straight past.
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        // Until the label is in the upper part of the form, so the picker
        // under it is clear of the bottom bar.
        for _ in 0..<50 where !(language.exists && language.isHittable && language.frame.minY < 480) {
            bottom.press(forDuration: 0.05, thenDragTo: top)
        }
        XCTAssertTrue(language.exists, "the Language setting")
        snap("zh-语言")
        // Theme sits above Language and reads Follow system too, when it
        // is on screen: the language picker is the one under its label.
        let followers = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "跟随系统"))
        func languagePicker() -> XCUIElement? {
            followers.allElementsBoundByIndex
                .filter { $0.frame.minY >= language.frame.minY && $0.frame.width <= 200 }
                .min { $0.frame.minY < $1.frame.minY }
        }
        // Open the picker reading English and choose Follow system: the
        // way back at the end of this test, and the repair at its start
        // when an earlier run stopped halfway and left English behind.
        func followSystem() {
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "English")).firstMatch.tap()
            sleep(1)
            snap("zh-语言-menu")
            // Up to two controls read Follow system now: Theme's picker on
            // the page, and the item in the open menu. The menu's rows are
            // the wide ones.
            let choices = app.buttons.matching(NSPredicate(format: "label == %@", "跟随系统")).allElementsBoundByIndex
            if let item = choices.first(where: { $0.frame.width > 200 }) {
                item.tap()
            } else {
                XCTFail("no Follow system item in the language menu")
            }
            sleep(1)
        }
        if languagePicker() == nil { followSystem() }
        guard let picker = languagePicker() else {
            XCTFail("Language on Follow system")
            return
        }
        picker.tap()
        app.buttons["English"].tap()
        sleep(1)
        snap("zh-语言-English")
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "下次启动时显示新语言")).firstMatch.exists,
            "the restart note"
        )
        followSystem()
        XCTAssertNotNil(languagePicker(), "Language back on Follow system")
    }
}
