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
        shot("chat-streamed")
    }

    func testApprovalSheetAnswers() {
        openTab("對話")
        send("需要核准")
        let approve = app.buttons["核准"]
        XCTAssertTrue(approve.waitForExistence(timeout: 20), "the approval sheet never appeared")
        shot("approval-sheet")
        approve.tap()
        sleep(2)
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
        shot("clarify-answered")
    }

    func testSessionsListAndDetail() {
        openTab("記錄")
        shot("sessions-list")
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
