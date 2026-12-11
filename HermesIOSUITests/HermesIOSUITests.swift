import XCTest

/// Drives the app against the mock gateway (`scripts/mock-gateway.py`) and keeps
/// a screenshot of every screen it visits.
///
///     python3 scripts/mock-gateway.py &
///     xcodebuild test -project HermesIOS.xcodeproj -scheme HermesIOS \
///       -destination "platform=iOS Simulator,name=iPhone 17" \
///       -only-testing:HermesIOSUITests \
///       -derivedDataPath /tmp/hermes-ios-dd \
///       -resultBundlePath /tmp/hermes-ui.xcresult
///
/// The screenshots land in the result bundle; pull them out with
/// `xcrun xcresulttool export attachments --path /tmp/hermes-ui.xcresult
/// --output-path /tmp/hermes-ui-shots`.
final class HermesIOSUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        // The argument domain feeds `UserDefaults`, which is where the app keeps
        // the server address, so the run starts past the connect screen.
        let server = ProcessInfo.processInfo.environment["HERMES_MOCK_URL"] ?? "http://127.0.0.1:8787"
        app.launchArguments = ["-hermes.serverURL", server]
        app.launch()
        // iPhone draws a bottom tab bar; iPadOS 26 draws the same tabs along the
        // top, so the shell is "on screen" when either shape is present.
        let bottomBar = app.tabBars.firstMatch.waitForExistence(timeout: 40)
        let topTabs = !bottomBar && app.buttons["設定"].waitForExistence(timeout: 10)
        XCTAssertTrue(bottomBar || topTabs, "the app never reached the tab shell — it is probably stuck on the connect screen")
    }

    // MARK: - Helpers

    /// The titles the history groups carry. The month groups read "11月"
    /// and "2025年11月", so they are not in this list — the age groups are
    /// enough to tell a grouped list from a flat one.
    private static let historyGroupTitles = ["今天稍早", "昨天", "本週", "上週", "本月"]

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openTab(_ title: String) {
        let inBar = app.tabBars.buttons[title]
        let button = inBar.exists ? inBar : app.buttons[title]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "no tab named \(title)")
        button.tap()
        sleep(1)
    }

    /// Push a row whose title is `title`, screenshot it, then go back.
    @discardableResult
    private func visit(_ title: String, as name: String, timeout: TimeInterval = 8) -> Bool {
        // A section header can carry the same text as the row inside it, so the
        // row is addressed as a button first.
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        let label = row.exists ? row : app.staticTexts[title].firstMatch
        guard label.waitForExistence(timeout: timeout) else {
            shot("\(name)-missing")
            return false
        }
        label.tap()
        sleep(2)
        shot(name)
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists { back.tap() }
        sleep(1)
        return true
    }

    private var composer: XCUIElement {
        let field = app.textViews.firstMatch
        return field.exists ? field : app.textFields.firstMatch
    }

    private func send(_ text: String) {
        let field = composer
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the composer is not on screen")
        field.tap()
        field.typeText(text)
        let send = app.buttons["送出"]
        XCTAssertTrue(send.waitForExistence(timeout: 3))
        send.tap()
    }

    /// Is the gated mock (MOCK_AUTH=1) listening? Only that one requires a
    /// sign-in, so the flow test runs when it is up and skips otherwise.
    private func authGatewayReachable() -> Bool {
        guard let url = URL(string: "http://127.0.0.1:8799/api/status") else { return false }
        let semaphore = DispatchSemaphore(value: 0)
        var reachable = false
        URLSession.shared.dataTask(with: url) { _, response, _ in
            if let http = response as? HTTPURLResponse, http.statusCode == 200 { reachable = true }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 3)
        return reachable
    }

    /// Is a real `hermes dashboard` listening on this Mac? It is the only
    /// backend that answers the capability endpoints with real data.
    private func liveServerReachable() -> Bool {
        guard let url = URL(string: "http://127.0.0.1:8899/api/status") else { return false }
        let semaphore = DispatchSemaphore(value: 0)
        var reachable = false
        URLSession.shared.dataTask(with: url) { _, response, _ in
            if let http = response as? HTTPURLResponse, http.statusCode == 200 { reachable = true }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 3)
        return reachable
    }

    /// The one test that uses the official backend instead of the mock.
    ///
    ///     HERMES_HOME=/tmp/hermes-shape-home \
    ///     HERMES_DASHBOARD_SESSION_TOKEN=audit-token-123 \
    ///     hermes dashboard --port 8899 --host 127.0.0.1 --skip-build --no-open &
    ///
    /// The mock has been *simpler* than reality more than once — a bool where
    /// the gateway sends 0/1, a string where it sends an object, a chat id
    /// where it sends a record — and every one of those only showed up on a
    /// device. This test is the one that would have caught them.
    func testLiveServerCapabilities() throws {
        // A silent skip is how a real-backend test stops proving anything, so
        // this one fails loudly instead: the sandbox has to be up.
        XCTAssertTrue(
            liveServerReachable(),
            "真實後端測試需要沙盒閘道器：HERMES_HOME=/tmp/hermes-shape-home HERMES_DASHBOARD_SESSION_TOKEN=audit-token-123 hermes dashboard --port 8899 --host 127.0.0.1 --skip-build --no-open"
        )
        app.terminate()
        app.launchArguments = ["-hermes.serverURL", "http://127.0.0.1:8899"]
        app.launchEnvironment = [
            "HERMES_API_KEY": ProcessInfo.processInfo.environment["HERMES_LIVE_TOKEN"] ?? "audit-token-123",
        ]
        // Without a credential the capability calls are refused — the very
        // failure this test exists to catch. `HERMES_LIVE_BREAK` runs it on
        // purpose, to prove the assertion can fail at all.
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "never reached the tab shell")

        openTab("能力")
        shot("live-capabilities-hub")

        // The failure this guards against is the app showing an error instead
        // of data, so the assertion is on the absence of the error state — the
        // row elements themselves are rendered in ways the tree varies.
        func assertNoLoadError(_ screen: String, timeout: TimeInterval = 20) {
            // The titles are "無法讀取技能", "無法讀取工具集" and so on — an
            // exact match on "無法讀取" would never fire and the assertion
            // would prove nothing.
            let failure = app.descendants(matching: .any).matching(
                NSPredicate(format: "label BEGINSWITH %@", "無法讀取")
            ).firstMatch
            XCTAssertFalse(
                failure.waitForExistence(timeout: timeout),
                "\(screen) 顯示讀取失敗：真實閘道器有資料，但 App 沒讀到（\(failure.exists ? failure.label : "")）"
            )
        }

        visit("技能", as: "live-skills")
        assertNoLoadError("技能")


        visit("工具集", as: "live-toolsets")
        assertNoLoadError("工具集")

        visit("MCP 伺服器", as: "live-mcp")
        assertNoLoadError("MCP 伺服器")

        visit("代理", as: "live-agents")
        assertNoLoadError("代理")

        // Every capability screen, each checked for the error state the mock
        // never produced.
        for (title, name) in [
            ("技能", "skills"),
            ("工具集", "toolsets"),
            ("MCP 伺服器", "mcp"),
            ("代理", "agents"),
            ("連接器", "connectors"),
            ("外掛", "plugins"),
            ("例程", "routines"),
            ("訊息平台", "messaging"),
            ("Webhooks", "webhooks"),
            ("收件匣", "inbox"),
            ("記憶圖譜", "starmap"),
            ("指令中心", "command-center"),
        ] {
            visit(title, as: "live-capability-\(name)")
            assertNoLoadError(title)
        }

        // The settings pages, the same way.
        openTab("設定")
        for (title, name) in [
            ("連線", "connection"),
            ("供應商", "providers"),
            ("外觀", "appearance"),
            ("模型", "model"),
            ("語音", "voice"),
            ("記憶", "memory"),
            ("委派", "delegation"),
            ("外掛", "plugins"),
            ("用量", "billing"),
            ("進階", "advanced"),
        ] {
            visit(title, as: "live-setting-\(name)")
            assertNoLoadError(title)
        }

        // The session list and its transcript: the seeded rows carry the
        // integer message ids a `String?` declaration cannot decode.
        openTab("記錄")
        shot("live-sessions")
        assertNoLoadError("記錄")

        // The row shows the conversation's title, falling back to its first
        // message — the backend stores both `display_name` and `preview`.
        let session = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "解釋這個專案的架構")
        ).firstMatch
        if session.waitForExistence(timeout: 20) {
            session.tap()
            sleep(3)
            shot("live-session-detail")
            assertNoLoadError("對話詳情")
        } else {
            XCTFail("記錄 清單沒有顯示 seed 進去的工作階段")
        }

        openTab("檔案")
        shot("live-files")
    }

    /// One real turn on the official backend.
    ///
    /// The sandbox has no model credential, so the gateway answers with its own
    /// failure text — which is still proof the turn was admitted and ran. The
    /// app used to be refused before the turn started and showed nothing at
    /// all; the mock could not tell, because it accepted whatever the app sent.
    func testLiveServerTurn() throws {
        XCTAssertTrue(
            liveServerReachable(),
            "真實後端測試需要沙盒閘道器：HERMES_HOME=/tmp/hermes-shape-home HERMES_DASHBOARD_SESSION_TOKEN=audit-token-123 hermes dashboard --port 8899 --host 127.0.0.1 --skip-build --no-open"
        )
        app.terminate()
        app.launchArguments = ["-hermes.serverURL", "http://127.0.0.1:8899"]
        app.launchEnvironment = [
            "HERMES_API_KEY": ProcessInfo.processInfo.environment["HERMES_LIVE_TOKEN"] ?? "audit-token-123",
        ]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "never reached the tab shell")

        openTab("對話")
        send("回報 OK")
        XCTAssertTrue(
            app.staticTexts["回報 OK"].waitForExistence(timeout: 10),
            "訊息沒有送出，後面的斷言會是空的"
        )
        let answer = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "The request failed")
        ).firstMatch
        XCTAssertTrue(
            answer.waitForExistence(timeout: 60),
            "真實閘道器沒有執行這一輪：送出被拒，或回合沒有結束"
        )
        shot("live-turn")
    }

    /// The load-error state must be detectable.
    ///
    /// `assertNoLoadError` guards every capability screen against a gateway
    /// that has data but an app that cannot read it — it looks for a title
    /// starting with "無法讀取". An exact match on "無法讀取" would never fire
    /// and the guard would prove nothing, so this test points the app at a
    /// gateway that refuses the capability calls and requires the error state
    /// to be there.
    func testLoadErrorStateIsVisible() throws {
        guard deniedGatewayReachable() else {
            throw XCTSkip("start the denying mock (MOCK_AUTH=1 MOCK_DENY_CAPABILITIES=1 MOCK_DEPLOYMENT_TOKEN=t MOCK_PORT=8797)")
        }
        app.terminate()
        // The simulator's keychain keeps a session from an earlier test, and
        // a stale bearer would change what this test measures.
        app.launchArguments = ["-hermes.serverURL", "http://127.0.0.1:8797", "-hermes.resetAuth", "1"]
        app.launchEnvironment = ["HERMES_API_KEY": "t"]
        app.launch()

        if !app.tabBars.firstMatch.waitForExistence(timeout: 40) {
            // The app is not in the shell: read the trace it left on the
            // connection screen to see where the sequence stopped.
            let trace = app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "configure")
            ).firstMatch
            XCTFail("App 沒有進入主畫面（trace: \(trace.exists ? trace.label : "沒有紀錄")）")
        }
        // The refusal has to reach the user, and the banner dismisses itself
        // after five seconds — so it is looked for right away.
        let banner = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "拒絕了目前的憑證")
        ).firstMatch
        XCTAssertTrue(
            banner.waitForExistence(timeout: 40),
            "讀取失敗沒有顯示出來：這個比對條件抓不到東西，於是其他畫面的斷言都是空的"
        )
        shot("load-error-state")

        // And the app must not throw the user back to the sign-in screen for
        // one refused endpoint — the deployment token is still the credential.
        XCTAssertFalse(
            app.buttons["登入 Hermes"].exists,
            "一個端點被拒就把整個 App 丟回登入畫面"
        )
    }

    /// The "/" palette opens and lists what the gateway offers.
    ///
    /// The desktop asks `complete.slash` for the list; the phone does the
    /// same, so the commands shown are the deployment's own.
    func testSlashPaletteListsGatewayCommands() throws {
        guard mockGatewayReachable(port: 8787) else {
            throw XCTSkip("start the mock gateway")
        }
        app.terminate()
        app.launchArguments = ["-hermes.serverURL", "http://127.0.0.1:8787"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40))

        // The composer is the field with this placeholder; the screen has
        // other text fields (the search bar) that would swallow the typing.
        // A Chinese keyboard has no "/" key, so the app offers a button for
        // it; that is the path a reader on this keyboard actually takes.
        let slashButton = app.buttons["指令"]
        XCTAssertTrue(slashButton.waitForExistence(timeout: 10), "composer 沒有指令按鈕")
        slashButton.tap()

        shot("slash-palette")
        let goal = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "/goal")
        ).firstMatch
        XCTAssertTrue(
            goal.waitForExistence(timeout: 20),
            "輸入 / 沒有跳出指令面板"
        )
    }

    /// A reply that arrives whole, without deltas, still shows up.
    ///
    /// A gateway can drop the streamed events and deliver the answer in the
    /// completion instead; the bubble must not stay empty.
    func testWholeReplyStillShows() throws {
        guard mockGatewayReachable(port: 8796) else {
            throw XCTSkip("start the whole-reply mock (MOCK_WHOLE_REPLY=1 MOCK_PORT=8796)")
        }
        app.terminate()
        app.launchArguments = ["-hermes.serverURL", "http://127.0.0.1:8796"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40))

        // The prompt field is the screen's only text field; the composer is
        // it. (Looking it up by placeholder does not match: the placeholder
        // is exposed as the field's value.)
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the composer has no field")
        field.tap()
        field.typeText("整理一下進度")
        let send = app.buttons["送出"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        send.tap()

        // The prompt has to have been sent before the reply can arrive.
        XCTAssertTrue(
            app.staticTexts["整理一下進度"].waitForExistence(timeout: 10),
            "訊息沒有送出，後面的斷言會是空的"
        )

        // The reply text has to appear even though nothing streamed. The
        // assertion looks for the mock's own words: "Hermes" would match the
        // composer's standing label and prove nothing.
        let reply = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "整段回覆")
        ).firstMatch
        XCTAssertTrue(
            reply.waitForExistence(timeout: 30),
            "沒有串流的回覆沒有顯示出來"
        )
        shot("whole-reply")
    }

    /// Is a mock listening on this port?
    private func mockGatewayReachable(port: Int) -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/api/status") else { return false }
        let semaphore = DispatchSemaphore(value: 0)
        var reachable = false
        URLSession.shared.dataTask(with: url) { _, response, _ in
            if let http = response as? HTTPURLResponse, http.statusCode == 200 { reachable = true }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 3)
        return reachable
    }

    /// Is a mock listening at this server URL?
    private func mockGatewayReachable(at server: String) -> Bool {
        guard let url = URL(string: server + "/api/status") else { return false }
        let semaphore = DispatchSemaphore(value: 0)
        var reachable = false
        URLSession.shared.dataTask(with: url) { _, response, _ in
            if let http = response as? HTTPURLResponse, http.statusCode == 200 { reachable = true }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 3)
        return reachable
    }

    /// A refused call must not sign the user out.
    ///
    /// One 401 used to wipe the stored credential and drop back to the sign-in
    /// screen, which is what made a working sign-in look like "the token never
    /// saved". The mock refuses one call with the gate's own envelope while the
    /// refresh token still works, so the app has to renew and carry on.
    func testRefusedCallKeepsTheSession() throws {
        guard flakyGatewayReachable() else {
            throw XCTSkip("start the flaky mock (MOCK_AUTH=1 MOCK_FLAKY_BEARER=1 MOCK_SIGNED_IN_TOKEN=flaky-token MOCK_PORT=8798)")
        }
        app.launchArguments = ["-hermes.serverURL", "http://127.0.0.1:8798"]
        // A session the app starts with: the native sign-in ends in a system
        // auth sheet, which no test can type into.
        app.launchEnvironment = [
            // The app's own stored form: `Tokens` uses camelCase properties and
            // the plain JSON coder, so this is the shape the Keychain holds.
            "HERMES_AUTH_TOKENS": """
            {"accessToken":"flaky-token","refreshToken":"rt-flaky","provider":"basic","userID":"u-demo"}
            """,
        ]
        app.launch()

        XCTAssertTrue(
            app.tabBars.firstMatch.waitForExistence(timeout: 40),
            "the app never reached the tab shell"
        )

        // The mock refuses one scoped call; the app has to renew and carry on.
        sleep(8)
        shot("refused-call-keeps-session")

        // The account section says which credential is stored and where — the
        // session must still be there after the refusal.
        openTab("設定")
        sleep(2)
        let connection = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "連線")
        ).firstMatch
        if connection.waitForExistence(timeout: 10) {
            connection.tap()
            sleep(3)
            shot("refused-call-account")
            let stored = app.staticTexts["登入身分"]
            XCTAssertTrue(
                stored.waitForExistence(timeout: 10),
                "401 之後憑證不見了：設定 → 連線 → 帳號沒有顯示登入身分"
            )
        }

        let signIn = app.buttons["登入 Hermes"]
        XCTAssertFalse(
            signIn.exists,
            "一次 401 就把使用者踢回登入畫面（憑證被清掉了）"
        )
    }

    /// Is the mock that refuses the capability calls listening?
    private func deniedGatewayReachable() -> Bool {
        guard let url = URL(string: "http://127.0.0.1:8797/api/status") else { return false }
        let semaphore = DispatchSemaphore(value: 0)
        var reachable = false
        URLSession.shared.dataTask(with: url) { _, response, _ in
            if let http = response as? HTTPURLResponse, http.statusCode == 200 { reachable = true }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 3)
        return reachable
    }

    /// Is the flaky mock listening?
    private func flakyGatewayReachable() -> Bool {
        guard let url = URL(string: "http://127.0.0.1:8798/api/status") else { return false }
        let semaphore = DispatchSemaphore(value: 0)
        var reachable = false
        URLSession.shared.dataTask(with: url) { _, response, _ in
            if let http = response as? HTTPURLResponse, http.statusCode == 200 { reachable = true }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 3)
        return reachable
    }

    /// Opens the sign-in page of a live gateway, so the wiring can be checked
    /// against a real deployment without typing anyone's credentials.
    func testLiveGatewayShowsLoginPage() throws {
        guard let url = ProcessInfo.processInfo.environment["HERMES_LIVE_URL"], !url.isEmpty else {
            throw XCTSkip("set HERMES_LIVE_URL to check a live gateway's login page")
        }
        app.terminate()
        app.launchArguments = ["-hermes.serverURL", url]
        app.launch()

        let signIn = app.buttons["登入 Hermes"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 45), "the app did not ask for a sign-in")
        shot("live-sign-in-required")
        signIn.tap()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["繼續", "Continue"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 15) {
                button.tap()
                break
            }
        }
        // The login page is rendered by the system auth sheet; give it time to
        // load, then capture whatever is on screen.
        sleep(10)
        shot("live-login-page")
    }

    /// A gateway that hides its gate still refuses scoped calls; the app has to
    /// land on the sign-in screen rather than leave 401 banners on every tab.
    func testRefusedSessionFallsBackToSignIn() throws {
        guard authGatewayReachable() else {
            throw XCTSkip("start the gated mock (MOCK_AUTH=1 MOCK_AUTH_HIDE=1 MOCK_PORT=8799)")
        }
        app.terminate()
        app.launchArguments = ["-hermes.serverURL", "http://127.0.0.1:8799", "-hermes.resetAuth", "1"]
        app.launch()

        let signIn = app.buttons["登入 Hermes"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 40), "a refused session did not return to the sign-in screen")
        shot("refused-session-sign-in")
    }

    // MARK: - Tests

    func testSignInWithBrowser() throws {
        // Opt-in: the login page lives in the system auth sheet, which this test
        // cannot type into. The flow is exercised by scripts/mock-gateway.py +
        // curl instead; this run only proves the app reaches the login page.
        guard authGatewayReachable(),
              ProcessInfo.processInfo.environment["HERMES_SIGNIN_E2E"] == "1"
        else {
            throw XCTSkip("set HERMES_SIGNIN_E2E=1 and run the gated mock on 8799")
        }
        app.terminate()
        app.launchArguments = ["-hermes.serverURL", "http://127.0.0.1:8799"]
        app.launch()

        let signIn = app.buttons["登入 Hermes"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 40), "the sign-in screen never appeared")
        shot("sign-in-required")
        signIn.tap()

        // iOS asks before handing a host to the system browser ("… wants to use
        // 127.0.0.1 to sign in"); the sheet never opens until that is allowed.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["繼續", "Continue"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 12) {
                button.tap()
                break
            }
        }

        // The gateway's own login page loads inside the system auth sheet, which
        // may be surfaced under the app or under the Safari view service.
        let web = app.webViews.firstMatch.exists
            ? app.webViews.firstMatch
            : XCUIApplication(bundleIdentifier: "com.apple.SafariViewService").webViews.firstMatch
        let user = web.textFields.firstMatch
        if !user.waitForExistence(timeout: 40) {
            shot("sign-in-no-page")
        }
        XCTAssertTrue(user.exists, "the login page never loaded")
        shot("sign-in-page")
        user.tap()
        user.typeText("demo")
        let password = web.secureTextFields.firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 10))
        password.tap()
        password.typeText("demo")
        web.buttons["登入"].firstMatch.tap()

        XCTAssertTrue(
            app.tabBars.firstMatch.waitForExistence(timeout: 45),
            "the app never came back signed in"
        )
        shot("sign-in-complete")
    }


    func testEveryTabRenders() {
        // iPadOS 26 draws the tabs in its own top chrome, which this test cannot
        // address by label without matching half the screen. The shell — five
        // tabs, a live model, the composer — is what this run proves there; the
        // tab-by-tab capture below runs on iPhone.
        guard app.tabBars.firstMatch.exists else {
            shot("tablet-shell")
            return
        }
        for tab in ["對話", "記錄", "檔案", "能力", "設定"] {
            openTab(tab)
            shot("tab-\(tab)")
        }
    }

    func testChatStreamsAReply() {
        openTab("對話")
        send("整理一下進度")
        // The mock streams a markdown answer with a code block.
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "已完成")).firstMatch
                .waitForExistence(timeout: 20),
            "the streamed reply never arrived"
        )

        // The answer delivered a file: the card is there with both actions,
        // and the tag that named it is not left in the prose. A drag puts the
        // keyboard away — it only leaves on a scroll — so the card is in reach.
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        from.press(forDuration: 0.05, thenDragTo: to)
        let download = app.buttons["下載"]
        XCTAssertTrue(download.waitForExistence(timeout: 10), "the delivered file has no card")
        XCTAssertTrue(app.buttons["開啟預覽"].exists, "the delivered file cannot be previewed")
        XCTAssertFalse(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "MEDIA:")).firstMatch.exists,
            "the MEDIA tag is still shown as text"
        )
        app.buttons["開啟預覽"].tap()
        let done = app.buttons["完成"]
        XCTAssertTrue(done.waitForExistence(timeout: 15), "the preview did not open")
        XCTAssertFalse(app.staticTexts["無法預覽"].exists, "the PDF preview failed")
        shot("file-preview")
        done.tap()
        // The sheet takes a moment to leave; a download tapped while it is
        // still on screen lands on the departing sheet.
        XCTAssertFalse(done.waitForExistence(timeout: 3))
        // A download hands the file to the share sheet.
        download.tap()
        let dismissShare = app.buttons.matching(NSPredicate(format: "label IN %@", ["關閉", "Close"])).firstMatch
        XCTAssertTrue(dismissShare.waitForExistence(timeout: 20), "downloading the file did not offer it")
        shot("file-share")
        dismissShare.tap()

        // The tool answered with a document. Its row says what the tool
        // produced, and opening it shows the text inside, not the JSON.
        app.swipeUp()
        let output = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "工具輸出")).firstMatch
        XCTAssertTrue(output.waitForExistence(timeout: 10), "the tool row has no output")
        XCTAssertTrue(
            output.label.contains("HermesModels.swift"),
            "the tool row does not say what the tool produced"
        )
        output.tap()
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "struct CronJob")).firstMatch
                .waitForExistence(timeout: 5),
            "opening the tool output shows no readable text"
        )
        shot("chat-streamed")
    }

    /// Stored tool rows read as tool calls, not as the JSON the gateway keeps
    /// them in — including a row whose call is not in the transcript.
    func testToolRowsReadAsTools() {
        openFixtureConversation()

        let terminal = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "terminal")).firstMatch
        XCTAssertTrue(terminal.waitForExistence(timeout: 10), "the tool call is not shown as a tool card")
        XCTAssertFalse(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "\"output\"")).firstMatch.exists,
            "a tool result is still printed as raw JSON"
        )

        let outputs = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "工具輸出"))
        XCTAssertTrue(outputs.element(boundBy: 0).waitForExistence(timeout: 10), "the terminal row has no output")
        outputs.element(boundBy: 0).tap()
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Unauthorized")).firstMatch
                .waitForExistence(timeout: 5),
            "the terminal output does not read as text"
        )

        // The row with no call of its own is still a tool card.
        app.swipeUp()
        XCTAssertTrue(
            outputs.element(boundBy: 1).waitForExistence(timeout: 10),
            "the tool row with no call is not shown as a tool"
        )
        outputs.element(boundBy: 1).tap()
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "待辦：補上測試")).firstMatch
                .waitForExistence(timeout: 5),
            "the tool row with no call shows no readable text"
        )
        XCTAssertFalse(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "\\n")).firstMatch.exists,
            "a tool result still shows escaped newlines"
        )
        shot("tool-rows")
    }

    /// The 圖片 row opens the photo picker, and an attached image reaches the
    /// gateway with the turn.
    func testImageAttachmentReachesTheGateway() throws {
        let server = ProcessInfo.processInfo.environment["HERMES_MOCK_URL"] ?? "http://127.0.0.1:8787"
        guard mockGatewayReachable(at: server) else {
            throw XCTSkip("start the mock gateway")
        }
        app.terminate()
        app.launchArguments = ["-hermes.serverURL", server]
        // A test cannot drive the system photo picker, so the app starts with
        // an image already attached.
        app.launchEnvironment = ["HERMES_TEST_PENDING_IMAGE": "1"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40))

        XCTAssertTrue(
            app.buttons["移除圖片"].waitForExistence(timeout: 10),
            "the attached image is not in the composer"
        )
        shot("composer-attachment")

        // No words: the image is the message.
        let send = app.buttons["送出"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        send.tap()
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "已收到 1 張圖片")).firstMatch
                .waitForExistence(timeout: 30),
            "the image never reached the gateway"
        )
        shot("chat-image-sent")
    }

    /// A file picked from the server's workspace rides along with the turn.
    func testFileAttachmentReachesTheGateway() {
        openTab("對話")
        app.buttons["附加檔案"].tap()
        // The Files tab carries the same name, so the row is matched by its
        // own subtitle.
        let file = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "從伺服器工作區挑選檔案")
        ).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 5), "the attachment sheet has no 檔案 row")
        file.tap()

        let report = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "report.pdf")).firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 10), "the workspace picker does not list the file")
        // The picker is still sliding up when its rows first appear; a tap
        // during that animation is lost.
        sleep(1)
        report.tap()
        XCTAssertTrue(app.buttons["移除檔案"].waitForExistence(timeout: 5), "the file is not in the composer")

        send("看一下這份報告")
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "已完成")).firstMatch
                .waitForExistence(timeout: 30),
            "the turn with a file attachment never ran"
        )
        // The mock counts only a file the gateway accepted, so this fails when
        // `file.attach` is never called or is refused.
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "已附加 1 個檔案")).firstMatch
                .waitForExistence(timeout: 30),
            "the file never reached the gateway"
        )
        XCTAssertFalse(app.buttons["移除檔案"].exists, "the attachment stayed in the composer after the send")
    }

    /// Tapping 圖片 opens the system photo picker.
    func testAttachmentSheetOpensThePhotoPicker() {
        openTab("對話")
        let attach = app.buttons["附加檔案"]
        XCTAssertTrue(attach.waitForExistence(timeout: 10), "the composer has no attachment button")
        attach.tap()

        let photo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "圖片")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5), "the attachment sheet has no 圖片 row")
        photo.tap()
        // The picker takes over: its own cancel button is the proof.
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15), "tapping 圖片 did not open the photo picker")
        shot("attachment-photo-picker")
        cancel.tap()
    }

    /// The history slides out from the leading edge, a conversation in it
    /// opens, and the control beside the input starts a new page.
    func testHistoryDrawer() {
        openTab("對話")
        let list = app.buttons["對話清單"]
        XCTAssertTrue(list.waitForExistence(timeout: 10), "the chat has no history button")
        list.tap()

        let close = app.buttons["關閉"]
        XCTAssertTrue(close.waitForExistence(timeout: 5), "the history drawer did not open")
        let row = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "把 Hermes desktop 移植到 iOS")
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the history does not list the earlier conversation")
        shot("chat-history-drawer")

        row.tap()
        XCTAssertTrue(
            app.staticTexts["幫我看一下例程列表為什麼是空的。"].waitForExistence(timeout: 10),
            "picking a conversation from the drawer did not open it"
        )
        XCTAssertFalse(close.waitForExistence(timeout: 2), "the drawer stayed open")

        let newPage = app.buttons["新增對話"]
        XCTAssertTrue(newPage.waitForExistence(timeout: 5), "there is no new-page control next to the input")
        newPage.tap()
        XCTAssertTrue(
            app.staticTexts["新對話"].waitForExistence(timeout: 5),
            "the chat did not return to a new conversation"
        )
        XCTAssertTrue(
            app.staticTexts["開始新的對話"].waitForExistence(timeout: 5),
            "the new conversation is not empty"
        )
        XCTAssertFalse(
            app.staticTexts["幫我看一下例程列表為什麼是空的。"].exists,
            "the conversation opened from the drawer is still on screen"
        )
        shot("chat-new-page")
    }

    /// Opens the mock's own first conversation from the list.
    ///
    /// It is found by search: the mock keeps every conversation a run creates,
    /// so the fixture can be far down the list.
    private func openFixtureConversation() {
        openTab("記錄")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "the list has no search field")
        search.tap()
        search.typeText("把 Hermes desktop")
        let row = app.staticTexts["把 Hermes desktop 移植到 iOS"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the mock's first session is not in the list")
        row.tap()
        sleep(2)
    }

    /// The subagent shelf above the composer.
    ///
    /// The frames arrive on their own channel, so the shelf is only there
    /// once the gateway has announced a run. The mock that sends them runs on
    /// its own port, so the other tests keep the plain composer.
    func testSubagentShelfAppears() throws {
        guard mockGatewayReachable(port: 8795) else {
            throw XCTSkip("start the mock gateway with MOCK_SUBAGENTS=1")
        }
        app.terminate()
        app.launchArguments = ["-hermes.serverURL", "http://127.0.0.1:8795", "-hermes.resetAuth", "1"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "the app never reached the shell")

        send("跑一個子代理看看")

        let shelf = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "個子代理")
        ).firstMatch
        XCTAssertTrue(shelf.waitForExistence(timeout: 20), "the subagent shelf never appeared")
        shot("chat-subagent-shelf")
    }

    /// A background process the gateway reports is not prose: it is its own
    /// expandable line.
    func testBackgroundProcessCardShows() throws {
        guard mockGatewayReachable(port: 8787) else {
            throw XCTSkip("start the mock gateway")
        }
        openFixtureConversation()

        let card = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "Background Process")
        ).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), "the background process card never appeared")
        shot("chat-background-process")

        // The card opens: the output is there to read.
        card.tap()
        let output = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "still part of the same process")
        ).firstMatch
        XCTAssertTrue(output.waitForExistence(timeout: 8), "the process output never appeared")
        shot("chat-background-process-open")
    }

    /// A Markdown table is a table, not a wall of pipes.
    func testMarkdownTableRenders() throws {
        guard mockGatewayReachable(port: 8787) else {
            throw XCTSkip("start the mock gateway")
        }
        openFixtureConversation()

        // The seeded transcript carries a table; a table that fell back to
        // plain text would still show the pipes.
        let cell = app.staticTexts["嚴重度"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 15), "the table header is not on screen")
        XCTAssertFalse(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "|---")).firstMatch.exists,
            "the table fell back to plain text"
        )
        shot("chat-markdown-table")
    }

    /// The conversations are grouped by age, and each group can be folded away.
    func testHistoryGroupsByAge() throws {
        guard mockGatewayReachable(port: 8787) else {
            throw XCTSkip("start the mock gateway")
        }
        app.terminate()
        app.launchArguments = ["-hermes.serverURL", "http://127.0.0.1:8787", "-hermes.resetAuth", "1"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "the app never reached the shell")

        let drawer = app.buttons["對話清單"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 10), "the chat has no conversation menu")
        drawer.tap()

        // The mock's conversations are a few minutes, a few hours, a day and
        // a month old, so they land in more than one titled group. Before the
        // fix every past conversation fell into "today" and the list had one
        // group. The newest run carries no title, the way the desktop's does
        // not, so only the older ones are counted here.
        let groups = historyGroupHeaders()
        XCTAssertTrue(groups.firstMatch.waitForExistence(timeout: 10), "the history has no age group")
        XCTAssertGreaterThan(groups.count, 1, "the history is still a single group")
        shot("history-groups")
    }

    /// A group of conversations can be folded away, and the header stays.
    func testHistoryGroupCollapses() throws {
        guard mockGatewayReachable(port: 8787) else {
            throw XCTSkip("start the mock gateway")
        }
        app.terminate()
        app.launchArguments = ["-hermes.serverURL", "http://127.0.0.1:8787", "-hermes.resetAuth", "1"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "the app never reached the shell")

        let drawer = app.buttons["對話清單"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 10), "the chat has no conversation menu")
        drawer.tap()

        // The whole list, not a search: one conversation on its own is the
        // untitled head, and a head has no header to tap.
        let group = historyGroupHeaders().firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 10), "the history has no age group")
        shot("history-group-open")

        // Folding a group away hides the conversations under it and keeps the
        // header. Counting the rows tells that happened, whichever group it
        // was.
        let before = conversationRowCount()
        XCTAssertGreaterThan(before, 0, "the history holds no conversations")

        group.tap()
        let folded = conversationRowCount()
        XCTAssertLessThan(folded, before, "folding the group away left its conversations on screen")
        XCTAssertTrue(historyGroupHeaders().firstMatch.exists, "the group header disappeared")
        shot("history-group-collapsed")

        // And it opens again.
        historyGroupHeaders().firstMatch.tap()
        XCTAssertEqual(
            conversationRowCount(),
            before,
            "unfolding the group did not bring its conversations back"
        )
    }

    /// The group headers in the list: the fixed titles plus the month ones
    /// ("11月", "2025年11月").
    private func historyGroupHeaders() -> XCUIElementQuery {
        app.buttons.matching(
            NSPredicate(
                format: "label IN %@ OR label MATCHES %@",
                Self.historyGroupTitles,
                "[0-9]{4}年[0-9]{1,2}月|[0-9]{1,2}月"
            )
        )
    }

    /// How many conversation rows the list holds, group headers left out.
    private func conversationRowCount() -> Int {
        app.buttons.matching(
            NSPredicate(
                format: "NOT (label IN %@ OR label MATCHES %@)",
                Self.historyGroupTitles,
                "[0-9]{4}年[0-9]{1,2}月|[0-9]{1,2}月"
            )
        ).count
    }

    /// The transcript follows a reply, but the reader can take over: scrolling
    /// up leaves the reply alone and raises the way back.
    func testTranscriptStopsFollowingWhenScrolledUp() throws {
        guard mockGatewayReachable(port: 8787) else {
            throw XCTSkip("start the mock gateway")
        }
        openFixtureConversation()

        // The conversation is longer than the screen, so there is something to
        // scroll away from.
        app.swipeUp()
        app.swipeUp()
        sleep(1)

        let jump = app.buttons["回到最新訊息"]
        XCTAssertTrue(jump.waitForExistence(timeout: 8), "scrolling up did not raise the way back to the latest")
        shot("chat-scrolled-up")

        // Tapping it returns to the bottom and re-arms the follow.
        jump.tap()
        XCTAssertFalse(
            app.buttons["回到最新訊息"].waitForExistence(timeout: 2),
            "the way back to the latest stayed up after tapping it"
        )
    }

    /// An existing conversation takes a new turn: the gateway resumes it under
    /// its stored key and the turn runs under the id it hands back.
    func testResumedSessionStreamsAReply() {
        openFixtureConversation()

        send("失敗")
        // A turn only the resumed conversation can produce: the mock ends this
        // one with its own words, so the reply cannot be an older one.
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "上游逾時")).firstMatch
                .waitForExistence(timeout: 20),
            "the resumed conversation never ran the turn"
        )
        shot("chat-resumed")
    }

    /// Once a conversation is open there has to be a way back to a new one.
    func testNewChatFromAnOpenConversation() {
        openFixtureConversation()
        let firstWords = "幫我看一下例程列表為什麼是空的。"
        XCTAssertTrue(
            app.staticTexts[firstWords].waitForExistence(timeout: 10),
            "the conversation did not open"
        )

        let list = app.buttons["對話清單"]
        XCTAssertTrue(list.waitForExistence(timeout: 5), "the chat has no conversation menu")
        list.tap()
        let newChat = app.buttons["新對話"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 5), "the conversation menu has no 新對話")
        newChat.tap()

        XCTAssertTrue(
            app.staticTexts["新對話"].waitForExistence(timeout: 5),
            "the chat did not return to a new conversation"
        )
        XCTAssertFalse(
            app.staticTexts[firstWords].exists,
            "the old transcript is still on screen"
        )
        shot("chat-new")
    }

    /// A failed turn explains itself. The gateway reports a session-level
    /// `error` first and the reason in the completion; a client that stops
    /// listening at the error shows neither.
    func testFailedTurnShowsTheReason() {
        openTab("對話")
        send("失敗")
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "上游逾時")).firstMatch
                .waitForExistence(timeout: 20),
            "a failed turn did not show why it failed"
        )
        shot("chat-failed-turn")
    }

    func testApprovalSheetAnswers() {
        openTab("對話")
        send("需要核准")
        let approve = app.buttons["核准"]
        XCTAssertTrue(approve.waitForExistence(timeout: 20), "the approval sheet never appeared")
        shot("approval-sheet")
        approve.tap()
        // The turn only carries on if the decision reached the gateway.
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "已完成")).firstMatch
                .waitForExistence(timeout: 20),
            "the turn did not continue after the approval"
        )
        shot("approval-answered")
    }

    func testClarifySheetAnswers() {
        openTab("對話")
        send("需要澄清")
        let question = app.staticTexts["要部署到哪個環境？"]
        XCTAssertTrue(question.waitForExistence(timeout: 20), "the clarify sheet never appeared")
        shot("clarify-sheet")
        // A choice carries "選項 A：staging", so match on the choice text.
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "staging")).firstMatch.tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "是")).firstMatch.tap()
        // The answers only leave the sheet on confirm.
        let confirm = app.buttons["送出答案"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the clarify sheet has no confirm button")
        XCTAssertTrue(confirm.isEnabled, "the confirm button is disabled with answers given")
        confirm.tap()
        // The answers unblock the turn only if every question was locked.
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "已完成")).firstMatch
                .waitForExistence(timeout: 20),
            "the turn did not continue after the clarify"
        )
        shot("clarify-answered")
    }

    /// An agent can be filed under a section the user makes, and a collapsed
    /// section really hides its agents.
    func testAgentSections() {
        // Sections are kept on the device, so this run starts from an empty
        // store and leaves it empty.
        app.terminate()
        app.launchArguments = ["-hermes.serverURL", "http://127.0.0.1:8787", "-hermes.resetAgentSections", "1"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40))

        openTab("能力")
        let agents = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "代理")).firstMatch
        XCTAssertTrue(agents.waitForExistence(timeout: 8), "no 代理 row in the capability hub")
        agents.tap()
        sleep(2)

        let add = app.buttons["新增"]
        XCTAssertTrue(add.waitForExistence(timeout: 8), "the agents screen has no add menu")
        add.tap()
        let newSection = app.buttons["新增 Section"]
        XCTAssertTrue(newSection.waitForExistence(timeout: 5), "the add menu has no 新增 Section")
        newSection.tap()

        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the new-section alert did not open")
        field.typeText("待辦")
        app.alerts.buttons["建立"].tap()

        let header = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "待辦")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 5), "the new section did not appear")
        shot("agent-section-created")

        // File an agent under it: long-press the row, pick the section. The row's
        // label opens with the avatar's initial, so the title is matched inside.
        let agent = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "研究代理")).firstMatch
        XCTAssertTrue(agent.waitForExistence(timeout: 5), "the mock's research agent is not listed")
        agent.press(forDuration: 1.2)
        let move = app.buttons["移到 Section"]
        XCTAssertTrue(move.waitForExistence(timeout: 5), "an agent cannot be moved to a section")
        move.tap()
        let target = app.buttons["待辦"]
        XCTAssertTrue(target.waitForExistence(timeout: 5), "the section picker did not list the new section")
        target.tap()
        sleep(1)
        shot("agent-section-assigned")

        // Collapsing has to hide the rows, not only turn the chevron.
        let collapsedHeader = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "待辦")).firstMatch
        XCTAssertTrue(collapsedHeader.waitForExistence(timeout: 5))
        collapsedHeader.tap()
        XCTAssertTrue(
            app.staticTexts["已收合（1 個代理）"].waitForExistence(timeout: 5),
            "the collapsed section does not report the agent it holds"
        )
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "研究代理")).firstMatch.exists,
            "the agent is still listed under a collapsed section"
        )
        shot("agent-section-collapsed")

        // The section's own actions: rename, then delete so the run leaves none
        // behind (sections live on the device).
        let actions = app.buttons["Section 動作"]
        XCTAssertTrue(actions.waitForExistence(timeout: 5), "a section has no menu of its own")
        actions.tap()
        app.buttons["重新命名 Section"].tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5), "the rename alert did not open")
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2))
        name.typeText("本週")
        app.alerts.buttons["儲存"].tap()
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "本週")).firstMatch
                .waitForExistence(timeout: 5),
            "the section was not renamed"
        )
        shot("agent-section-renamed")

        actions.tap()
        let remove = app.buttons["刪除 Section"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "a section cannot be deleted")
        remove.tap()
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "本週")).firstMatch
                .waitForExistence(timeout: 3),
            "the section was not deleted"
        )
    }

    func testSessionsListAndDetail() {
        openTab("記錄")
        shot("sessions-list")
        // The mock keeps every conversation the run creates, so the fixture is
        // found by search rather than by scrolling.
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "the list has no search field")
        search.tap()
        search.typeText("把 Hermes desktop")
        XCTAssertTrue(
            app.staticTexts["把 Hermes desktop 移植到 iOS"].firstMatch.waitForExistence(timeout: 10),
            "the mock's first session is not in the list"
        )
        visit("把 Hermes desktop 移植到 iOS", as: "session-detail")
    }

    func testCapabilitiesHubAndScreens() {
        openTab("能力")
        shot("capabilities-hub")
        for (title, name) in [
            ("技能", "skills"),
            ("工具集", "toolsets"),
            ("MCP 伺服器", "mcp"),
            ("代理", "agents"),
            ("連接器", "connectors"),
            ("外掛", "plugins"),
            ("技能市集", "catalog"),
            ("例程", "routines"),
            ("訊息平台", "messaging"),
            ("Webhooks", "webhooks"),
            ("收件匣", "inbox"),
            ("記憶圖譜", "starmap"),
            ("指令中心", "command-center"),
        ] {
            visit(title, as: "capability-\(name)")
        }
    }

    func testFilesSections() {
        openTab("檔案")
        let control = app.segmentedControls.firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 5), "the workspace segmented control is missing")
        for section in ["專案", "變更", "終端", "素材"] {
            let button = control.buttons[section]
            if button.exists {
                button.tap()
                sleep(2)
            }
            if section == "終端" {
                // The transcript follows a conversation; open the recent one so
                // the run list has something to render.
                let open = app.buttons["開啟最近的對話"]
                if open.waitForExistence(timeout: 5) {
                    open.tap()
                    sleep(3)
                }
            }
            shot("files-\(section)")
        }
    }

    /// The element that carries `title` in its label, whatever kind of
    /// control it is: a hub row is a link, a filter chip is a button, a
    /// section label is a plain text.
    private func element(with title: String) -> XCUIElement {
        let exact = NSPredicate(format: "label == %@", title)
        for candidate in [app.buttons.matching(exact).firstMatch, app.links.matching(exact).firstMatch, app.staticTexts.matching(exact).firstMatch] {
            if candidate.exists { return candidate }
        }
        // A row that carries a title and a subtitle is labelled with both, so
        // the title is the beginning of the label rather than the whole of
        // it. A substring match would pick up another row's subtitle.
        let begins = NSPredicate(format: "label BEGINSWITH %@", title)
        for candidate in [app.buttons.matching(begins).firstMatch, app.links.matching(begins).firstMatch] {
            if candidate.exists { return candidate }
        }
        return app.staticTexts.matching(exact).firstMatch
    }

    /// The list can reach every profile and the archived conversations on
    /// their own — the desktop's archived view is a store of its own, and
    /// the phone keeps that split.
    func testSessionScopeShowsArchivedConversations() throws {
        guard mockGatewayReachable(port: 8787) else {
            throw XCTSkip("start the mock gateway")
        }
        openTab("記錄")

        let archived = app.buttons["已封存"].firstMatch
        XCTAssertTrue(archived.waitForExistence(timeout: 10), "the list has no scope chips")
        archived.tap()

        // The mock keeps one archived conversation ("研究 SwiftUI 動畫曲線"),
        // and it is the only one the archived scope answers with.
        let row = app.staticTexts["研究 SwiftUI 動畫曲線"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the archived conversation never showed up")
        shot("sessions-archived-scope")
    }

    /// The sort the desktop's sidebar offers, ranked on screen.
    func testSessionOrderingMenuOffersTheDesktopOrders() throws {
        guard mockGatewayReachable(port: 8787) else {
            throw XCTSkip("start the mock gateway")
        }
        openTab("記錄")

        let more = app.buttons["更多動作"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), "the list has no more menu")
        more.tap()

        let sort = app.buttons["排序"].firstMatch
        XCTAssertTrue(sort.waitForExistence(timeout: 5), "the menu has no sort entry")
        sort.tap()

        for title in ["最近活動", "建立時間", "執行狀態", "詞元數", "花費"] {
            XCTAssertTrue(
                app.buttons[title].firstMatch.waitForExistence(timeout: 5),
                "the sort menu has no \(title)"
            )
        }
        shot("sessions-ordering-menu")
    }

    /// The filter panel: the desktop's filter menu as one sheet.
    ///
    /// The panel decides which readouts a row carries, which conversations
    /// the list keeps, and whether the archived ones show — the desktop's
    /// filter dropdown (apps/desktop/src/app/chat/sidebar/filter-menu.tsx)
    /// in a form a phone can hold. The wording is the desktop's own
    /// Traditional Chinese (i18n/zh-hant_chrome.ts, `sidebar.filter`).
    func testFilterPanelOffersTheDesktopKnobs() throws {
        guard mockGatewayReachable(port: 8787) else {
            throw XCTSkip("start the mock gateway")
        }
        openTab("記錄")

        let filter = app.buttons["篩選與顯示"].firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 10), "the list has no filter button")
        filter.tap()

        // The row fields. The preview is a card line: the desktop does not
        // offer the field while the rows are one-line
        // (apps/desktop/src/app/chat/sidebar/filter-menu.tsx:221-232), and
        // the phone ships the one-line rows.
        XCTAssertTrue(
            app.staticTexts["顯示"].firstMatch.waitForExistence(timeout: 5),
            "the panel has no row-field section"
        )
        for title in ["已更新", "詞元數", "費用", "設定檔"] {
            XCTAssertTrue(
                app.buttons[title].firstMatch.waitForExistence(timeout: 5),
                "the panel has no \(title) field"
            )
        }
        XCTAssertFalse(
            app.buttons["預覽"].firstMatch.exists,
            "the preview is offered while the rows are one-line"
        )
        shot("sessions-filter-fields")

        // The inbox-style card is the only shape with room for the preview,
        // so turning it on brings the field back.
        let cardStyle = app.switches
            .matching(NSPredicate(format: "label CONTAINS %@", "收件匣樣式"))
            .firstMatch
        XCTAssertTrue(cardStyle.waitForExistence(timeout: 5), "the panel has no inbox-style switch")
        cardStyle.tap()
        XCTAssertTrue(
            app.buttons["預覽"].firstMatch.waitForExistence(timeout: 5),
            "the preview did not come back with the inbox style"
        )
        shot("sessions-filter-card-style")
        cardStyle.tap()
        sleep(1)
        XCTAssertFalse(
            app.buttons["預覽"].firstMatch.exists,
            "the preview stayed with the one-line rows"
        )

        // The status buckets. The phone has no source for the desktop's
        // needs-input bucket, so four of the five are here.
        XCTAssertTrue(
            app.staticTexts["狀態"].firstMatch.waitForExistence(timeout: 5),
            "the panel has no status section"
        )
        for title in ["運作中", "未讀", "草稿", "閒置"] {
            XCTAssertTrue(
                app.buttons[title].firstMatch.waitForExistence(timeout: 5),
                "the panel has no \(title) bucket"
            )
        }

        // The pull-request buckets, and the archived switch.
        XCTAssertTrue(
            app.staticTexts["提取請求"].firstMatch.waitForExistence(timeout: 5),
            "the panel has no pull-request section"
        )
        XCTAssertTrue(
            app.switches.matching(NSPredicate(format: "label CONTAINS %@", "已封存")).firstMatch
                .waitForExistence(timeout: 5),
            "the panel has no archived switch"
        )
        shot("sessions-filter-panel")

        // A bucket toggles: the mark flips, and comes back.
        let draft = app.buttons["草稿"].firstMatch
        let before = draft.value as? String
        draft.tap()
        XCTAssertNotEqual(draft.value as? String, before, "the bucket did not change")
        draft.tap()
        XCTAssertEqual(draft.value as? String, before, "the bucket did not come back")

        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(
            app.staticTexts["把 Hermes desktop 移植到 iOS"].firstMatch.waitForExistence(timeout: 10),
            "the list is gone after the panel closed"
        )
        shot("sessions-filter-closed")
    }

    /// The find bar looks inside the conversation being read — the desktop's
    /// find-in-page, scoped to the chat the reader is on
    /// (apps/desktop/src/lib/find-in-page-scope.ts).
    func testTranscriptFindScopesToTheOpenConversation() throws {
        guard mockGatewayReachable(port: 8787) else {
            throw XCTSkip("start the mock gateway")
        }
        openTab("對話")
        send("整理一下進度")
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "已完成")).firstMatch
                .waitForExistence(timeout: 20),
            "the streamed reply never arrived"
        )

        let find = app.buttons["在對話裡搜尋"]
        XCTAssertTrue(find.waitForExistence(timeout: 5), "the chat has no find button")
        find.tap()

        let field = app.textFields["在這場對話裡搜尋"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the find bar did not open")
        field.tap()
        // The mock's answer says 「我先把目前的進度整理一下」, so the words are
        // in the reply and in the question.
        field.typeText("進度")

        let count = app.staticTexts
            .matching(NSPredicate(format: "label MATCHES %@", "^[0-9]+/[0-9]+$"))
            .firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 10), "the find bar counts no match")
        XCTAssertTrue(
            app.buttons["下一個"].exists,
            "the find bar cannot step to the next match"
        )
        shot("chat-find-in-page")

        app.buttons["關閉搜尋"].firstMatch.tap()
        // The sheet takes a moment to leave; a check that does not wait
        // would read the leaving sheet as a bar that stayed open.
        XCTAssertFalse(
            app.textFields["在這場對話裡搜尋"].waitForExistence(timeout: 3),
            "the find bar stayed open after it was closed"
        )
    }

    /// The new conversation names its own model and folder before the first
    /// message — the desktop's fresh-chat options.
    func testNewSessionOptionsPickModelAndFolder() throws {
        guard mockGatewayReachable(port: 8787) else {
            throw XCTSkip("start the mock gateway")
        }
        openTab("對話")

        let newChat = app.buttons["新增對話"].firstMatch
        XCTAssertTrue(newChat.waitForExistence(timeout: 5), "the composer has no new-chat button")
        newChat.tap()

        XCTAssertTrue(
            app.staticTexts["模型"].firstMatch.waitForExistence(timeout: 5),
            "the options sheet has no model section"
        )
        XCTAssertTrue(
            app.staticTexts["工作目錄"].firstMatch.waitForExistence(timeout: 5),
            "the options sheet has no working-directory section"
        )
        XCTAssertTrue(
            app.buttons["沿用預設工作目錄"].firstMatch.waitForExistence(timeout: 5),
            "the options sheet does not offer the remembered folder"
        )
        shot("new-session-options")

        app.buttons["取消"].firstMatch.tap()
        // The sheet takes a moment to leave.
        XCTAssertFalse(
            app.staticTexts["工作目錄"].firstMatch.waitForExistence(timeout: 3),
            "the options sheet stayed open after it was cancelled"
        )
    }

    /// The diagnostics upload asks before anything leaves the machine.
    func testDebugShareAsksForConsent() throws {
        guard mockGatewayReachable(port: 8787) else {
            throw XCTSkip("start the mock gateway")
        }
        openTab("能力")

        let hub = element(with: "指令中心")
        XCTAssertTrue(hub.waitForExistence(timeout: 10), "the hub has no command centre")
        hub.tap()

        let maintenance = app.buttons["維護"].firstMatch
        XCTAssertTrue(maintenance.waitForExistence(timeout: 8), "the command centre has no maintenance panel")
        maintenance.tap()

        let share = app.buttons["分享診斷資料"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 8), "the maintenance panel has no diagnostics upload")
        share.tap()

        let consent = app.alerts.firstMatch
        XCTAssertTrue(consent.waitForExistence(timeout: 8), "the upload asked for no consent")
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "6 小時後自動刪除")).firstMatch.exists,
            "the consent did not say how long the paste lives"
        )
        shot("command-centre-debug-share-consent")

        // Nothing leaves the machine without the consent.
        let cancel = consent.buttons["取消"]
        if cancel.exists { cancel.tap() }
    }

    /// The Mixture-of-Agents editor is reachable from the model screen.
    func testMoAEditorOpens() throws {
        guard mockGatewayReachable(port: 8787) else {
            throw XCTSkip("start the mock gateway")
        }
        openTab("設定")

        let model = element(with: "模型")
        XCTAssertTrue(model.waitForExistence(timeout: 10), "the settings screen has no model page")
        model.tap()

        let entry = element(with: "混合代理")
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "the model screen has no Mixture-of-Agents entry")
        entry.tap()

        XCTAssertTrue(
            app.staticTexts["彙整模型"].firstMatch.waitForExistence(timeout: 8),
            "the Mixture-of-Agents editor did not open"
        )
        shot("settings-moa-editor")
    }

    func testSettingsScreens() {
        openTab("設定")
        shot("settings-home")
        // The row titles come from the settings screen itself; a row that is not
        // there is reported by its screenshot rather than failing the run.
        for (title, name) in [
            ("連線", "connection"),
            ("外觀", "appearance"),
            ("模型", "model"),
            ("供應商", "providers"),
            ("語音", "voice"),
            ("記憶", "memory"),
            ("委派", "delegation"),
            ("外掛", "plugins"),
            ("用量", "billing"),
            ("進階", "advanced"),
            ("診斷", "diagnostics"),
            ("關於", "about"),
        ] {
            visit(title, as: "settings-\(name)", timeout: 4)
        }
    }
}
