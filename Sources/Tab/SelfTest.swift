import SwiftUI
import AppKit
import MachO
import Carbon.HIToolbox
import Security

/// `TAB --self-test` checks the parts most likely to break, without the network
/// and without changing any saved settings. make_dmg.sh runs it on every build
/// and stops if anything fails, so a broken app never reaches the DMG.
@MainActor
enum SelfTest {
    private static var failures: [String] = []
    private static var passed = 0

    private static func check(_ name: String, _ ok: @autoclosure () -> Bool) {
        if ok() { passed += 1; print("  ok    \(name)") }
        else { failures.append(name); print("  FAIL  \(name)") }
    }

    static func run() -> Bool {
        print("TAB self-test")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        // The current macOS design (Liquid Glass) only applies when the app records the SDK it was built with.
        if ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)) {
            check("Built with the current macOS SDK (Liquid Glass on)", (linkedSDKMajor() ?? 0) >= 26)
        }

        // Reading usage from each service's reply.
        let claudeReply: [String: Any] = ["five_hour": ["utilization": 40, "resets_at": "2030-01-01T10:00:00Z"] as [String: Any],
                                          "seven_day": ["utilization": 75.5] as [String: Any]]
        let claude = ClaudeProvider.parse(claudeReply)
        check("Claude reply gives 2 limits", claude.count == 2)
        check("Claude 40% used = 60% left", abs((claude.first?.percentLeft ?? 0) - 60) < 0.01)
        check("Claude short limit first", claude.first?.kind == .short && claude.last?.kind == .long)

        let codexReply: [String: Any] = ["primary": ["used_percent": 20, "window_minutes": 300, "resets_in_seconds": 600] as [String: Any],
                                         "secondary": ["used_percent": 90, "window_minutes": 10080] as [String: Any]]
        let codex = CodexProvider.limits(from: codexReply, base: Date())
        check("Codex reply gives 5 hours and Week", codex.map(\.label) == ["5 hours", "Week"])
        check("Codex 90% used = 10% left", abs((codex.last?.percentLeft ?? 0) - 10) < 0.01)
        check("Codex reset time computed", codex.first?.resetsAt != nil)

        // The plan each service already reports (v5). Undocumented fields: odd values give nil.
        let profileReply: [String: Any] = ["account": ["email": "maya@brightpixel.co", "has_claude_max": true] as [String: Any],
                                           "organization": ["rate_limit_tier": "default_claude_max_20x", "organization_type": "claude_max"]]
        let profile = ClaudeProvider.parseProfile(profileReply)
        check("Claude profile gives the email and the rate limit tier", profile.email == "maya@brightpixel.co" && profile.plan == "default_claude_max_20x")
        check("Claude profile falls back to the organization type, then the account flags",
              ClaudeProvider.parseProfile(["organization": ["organization_type": "claude_pro"]]).plan == "claude_pro"
              && ClaudeProvider.parseProfile(["account": ["has_claude_max": true]]).plan == "claude_max"
              && ClaudeProvider.parseProfile(["account": ["has_claude_pro": true, "has_claude_max": false]]).plan == "claude_pro"
              && ClaudeProvider.parseProfile(["organization": ["rate_limit_tier": 5]]).plan == nil
              && ClaudeProvider.parseProfile(["organization": ["rate_limit_tier": "max <script>"]]).plan == nil
              && ClaudeProvider.parseProfile([:]).plan == nil)
        check("Claude Code's credential gives its plan",
              ClaudeProvider.codePlan(["claudeAiOauth": ["accessToken": "x", "rateLimitTier": "default_claude_max_5x", "subscriptionType": "max"]]) == "default_claude_max_5x"
              && ClaudeProvider.codePlan(["claudeAiOauth": ["subscriptionType": "pro"]]) == "pro"
              && ClaudeProvider.codePlan(["claudeAiOauth": ["subscriptionType": NSNull()]]) == nil)
        let whamReply: [String: Any] = ["plan_type": "prolite", "rate_limit": ["primary_window": ["used_percent": 3, "limit_window_seconds": 18000] as [String: Any]]]
        check("ChatGPT usage reply gives plan_type", CodexProvider.plan(usage: whamReply) == "prolite"
              && CodexProvider.plan(usage: ["plan_type": ["x": 1]]) == nil && CodexProvider.plan(usage: [:]) == nil)
        check("ChatGPT id token gives chatgpt_plan_type",
              CodexProvider.plan(claims: ["https://api.openai.com/auth": ["chatgpt_plan_type": "Plus"]]) == "plus" && CodexProvider.plan(claims: nil) == nil)
        let cursorReply: [String: Any] = ["totalPercentUsed": 30, "billingCycleEnd": "1893456000000"]
        let cursor = CursorProvider.parse(cursorReply)
        check("Cursor reply gives 70% left", abs((cursor?.first?.percentLeft ?? 0) - 70) < 0.01)
        // Token "header.payload.sig" whose payload is {"sub":"auth0|user_123"}
        check("Cursor account id from sign-in", CursorProvider.userID(fromToken: "e30.eyJzdWIiOiJhdXRoMHx1c2VyXzEyMyJ9.x") == "user_123")
        check("Cursor website reply", abs((CursorProvider.parse(["individualUsage": ["plan": ["totalPercentUsed": 40] as [String: Any]] as [String: Any]] as [String: Any])?.first?.percentLeft ?? 0) - 60) < 0.01)
        check("Cursor spend/limit fallback", CursorProvider.parse(["totalSpend": 5, "limit": 20] as [String: Any])?.first.map { abs($0.percentLeft - 75) < 0.01 } ?? false)
        check("Gemini lowest bucket wins", abs((GeminiProvider.parse(["buckets": [["remainingFraction": 0.8], ["remainingFraction": 0.25]] as [[String: Any]]] as [String: Any])?.first?.percentLeft ?? 0) - 25) < 0.01)
        let grokCredits: [String: Any] = ["config": ["creditUsagePercent": 40.0,
            "currentPeriod": ["type": "USAGE_PERIOD_TYPE_WEEKLY", "end": "2030-01-08T04:01:09+00:00"] as [String: Any]] as [String: Any]]
        check("Grok weekly pool 60% left", abs((GrokProvider.parse(grokCredits)?.first?.percentLeft ?? 0) - 60) < 0.01)
        let grokZero: [String: Any] = ["config": ["currentPeriod": ["type": "USAGE_PERIOD_TYPE_WEEKLY"] as [String: Any]] as [String: Any]]
        check("Grok 0% used (number left out) = 100% left", GrokProvider.parse(grokZero)?.first?.percentLeft == 100)
        check("Grok Bot 30% used", abs((GrokBotProvider.parse(["usagePercent": 30, "nextResetTimestampUtc": "2030-01-08T00:00:00Z"] as [String: Any])?.first?.percentLeft ?? 0) - 70) < 0.01)
        check("Grok Bot 0% used (number left out)", GrokBotProvider.parse(["currentPeriodStart": "2030-01-01T00:00:00Z"] as [String: Any])?.first?.percentLeft == 100)
        check("Cursor 0% used (number left out) = 100% left", CursorProvider.parse(["planUsage": ["limit": 2000] as [String: Any]] as [String: Any])?.first?.percentLeft == 100)
        check("Codex 0% used (number left out)", CodexProvider.limits(from: ["primary": ["window_minutes": 300] as [String: Any]] as [String: Any], base: Date()).first?.percentLeft == 100)
        check("Sign-in token expiry read", JWT.expiresSoon("e30.eyJleHAiOjF9.x") && !JWT.expiresSoon("e30.eyJleHAiOjk5OTk5OTk5OTl9.x"))
        let copilotReply: [String: Any] = ["quota_reset_date": "2030-02-01",
            "quota_snapshots": ["premium_interactions": ["percent_remaining": 35.5, "entitlement": 300] as [String: Any]] as [String: Any]]
        check("Copilot premium requests 35.5% left", abs((CopilotProvider.parse(copilotReply)?.first?.percentLeft ?? 0) - 35.5) < 0.01)
        check("GitHub CLI token found in hosts.yml", CopilotProvider.ghToken(fromHostsYAML: "github.com:\n    user: me\n    oauth_token: fake-token-abc\nother.com:\n    oauth_token: no\n") == "fake-token-abc")
        let zedFree: [String: Any] = ["plan": ["plan_v3": "zed_free", "has_overdue_invoices": false,
            "subscription_period": ["started_at": "2030-01-01T00:00:00Z", "ended_at": "2030-02-01T00:00:00Z"] as [String: Any],
            "usage": ["edit_predictions": ["used": 1500, "limit": 2000] as [String: Any]] as [String: Any]] as [String: Any]]
        let zedPro: [String: Any] = ["plan": ["plan_v3": "zed_pro",
            "usage": ["edit_predictions": ["used": 90, "limit": "unlimited"] as [String: Any]] as [String: Any]] as [String: Any]]
        let zedFreeLeft = ZedProvider.parse(zedFree)?.first
        check("Zed edit predictions 25% left, resets with the billing period",
              abs((zedFreeLeft?.percentLeft ?? 0) - 25) < 0.01 && zedFreeLeft?.resetsAt == J.date("2030-02-01T00:00:00Z")
              && ZedProvider.parse(zedPro)?.first?.percentLeft == 100)
        check("Zed sign-in header is \"<user id> <token>\" and refuses odd values",
              ZedProvider.header(user: "12345", token: "fake-token") == "12345 fake-token"
              && ZedProvider.header(user: "me@x", token: "fake") == nil && ZedProvider.header(user: "1", token: "a b\nc") == nil)
        check("Zed reply without its usage is rejected", ZedProvider.parse(["plan": ["plan_v3": "zed_free"] as [String: Any]] as [String: Any]) == nil
              && ZedProvider.parse(["plan": ["usage": ["edit_predictions": ["used": 1, "limit": 0] as [String: Any]] as [String: Any]] as [String: Any]] as [String: Any]) == nil)
        // Gemini app limits through TAB's own Google sign-in (AK, 2026-11-06).
        let gemReply = #")]}' [{"data":{"viewer":{"rpcs":{"getUsageInfo":{"pools":[{"poolType":"GXU_FIVE_HOURLY","percentageUsed":0.25,"gxu":{"windowRefreshesAt":"2026-11-07T01:00:00Z"}},{"poolType":"GXU_WEEKLY","percentageUsed":0.6}]}}}}}]"#
        let gem = GeminiAuth.parse(gemReply)
        check("Gemini app shows 75% of its 5 hours and 40% of its week left",
              gem?.signedOut == false && gem?.limits.count == 2
              && gem?.limits.first.map { $0.kind == .short && abs($0.percentLeft - 75) < 0.01 && $0.resetsAt != nil } == true
              && gem?.limits.last.map { $0.kind == .long && abs($0.percentLeft - 40) < 0.01 } == true)
        check("Gemini notices a signed-out reply and rejects odd ones",
              GeminiAuth.parse(#")]}'[{"data":{"viewer":null}}]"#)?.signedOut == true
              && GeminiAuth.parse("<html>sign in</html>")?.signedOut == true
              && GeminiAuth.parse(#"[{"data":{"viewer":{"rpcs":{}}}}]"#) == nil && GeminiAuth.parse("x") == nil)
        let gemCookies = [HTTPCookie(properties: [.name: "SID", .value: "abc", .domain: ".google.com", .path: "/"])!,
                          HTTPCookie(properties: [.name: "OTHER", .value: "x", .domain: ".example.com", .path: "/"])!,
                          HTTPCookie(properties: [.name: "BAD", .value: "a b", .domain: ".google.com", .path: "/"])!]
        let kept = GeminiAuth.keep(gemCookies)
        let merged = GeminiAuth.merge(kept, [.init(name: "SID", value: "new", domain: ".google.com", path: "/", expires: nil)])
        check("Gemini keeps only google.com cookies, safe for a header, and takes Google's refreshed ones",
              kept.map(\.name) == ["SID"] && GeminiAuth.header(kept) == "SID=abc" && GeminiAuth.header(merged) == "SID=new"
              && GeminiAuth.header([]) == nil && GeminiAuth.usageURL.host == "gemini.google.com"
              && GeminiAuth.merge(kept, [.init(name: "SID", value: "x", domain: ".google.com", path: "/", expires: Date().addingTimeInterval(-1))]).isEmpty
              && GeminiAuth.header([.init(name: "SID", value: "old", domain: ".google.com", path: "/", expires: Date().addingTimeInterval(-60))]) == nil)
        check("Unknown reply is rejected, not shown as 0%", CursorProvider.parse(["something": 1] as [String: Any]) == nil && GrokProvider.parse([String: Any]()) == nil && GrokBotProvider.parse("x") == nil)

        // Codex's local session file.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tab-selftest-\(UUID().uuidString).jsonl")
        let line = #"{"timestamp":"2030-01-01T10:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":12.5,"window_minutes":300,"resets_in_seconds":60},"secondary":{"used_percent":40,"window_minutes":10080}}}}"#
        try? ("{\"type\":\"other\"}\n" + line + "\n").write(to: tmp, atomically: true, encoding: .utf8)
        let local = CodexLocal.read(tmp)
        check("Codex session file is read", local?.limits.count == 2)
        check("Codex session value correct", abs((local?.limits.first?.percentLeft ?? 0) - 87.5) < 0.01)
        try? FileManager.default.removeItem(at: tmp)

        // Small helpers.
        check("Dates in seconds and ms", J.date(1893456000.0) == J.date(1893456000000.0))
        check("ISO dates", J.date("2030-01-01T10:00:00.123Z") != nil)
        let wk = UsageLimit(kind: .long, label: "Week", percentLeft: 50, resetsAt: nil)
        let mo = UsageLimit(kind: .only, label: "Month", percentLeft: 50, resetsAt: nil)
        let se = UsageLimit(kind: .short, label: "5 hours", percentLeft: 50, resetsAt: nil)
        let tabs = Store.preview(apps: ["claude": 20, "cursor": 70], threshold: 25, mode: .monthly)
        let monthlyApps = tabs.tabApps
        tabs.showTipTab()   // Claude is low on its session limit, which isn't on Monthly
        let jumped = tabs.mode
        check("Each tab lists only apps with that limit, and a warning opens its tab",
              monthlyApps == ["cursor"] && jumped == .session && tabs.tabApps == ["claude"])
        let noNumbers = Store.preview(apps: ["claude": 60])
        noNumbers.connected.append("copilot")
        let byTab = WatchMode.allCases.map { m -> [String] in noNumbers.mode = m; return noNumbers.tabApps }
        check("An app with no numbers yet shows only on the tabs its kind of limit belongs to",
              byTab[0] == ["claude"] && byTab[1] == ["claude"] && byTab[2] == ["copilot"]
              && Catalog.kinds("cursor") == [.monthly] && Catalog.kinds("claude") == [.session, .weekly])
        check("Tabs match their period", WatchMode.session.matches(se) && WatchMode.weekly.matches(wk) && WatchMode.monthly.matches(mo)
              && !WatchMode.session.matches(wk) && !WatchMode.monthly.matches(se))

        // Levels.
        let store = Store.shared
        check("8% is almost out", store.level(8) == .out)
        check("At the threshold is low", store.level(store.threshold) == .low)
        // v4 two levels: red from 0 to R, yellow from R to Y, fine above Y. Every R and Y the slider
        // allows, every half percent: exactly one level, no gap and no overlap.
        var zonesOK = true
        for r in stride(from: Store.redRange.lowerBound, through: Store.redRange.upperBound, by: 1) {
            for y in stride(from: r + Store.levelGap, through: Store.yellowMax, by: 1) {
                for p in stride(from: 0.0, through: 100, by: 0.5) {
                    let want: Level = p <= r ? .out : (p <= y ? .low : .ok)
                    if Store.level(p, red: r, yellow: y) != want { zonesOK = false }
                }
            }
        }
        check("Alert levels have no gap and no overlap for every Almost out and Getting low", zonesOK)
        let slider = Store.preview(apps: ["claude": 50])
        slider.setLevels(red: 25, yellow: 40)
        // Red can go right up to yellow, and pushes it along instead of stopping (AK, 2026-11-09).
        slider.setRedAt(50); let pushedUp = (slider.redAt, slider.yellowAt)
        slider.setYellowAt(20); let pushedDown = (slider.redAt, slider.yellowAt)
        slider.setYellowAt(90); let yellowCapped = slider.yellowAt
        slider.setRedAt(-5); let redFloored = slider.redAt
        slider.setRedAt(99); let redCapped = (slider.redAt, slider.yellowAt)
        check("The two levels push each other and never cross or leave their range",
              pushedUp == (50, 55) && pushedDown == (15, 20) && yellowCapped == 60 && redFloored == 5
              && redCapped == (55, 60)
              && slider.level(slider.yellowAt) == .low && slider.level(slider.redAt) == .out)
        func migrated(_ old: Double?) -> (Double, Double) {
            let suite = "tab-selftest-levels"
            let d = UserDefaults(suiteName: suite)!
            d.removePersistentDomain(forName: suite)
            if let old { d.set(old, forKey: "threshold") }
            let st = Store(defaults: d)
            d.removePersistentDomain(forName: suite)
            return (st.redAt, st.yellowAt)
        }
        let m20 = migrated(20), m40 = migrated(40), m0 = migrated(nil)
        check("Old \"Turn yellow at\" becomes Getting low, and new installs start at 25 and 40",
              m20 == (15, 20) && m40 == (25, 40) && m0 == (25, 40))
        check("Plenty left is fine", store.level(90) == .ok)

        check("Onboarding version is set", Store.onboardingVersion >= 4)

        // Several accounts (v4): the top one is used, the pill follows it, and a low one suggests
        // the other when it has room.
        let multi = Store.preview(apps: ["codex": 88])
        multi.addSampleAccounts("claude", first: 24, second: 81)
        let inUse = multi.accountInUse("claude")?.email
        let firstPct = multi.percent("claude")
        let suggestion = multi.switchSuggestion("claude")
        let switchLine = multi.summary.text
        multi.moveAccount("claude", from: 1, to: 0)
        let afterMove = (multi.accountInUse("claude")?.email, multi.percent("claude"), multi.switchSuggestion("claude") == nil)
        check("The top account is used first, and dragging another to the top switches to it",
              inUse == "maya@brightpixel.co" && firstPct.map { abs($0 - 24) < 0.01 } == true
              && afterMove.0 == "maya.chen@gmail.com" && afterMove.1.map { abs($0 - 81) < 0.01 } == true
              && multi.accountList("claude").map(\.order) == [0, 1])
        check("A low account suggests switching to one with room",
              suggestion?.email == "maya.chen@gmail.com" && suggestion.map { abs($0.pct - 81) < 0.01 } == true
              && switchLine == "Claude is low. Switch to maya.chen@gmail.com\u{00A0}(81%)." && afterMove.2)
        let migrateSuite = "tab-selftest-accounts"
        let md = UserDefaults(suiteName: migrateSuite)!
        md.removePersistentDomain(forName: migrateSuite)
        md.set(["claude", "codex"], forKey: "connected")
        let migratedStore = Store(defaults: md)
        md.removePersistentDomain(forName: migrateSuite)
        check("Apps connected before v4 get one account each",
              migratedStore.accounts["claude"]?.count == 1 && migratedStore.accounts["codex"]?.first?.source == "auto")
        historyChecks()
        importChecks()
        check("Emails never reach the log",
              Diagnostics.clean("claude: maya.chen@gmail.com signed in, 200") == "claude: <email> signed in, 200"
              && !Diagnostics.clean("x maya@brightpixel.co").contains("@"))
        check("Update check compares versions",
              Updates.isNewer("v0.2.0", than: "0.1.1") && !Updates.isNewer("v0.1.1", than: "0.1.1")
              && Updates.isNewer("0.10.0", than: "0.9.9") && !Updates.isNewer("v0.1.0", than: "0.2.0")
              && Updates.newest(["v0.1.0", "v0.2.1", "nightly", "v0.10.0", "v0.2.0"]) == "v0.10.0" && Updates.newest(["test"]) == nil)

        // Logo marks from app icons.
        check("Logo mark found on a plain icon", GlyphMaker.whiteGlyph(from: testIcon(withMark: true)) != nil)
        check("Plain tile gives no logo mark", GlyphMaker.whiteGlyph(from: testIcon(withMark: false)) == nil)

        // Every screen can be built and laid out without crashing.
        check("Popover lays out", fits(PopoverView(store: store, openSettings: {}, openConnect: { _, _ in })))
        check("Onboarding lays out", fits(OnboardingView(store: store, finish: {})))
        // Usage history (v5) on a sample store: memory only, never the real diary.
        let histStore = Store.historyPreview()
        check("Usage history lays out", fits(UsageHistoryPage(store: histStore, back: {}, now: Store.figmaToday))
              && fits(UsageHistoryPage(store: histStore, back: {}, startApp: "codex", now: Store.figmaToday)))
        check("Plans page lays out", fits(PlansPage(store: histStore, history: histStore.history, app: "claude", back: {}))
              && fits(PlansPage(store: histStore, history: histStore.history, app: "codex", back: {})))
        check("The sample history store never saves", !histStore.history.savesToDisk)
        let entryRow = NSHostingView(rootView: HStack {
            Button {} label: { ButtonText("Usage history", systemImage: "calendar") }.secondaryButton()
            Spacer(minLength: 8)
            Button {} label: { ButtonText("Add app", systemImage: "plus") }.secondaryButton()
        }.fixedSize()).fittingSize
        check("Usage history and Add app fit one 308pt row", entryRow.width <= 308)
        let noApps = Store.preview(apps: [:])
        check("Removing an app removes its history", {
            let st = Store.historyPreview(); st.disconnect("claude")
            return st.history.apps["claude"] == nil && st.history.apps["codex"] != nil && noApps.connected.isEmpty
        }())
        check("Settings lays out", fits(SettingsView(store: store)))
        check("Quick view lays out", fits(QuickView(store: store)))
        check("Connect sheet lays out", fits(ConnectSheet(store: store, app: AIApp(id: "claude", name: "Claude", category: "Chat", appURL: nil, supported: true, credentialFound: true, hint: "", source: "test"), done: {})))
        check("Yellow pill renders", render(PillView(glyph: nil, symbol: "asterisk", pct: 24, level: .low)))
        check("Red pill renders", render(PillView(glyph: nil, symbol: "asterisk", pct: 8, level: .out)))
        check("App icon renders", AppLogo.iconImage() != nil)

        do {
            let was = Keychain.silentReadsAllowed
            Keychain.silentReadsAllowed = false
            check("No Keychain reads before onboarding", Keychain.read(service: "tab-self-test", interactive: false).status == errSecInteractionNotAllowed)
            Keychain.silentReadsAllowed = was
        }
        check("Cursor sign-in code is URL-safe", !CursorAuth.base64URL(Data([0xfb, 0xff, 0xfe, 0x01])).contains(where: { "+/=".contains($0) }))
        check("Pill slot fits the number", StatusItemController.slotWidth(urgentPct: 100) >= 62 && StatusItemController.slotWidth(urgentPct: nil) >= 22)
        check("Hover tip lays out", fits(HoverTip(store: store)))

        // Menu bar and shortcut.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        check("Menu bar item can be created", item.button != nil)
        // The real menu bar item turns into the pill when an app is low, and back when all is good.
        let barStore = Store.preview(apps: ["claude": 24])
        let bar = StatusItemController(store: barStore, openSettings: {}, openConnect: { _, _ in }, showWelcome: {})
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let pillWidth = bar.item.length
        // How far the popover's anchor sits from the slot's right edge. It must be 0 for both the
        // pill and the icon: the menu bar keeps an item's right edge fixed while it resizes, so
        // the popover then never moves. (Screen positions depend on other menu bar items.)
        func anchorX() -> CGFloat? {
            guard let b = bar.item.button else { return nil }
            return b.bounds.maxX - bar.anchor(in: b).maxX
        }
        let anchorAtPill = anchorX()
        // Open the real popover, then turn the pill into the icon: the popover must not move.
        bar.toggle(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let popBefore = bar.popover.contentViewController?.view.window?.frame
        let itemBefore = bar.item.button?.window?.frame
        barStore.snapshots["claude"] = ProviderSnapshot(limits: Store.sampleLimits("claude", pct: 80), fetchedAt: Date())
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let popAfter = bar.popover.contentViewController?.view.window?.frame
        let itemAfter = bar.item.button?.window?.frame
        _ = (itemBefore, itemAfter)
        print("        popover before \(popBefore.map { NSStringFromRect($0) } ?? "none"), after \(popAfter.map { NSStringFromRect($0) } ?? "none")")
        // The popover hugs its content (v4), and the status line goes away with the pill, so its
        // height may change. It must keep its side and the edge next to the icon. Offscreen
        // runs can place it above the item, so either edge counts.
        let samePlace = popBefore.flatMap { b in popAfter.map { a in
            abs(b.minX - a.minX) < 1 && (abs(b.maxY - a.maxY) < 1 || abs(b.minY - a.minY) < 1)
        } } ?? false
        check("The open popover stays put when the pill turns into the icon (AK)", samePlace)
        bar.popover.performClose(nil)
        let iconWidth = bar.item.length
        let anchorAtIcon = anchorX()
        check("The popover points at the slot's right end for the pill and the icon",
              anchorAtPill != nil && anchorAtIcon != nil && abs(anchorAtPill!) < 1 && abs(anchorAtIcon!) < 1)
        // A green "use it" pill, then Got it: the slot shrinks back to the icon and the
        // label still fills it (no empty space beside the icon).
        barStore.snapshots["claude"] = ProviderSnapshot(limits: Store.useItLimits("claude"), fetchedAt: Date())
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let greenWidth = bar.item.length
        barStore.markUseItSeen()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let hostWidth = bar.item.button?.subviews.first?.frame.width ?? 0
        check("Green pill widens the slot, and it shrinks back after Got it",
              greenWidth > iconWidth + 20 && abs(bar.item.length - iconWidth) < 1 && abs(hostWidth - (iconWidth - 10)) < 1)
        print("        menu bar: urgent \(barStore.urgent.map { "\($0.id) \(Int($0.pct))%" } ?? "none"), pill slot \(Int(pillWidth)), icon slot \(Int(iconWidth))")
        check("Menu bar turns into the pill when an app is low", abs(pillWidth - StatusItemController.slotWidth(urgentPct: 24)) < 1)
        check("Menu bar goes back to the icon when all is good", abs(iconWidth - StatusItemController.slotWidth(urgentPct: nil)) < 1)
        NSStatusBar.system.removeStatusItem(bar.item)
        // Pill turns (AK): news first, then every app in the winning color takes a turn.
        let flow = Store.preview(apps: ["claude": 80, "codex": 80, "gemini": 80], threshold: 40)
        func set(_ id: String, _ pct: Double) {
            flow.snapshots[id] = ProviderSnapshot(limits: Store.sampleLimits(id, pct: pct), fetchedAt: Date())
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        let start = flow.urgent == nil
        set("claude", 30); let first = flow.urgent?.id
        set("codex", 35); let second = flow.urgent?.id          // news takes the pill at once
        let turn = Store.pillTurnLength + 1
        flow.rotatePill(now: Date().addingTimeInterval(turn)); let third = flow.urgent?.id        // then Claude's turn
        flow.rotatePill(now: Date().addingTimeInterval(turn * 2)); let fourth = flow.urgent?.id   // and Codex again
        flow.holdPill = true
        flow.rotatePill(now: Date().addingTimeInterval(turn * 3)); let held = flow.urgent?.id      // not while TAB is open
        flow.holdPill = false
        check("Several low apps take turns on the pill, news first",
              start && first == "claude" && second == "codex" && third == "claude" && fourth == "codex" && held == "codex")
        set("claude", 8); let red = flow.urgent                 // red beats yellow at once
        set("gemini", 30); let stillRed = flow.urgent?.id       // a new yellow waits behind red
        flow.rotatePill(now: Date().addingTimeInterval(turn * 5)); let onlyRed = flow.urgent?.id
        set("codex", 5); let newRed = flow.urgent?.id           // a second red is news
        flow.rotatePill(now: Date().addingTimeInterval(turn * 7)); let redTurn = flow.urgent?.id
        check("Red beats yellow, and red apps take turns too",
              red?.id == "claude" && red?.level == .out && stillRed == "claude" && onlyRed == "claude"
              && newRed == "codex" && redTurn == "claude")
        flow.acknowledgeAlert()
        check("Got it hands the pill to the next app", flow.urgent?.id == "codex")
        // Usage monitoring is the default view; flipping tabs never changes the pill (AK).
        let view = Store.preview(apps: ["claude": 20], threshold: 25, mode: .session)
        view.mode = .weekly
        let pillOnWeekly = view.pillState?.id
        view.watch = .weekly
        check("Tabs only change the view; Usage monitoring sets the default", pillOnWeekly == "claude"
              && view.mode == .weekly && view.watch == .weekly)
        let oldLow = Store.preview(apps: ["claude": 50])
        oldLow.snapshots["claude"] = ProviderSnapshot(limits: Store.sampleLimits("claude", pct: 20), fetchedAt: Date().addingTimeInterval(-30 * 60))
        check("A low reading keeps the pill when a refresh fails", oldLow.urgent?.id == "claude")
        // Use it before it resets: green pill until TAB is opened, never over a warning.
        let now = Date()
        let soonFull = UsageLimit(kind: .long, label: "Week", percentLeft: 85, resetsAt: now.addingTimeInterval(9 * 3600))
        let soonHalf = UsageLimit(kind: .long, label: "Week", percentLeft: 55, resetsAt: now.addingTimeInterval(20 * 3600))
        let farFull = UsageLimit(kind: .long, label: "Week", percentLeft: 95, resetsAt: now.addingTimeInterval(5 * 86400))
        let session = UsageLimit(kind: .short, label: "5 hours", percentLeft: 95, resetsAt: now.addingTimeInterval(3600))
        check("Use-it rule: soon and plenty left, never the session limit",
              Store.worthUsing(soonFull) && Store.worthUsing(soonHalf) && !Store.worthUsing(farFull) && !Store.worthUsing(session))
        let green = Store.preview(apps: ["claude": 80, "codex": 80])
        green.snapshots["codex"] = ProviderSnapshot(limits: Store.useItLimits("codex"), fetchedAt: now)
        let greenBefore = green.pillState
        let tipBefore = green.summary
        check("The tip reads as a suggestion with a Got it button", tipBefore.isTip && tipBefore.text.hasPrefix("ChatGPT has 85% left") && tipBefore.symbol == "lightbulb.fill")
        green.showTipTab()
        check("Clicking the green pill opens its tab (weekly)", green.mode == .weekly)
        green.markUseItSeen()
        let greenAfter = green.pillState
        check("Green pill and its tip show until Got it", greenBefore?.id == "codex" && greenBefore?.level == .use
              && greenAfter == nil && !green.summary.isTip)
        // The green pill clears itself after 3 minutes in the menu bar, but not while TAB is open.
        let quiet = Store.preview(apps: ["claude": 80, "codex": 80])
        quiet.snapshots["codex"] = ProviderSnapshot(limits: Store.useItLimits("codex"), fetchedAt: now)
        quiet.rotatePill(now: now)
        quiet.rotatePill(now: now.addingTimeInterval(170))
        let stillGreen = quiet.pillState?.level == .use
        quiet.holdPill = true
        quiet.rotatePill(now: now.addingTimeInterval(200))
        let heldGreen = quiet.pillState?.level == .use
        quiet.holdPill = false
        quiet.rotatePill(now: now.addingTimeInterval(205))
        check("The green pill goes away on its own after 3 minutes", stillGreen && heldGreen
              && quiet.pillState == nil && !quiet.summary.isTip)
        green.mode = .session
        green.snapshots["claude"] = ProviderSnapshot(limits: Store.sampleLimits("claude", pct: 8), fetchedAt: now)
        check("A warning always wins over the green pill", green.pillState?.level == .out)
        // Got it on a warning: back to the icon until the app gets lower.
        let ack = Store.preview(apps: ["claude": 32], threshold: 40)
        let ackYellow = ack.pillState?.level
        ack.acknowledgeAlert()
        let ackCleared = ack.pillState == nil && ack.summary.dismiss == nil
        ack.snapshots["claude"] = ProviderSnapshot(limits: Store.sampleLimits("claude", pct: 8), fetchedAt: Date())
        check("Got it clears a warning until the app turns red", ackYellow == .low && ackCleared && ack.pillState?.level == .out)
        #if DEBUG
        // The right-click previews must work whatever "Turn yellow at" and the tab are (AK).
        let fake = Store.preview(apps: ["claude": 90, "codex": 90], threshold: 20, mode: .weekly)
        fake.devFake(.low); let y = fake.pillState?.level
        fake.devFake(.almostOut); let r = fake.pillState?.level
        fake.devFake(.low); let y2 = fake.pillState?.level
        check("Pill previews show yellow, red, then yellow again", y == .low && r == .out && y2 == .low)
        #endif
        // Security review L1: "nan" or "inf" from a file or a server must never reach Int() and crash.
        check("Numbers that aren't finite are ignored", J.num("nan") == nil && J.num("inf") == nil && J.num("-inf") == nil && J.num("42") == 42)
        check("Cursor and Grok Bot can always be connected", CursorAuth.available())
        check("GitHub Copilot can always be connected", Providers.all["copilot"]?.credentialAvailable() == true)
        // Tabs fill the popover's width with equal segments.
        let tabsSize = NSHostingView(rootView: SegmentedChoice(selection: .constant(WatchMode.monthly), options: WatchMode.segments,
                                                               label: "Usage monitoring", switchesView: true).frame(width: 300)).fittingSize
        check("Tabs fill their width", abs(tabsSize.width - 300) < 1 && tabsSize.height >= 28)
        // Card notes never wrap or cut off: 24 characters, 18 when the Connect button shares the row.
        check("App notes fit on one line", (Catalog.all + Catalog.webEntries).allSatisfy { $0.hint.count <= 24 }
              && Catalog.all.filter { ["cursor", "grokbot", "gemini"].contains($0.id) }.allSatisfy { $0.hint.count <= 18 })
        // Apps TAB can't read are never connected (AK: no data, no point). They wait in Coming soon,
        // and ones connected by older versions are dropped on launch.
        let noReader = Store.preview(apps: [:])
        let perplexity = AIApp(id: "perplexity", name: "Perplexity", category: "Search", appURL: URL(fileURLWithPath: "/Applications/Perplexity.app"),
                               supported: false, credentialFound: false, hint: "Usage view planned", source: "")
        noReader.detected.append(perplexity)
        noReader.connect("perplexity")
        var refusal: String?? = .none
        Task { @MainActor in refusal = .some(await noReader.connectAndCheck("perplexity")) }
        let refusalDeadline = Date().addingTimeInterval(2)
        while refusal == nil && Date() < refusalDeadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let oldSuite = "tab-selftest-noreader"
        let oldDefaults = UserDefaults(suiteName: oldSuite)!
        oldDefaults.removePersistentDomain(forName: oldSuite)
        oldDefaults.set(["claude", "perplexity", "lovable", "kiro"], forKey: "connected")
        let reloaded = Store(defaults: oldDefaults).connected
        oldDefaults.removePersistentDomain(forName: oldSuite)
        check("Apps TAB can't read are never connected or offered",
              !perplexity.canConnect && !noReader.connected.contains("perplexity") && (refusal ?? nil) != nil
              && !noReader.readyToConnect.contains { $0.id == "perplexity" } && !noReader.addable(web: false).contains { $0.id == "perplexity" }
              && reloaded == ["claude"])
        // The rename from TUM: settings come over once, sign-ins keep working under the new name.
        let oldName = "tab-selftest-old", newName = "tab-selftest-new"
        let oldPrefs = UserDefaults(suiteName: oldName)!, newPrefs = UserDefaults(suiteName: newName)!
        oldPrefs.removePersistentDomain(forName: oldName); newPrefs.removePersistentDomain(forName: newName)
        newPrefs.set(0, forKey: "launchInProgress")   // a stray key from a self-test run doesn't stop the move
        oldPrefs.set(["claude", "codex"], forKey: "connected")
        oldPrefs.set(-1, forKey: "NSStatusItem Preferred Position TUM")
        Rename.moveSettings(from: oldName, into: newPrefs, id: newName)
        let movedOnce = newPrefs.stringArray(forKey: "connected") == ["claude", "codex"]
            && newPrefs.object(forKey: "NSStatusItem Preferred Position TAB") != nil
        oldPrefs.set(["zed"], forKey: "connected")
        Rename.moveSettings(from: oldName, into: newPrefs, id: newName)
        let notAgain = newPrefs.stringArray(forKey: "connected") == ["claude", "codex"]
        oldPrefs.removePersistentDomain(forName: oldName); newPrefs.removePersistentDomain(forName: newName)
        check("TAB brings TUM's settings over once, and its own sign-ins keep their old names as a fallback",
              movedOnce && notAgain
              && Rename.oldID(for: "edu.umd.inst474.tab") == "edu.umd.inst474.tum"
              && Rename.oldID(for: "edu.umd.inst474.tab.dev") == "edu.umd.inst474.tum.dev"
              && Rename.oldID(for: "com.example.other") == nil
              && Keychain.oldName(CursorAuth.service) == "TUM Cursor sign-in"
              && Keychain.oldName(GitHubAuth.service) == "TUM GitHub sign-in"
              && Keychain.oldName(GeminiAuth.service) == "TUM Gemini sign-in")
        check("Only installed apps count for apps TAB can't read, never a leftover folder",
              Catalog.all.filter { $0.providerID == nil }.allSatisfy { $0.markers.isEmpty }
              && !Catalog.all.contains { ["lovable", "canva", "capcut"].contains($0.id) })
        // On the web (v4): each app once, with a real logo and its domain, never also a Mac app.
        // ChatGPT is one app with Codex, so no web app connects for now.
        let webIDs = Catalog.webApps.map(\.id)
        check("Web apps are listed once, with a logo and domain, and ChatGPT is not repeated there",
              Set(webIDs).count == webIDs.count && Array(webIDs.prefix(4)) == WebSite.featured
              && Catalog.webApps.allSatisfy { BrandLogos.logo($0.id) != nil && $0.domain != nil }
              && Catalog.all.allSatisfy { !webIDs.contains($0.id) }
              && Catalog.webApps.filter(\.canConnect).isEmpty && !webIDs.contains("chatgpt")
              && !webIDs.contains("sora") && !webIDs.contains("midjourney"))
        let fb = Feedback.issueURL("  Pill stays yellow + won't clear\nafter reset  ")?.absoluteString ?? ""
        check("Feedback opens a filled-in GitHub issue on TAB's repo, never an empty one",
              fb.hasPrefix(Feedback.repo + "/issues/new?title=Feedback") && fb.contains("%2B") && fb.contains("body=")
              && Feedback.issueURL("   \n ") == nil
              && (Feedback.issueURL(String(repeating: "🙂", count: 2000))?.absoluteString.utf8.count ?? .max) <= Feedback.maxURLLength)
        let savedForm = Feedback.config
        let realFormReady = savedForm.ready
        Feedback.config = .init(formID: "1FAIpQLSd_fakeFormIdForTheSelfTest0123", message: "entry.111", email: "entry.222", version: "entry.333")
        let pre = Feedback.formURL("Pill + stays", email: "a@b.co")?.absoluteString ?? ""
        let formOK = Feedback.config.ready && pre.hasPrefix("https://docs.google.com/forms/d/e/1FAIpQLSd_fakeFormIdForTheSelfTest0123/viewform?usp=pp_url")
            && pre.contains("entry.111=Pill%20%2B%20stays") && !pre.contains("a@b.co")
        Feedback.config = savedForm
        check("Feedback goes to the team's form with no account; reply email is optional and checked",
              realFormReady && formOK && Feedback.replyEmail(" a@b.co ") == "a@b.co" && Feedback.replyEmail("not an email") == nil
              && !Feedback.Config(formID: "x/../evil", message: "entry.1", email: "entry.2", version: "entry.3").ready)
        check("ChatGPT shows once, as the app that reads Codex's limits",
              Detector.scan().filter { $0.name.localizedCaseInsensitiveContains("ChatGPT") }.allSatisfy { $0.id == "codex" }
              && Catalog.all.filter { $0.name == "ChatGPT" }.map(\.id) == ["codex"]
              && !Catalog.all.contains { $0.name == "Codex" })
        // Custom shortcut rules (AK): one of ⌘, ⌥ or ⌃ plus one letter, number or Space.
        func try_(_ m: [ShortcutChoice.Modifier], _ k: String, _ c: Int) -> ShortcutProblem? {
            if case .failure(let p) = ShortcutChoice.check(modifiers: m, key: k, keyCode: UInt16(c)) { return p }
            return nil
        }
        check("Custom shortcut: two keys, a letter, number or Space, nothing macOS needs",
              try_([.control], "K", kVK_ANSI_K) == nil && try_([.option], "Space", kVK_Space) == nil && try_([.command], "5", kVK_ANSI_5) == nil
              && try_([], "K", kVK_ANSI_K) == .needsModifier && try_([.command, .option], "K", kVK_ANSI_K) == .oneModifier
              && try_([.option], "É", kVK_ANSI_E) == .plainKey && try_([.command], "Q", kVK_ANSI_Q) == .usedByMac("⌘ + Q")
              && try_([.command], "Space", kVK_Space) == .usedByMac("⌘ + Space"))
        let ctrlK = ShortcutChoice(modifier: .control, key: "K", keyCode: UInt16(kVK_ANSI_K))
        check("Shortcuts save and load, old names too, \u{2318}T first",
              ShortcutChoice(stored: ctrlK.stored) == ctrlK && ShortcutChoice(stored: "optionSpace") == .optionSpace
              && ShortcutChoice(stored: "option:T:53") == nil
              && ShortcutChoice(stored: "command:Q:12") == nil && ShortcutChoice.presets.first == .commandT
              && ShortcutChoice.presets.allSatisfy { $0.keys.count == 2 })
        let rec = Store.preview(apps: [:])
        rec.startRecordingShortcut()
        rec.recorded(.failure(.oneModifier))
        let saysWhy = rec.shortcutProblem == .oneModifier && rec.recordingShortcut && rec.pendingShortcut == nil
        rec.recorded(.success(ctrlK))
        let showsFirst = rec.recordingShortcut && rec.pendingShortcut == ctrlK && rec.shortcutChoice != ctrlK
        rec.saveRecordedShortcut()
        check("The shortcut box says why a press won't work, shows the good one, and saves it on Save",
              saysWhy && showsFirst && !rec.recordingShortcut && rec.shortcutChoice == ctrlK && rec.customShortcut == ctrlK
              && rec.pendingShortcut == nil)
        rec.shortcutChoice = .commandT
        rec.startRecordingShortcut()
        let reopens = rec.recordingShortcut && rec.pendingShortcut == ctrlK
        rec.stopRecordingShortcut()
        let cancelKeeps = rec.shortcutChoice == .commandT && rec.customShortcut == ctrlK
        rec.shortcutChoice = ctrlK
        rec.activeShortcut = ctrlK
        let syncLine = Store.preview(apps: ["claude": 62])
        let fresh = syncLine.snapshots["claude"]
        syncLine.snapshots["claude"] = fresh.map { ProviderSnapshot(limits: $0.limits, fetchedAt: Date()) }
        let hidesWhenFresh = !syncLine.showsSyncLine("claude")
        syncLine.snapshots["claude"] = fresh.map { ProviderSnapshot(limits: $0.limits, fetchedAt: Date(timeIntervalSinceNow: -20 * 60)) }
        let showsWhenOld = syncLine.showsSyncLine("claude")
        syncLine.snapshots["claude"] = fresh.map { ProviderSnapshot(limits: $0.limits, fetchedAt: Date()) }
        syncLine.errors["claude"] = "Can't reach Claude right now."
        check("The sync time shows only when numbers are old or a check failed",
              hidesWhenFresh && showsWhenOld && syncLine.showsSyncLine("claude"))
        check("Custom always opens the box with the saved keys in it, and Cancel keeps the old pick",
              reopens && cancelKeeps && rec.shortcutSubtitle("x") == "Your own keys, \(ctrlK.glyphs)")
        // One button size everywhere: icon buttons (Connect, back) match text buttons in height.
        let plug = NSHostingView(rootView: ConnectButton(name: "Test", action: {})).fittingSize
        let back = NSHostingView(rootView: Button("All apps", systemImage: "chevron.left") {}.iconButton()).fittingSize
        let text = NSHostingView(rootView: Button("Add more", systemImage: "plus") {}.secondaryButton()).fittingSize
        let main = NSHostingView(rootView: Button("Next") {}.primaryButton()).fittingSize
        print("        buttons: connect \(Int(plug.width))x\(Int(plug.height)), back \(Int(back.width))x\(Int(back.height)), text h\(Int(text.height)), main h\(Int(main.height))")
        check("Connect button is a circle", abs(plug.width - plug.height) <= 1)
        // One width for every text button, with or without an icon (AK).
        let widths = [NSHostingView(rootView: Button {} label: { ButtonText("Back") }.secondaryButton()).fittingSize.width,
                      NSHostingView(rootView: Button {} label: { ButtonText("Add more", systemImage: "plus") }.secondaryButton()).fittingSize.width,
                      NSHostingView(rootView: Button {} label: { ButtonText("Copy diagnostics") }.secondaryButton()).fittingSize.width,
                      NSHostingView(rootView: Button {} label: { ButtonText("Get started") }.primaryButton()).fittingSize.width,
                      NSHostingView(rootView: Button {} label: { ButtonText("Open in browser") }.primaryButton()).fittingSize.width]
        print("        text button widths: \(widths.map { Int($0.rounded()) })")
        check("Every text button is the same width, icon or not", (widths.max() ?? 0) - (widths.min() ?? 0) <= 1)
        let more = NSHostingView(rootView: AppMenu(name: "Test", refresh: {}, remove: {})).fittingSize
        print("        more: \(Int(more.width))x\(Int(more.height))")
        check("More button matches the Connect circle", Int(more.height.rounded()) == Int(plug.height.rounded()) && abs(more.width - more.height) <= 1)
        let rowTabs = NSHostingView(rootView: SettingRow("Usage monitoring", subtitle: "Which limit TAB watches for you") { SegmentedChoice(selection: .constant(WatchMode.session), options: WatchMode.segments) }).fittingSize
        let rowSwitch = NSHostingView(rootView: SettingRow("Open at login", subtitle: "Start TAB when you turn on your Mac") { Toggle("", isOn: .constant(true)).labelsHidden().toggleStyle(.switch).controlSize(.regular) }).fittingSize
        let rowButton = NSHostingView(rootView: SettingRow("Welcome screens", subtitle: "See the welcome tour again") { Button("Show welcome screens again", systemImage: "play.fill") {}.iconButton() }).fittingSize
        check("Every settings row has the same height", Set([rowTabs.height, rowSwitch.height, rowButton.height].map { Int($0.rounded()) }).count == 1)
        check("All buttons share one height", Set([plug.height, back.height, text.height, main.height].map { Int($0.rounded()) }).count == 1)
        NSStatusBar.system.removeStatusItem(item)
        check("App detection runs", { _ = Detector.scan(); return true }())

        print(failures.isEmpty ? "All \(passed) checks passed." : "\(failures.count) of \(passed + failures.count) checks failed: \(failures.joined(separator: "; "))")
        return failures.isEmpty
    }

    /// Usage history and Plan check (v5): every rule in docs/usage-history/DATA_AND_LOGIC.md that
    /// can be checked without the network. Memory-only histories: nothing here writes the file.
    private static func historyChecks() {
        let cal = Calendar.current
        let noon = cal.date(from: DateComponents(year: 2030, month: 1, day: 8, hour: 12))!
        let weekEnd = noon.addingTimeInterval(3 * 86400)
        let nextWeekEnd = cal.date(byAdding: .day, value: 7, to: weekEnd)!
        func week(_ used: Double, resets: Date?, session: Double? = nil, sessionReset: Date? = nil) -> [UsageLimit] {
            var l = [UsageLimit(kind: .long, label: "Week", percentLeft: 100 - used, resetsAt: resets)]
            if let session { l.insert(UsageLimit(kind: .short, label: "5 hours", percentLeft: 100 - session, resetsAt: sessionReset), at: 0) }
            return l
        }
        func near(_ a: Double?, _ b: Double) -> Bool { abs((a ?? -1) - b) < 0.01 }

        let h = UsageHistory(file: nil)
        h.record("claude", account: "a", limits: week(10, resets: weekEnd), at: noon)
        check("History: the first reading is only a starting point", h.day("claude", noon)?.used == 0)
        h.record("claude", account: "a", limits: week(16, resets: weekEnd), at: noon.addingTimeInterval(600))
        check("History: use between two readings counts", near(h.day("claude", noon)?.used, 6))
        h.record("claude", account: "a", limits: week(15.8, resets: weekEnd.addingTimeInterval(90)), at: noon.addingTimeInterval(1200))
        check("History: a small dip is not counted as use", near(h.day("claude", noon)?.used, 6))
        h.record("claude", account: "a", limits: week(30, resets: weekEnd), at: noon.addingTimeInterval(300))
        check("History: a reading older than the last one is ignored", near(h.day("claude", noon)?.used, 6))
        var est = week(40, resets: weekEnd); est[0].isEstimate = true
        h.record("claude", account: "a", limits: est, at: noon.addingTimeInterval(1500))
        check("History: estimates are ignored", near(h.day("claude", noon)?.used, 6))
        let after = weekEnd.addingTimeInterval(600)
        h.record("claude", account: "a", limits: week(3, resets: nextWeekEnd), at: after)
        check("History: a new week counts what was used since it reset", near(h.day("claude", after)?.used, 3))
        h.record("claude", account: "b", limits: week(50, resets: nextWeekEnd), at: after.addingTimeInterval(600))
        check("History: switching accounts never counts the other account's total", near(h.day("claude", after)?.used, 3))
        h.record("claude", account: "b", limits: week(52, resets: nextWeekEnd), at: after.addingTimeInterval(1200))
        check("History: after a switch the new account counts from its own starting point", near(h.day("claude", after)?.used, 5))

        // No reset times: a fall of more than 5 points is a new window; a smaller one is a correction.
        let m = UsageHistory(file: nil)
        func month(_ used: Double) -> [UsageLimit] { [UsageLimit(kind: .only, label: "Month", percentLeft: 100 - used, resetsAt: nil)] }
        m.record("cursor", account: "auto", limits: month(40), at: noon)
        m.record("cursor", account: "auto", limits: month(38), at: noon.addingTimeInterval(600))
        m.record("cursor", account: "auto", limits: month(41), at: noon.addingTimeInterval(1200))
        check("History: with no reset time a small dip is a correction", near(m.day("cursor", noon)?.used, 3))
        m.record("cursor", account: "auto", limits: month(4), at: noon.addingTimeInterval(1800))
        check("History: with no reset time a big fall starts a new window", near(m.day("cursor", noon)?.used, 7))
        check("History: a monthly app's even day is about 3.3%", m.day("cursor", noon).map { abs($0.pace - 100 / 30.4) < 0.01 } == true
              && DayUsage(used: 2, window: "Month").tier == .light && DayUsage(used: 4, window: "Month").tier == .moderate)

        // Sessions: the highest point, windows counted by reset time (±2 minutes is one window), ran out.
        let s = UsageHistory(file: nil)
        let r1 = noon.addingTimeInterval(2 * 3600)
        s.record("claude", account: "a", limits: week(10, resets: weekEnd, session: 20, sessionReset: r1), at: noon)
        s.record("claude", account: "a", limits: week(11, resets: weekEnd, session: 35, sessionReset: r1.addingTimeInterval(60)), at: noon.addingTimeInterval(600))
        s.record("claude", account: "a", limits: week(12, resets: weekEnd, session: 25, sessionReset: r1.addingTimeInterval(5 * 3600)), at: noon.addingTimeInterval(4 * 3600))
        let sd = s.day("claude", noon)
        check("History: a day keeps its highest session and counts its session windows",
              near(sd?.peakSession, 35) && sd?.sessions == 2 && sd?.hitLimit == false)
        s.record("claude", account: "a", limits: week(13, resets: weekEnd, session: 99.6, sessionReset: r1.addingTimeInterval(5 * 3600)), at: noon.addingTimeInterval(5 * 3600))
        check("History: a limit that runs out marks the day", s.day("claude", noon)?.hitLimit == true && s.day("claude", noon)?.fill == 1)

        // Tiers and water (an even day of a week is 100/7 ≈ 14.3).
        check("History: Light, Moderate and Heavy days",
              DayUsage(used: 5).tier == .light && DayUsage(used: 12).tier == .moderate
              && DayUsage(used: 22).tier == .heavy && DayUsage(used: 1, hitLimit: true).tier == .heavy
              && DayUsage().tier == .none && DayUsage(used: 10.7).tier == .light && DayUsage(used: 10.8).tier == .moderate)
        check("History: water height is used / (1.75 × an even day), between 12% and full",
              abs(DayUsage(used: 12.5).fill - 0.5) < 0.001 && abs(DayUsage(used: 0.5).fill - 0.12) < 0.001
              && DayUsage(used: 40).fill == 1 && DayUsage().fill == 0)

        // Months, pruning and removing.
        let mh = UsageHistory(file: nil)
        mh.fillSample("claude")
        let months = mh.months("claude")
        check("History: the month menu offers this month and the months before it, at most 6, newest first",
              months.first == UsageHistory.monthStart(Date()) && months.last == UsageHistory.monthStart(mh.apps["claude"]!.since!)
              && months.count <= 6 && months == months.sorted(by: >))
        let summary = mh.summary("claude", month: Date())
        check("History: This month counts active days, the average and the heaviest day",
              summary.activeDays > 0 && summary.averageDay > 0 && summary.heaviest != nil)
        mh.remove("claude")
        check("History: removing an app removes its history", mh.apps["claude"] == nil)
        let old = UsageHistory(file: nil)
        let longAgo = cal.date(byAdding: .month, value: -8, to: Date())!
        old.record("claude", account: "a", limits: week(10, resets: nil), at: longAgo)
        old.record("claude", account: "a", limits: week(12, resets: nil), at: longAgo.addingTimeInterval(600))
        old.record("claude", account: "a", limits: week(14, resets: nil), at: Date())
        check("History: days older than 6 months are pruned", old.day("claude", longAgo) == nil && old.day("claude", Date()) != nil)
        check("History: sample data never goes into a saved diary",
              { let saved = UsageHistory(file: URL(fileURLWithPath: "/dev/null/never")); saved.fillSample("claude"); return saved.apps.isEmpty }())
        check("History: previews and sample stores keep it in memory only", !Store.preview(apps: ["claude": 50]).history.savesToDisk)
        check("History: the file lives in Application Support under the app's bundle id",
              UsageHistory.defaultFile.path.hasSuffix("Library/Application Support/\(Bundle.main.bundleIdentifier ?? "TAB")/usage-history.json"))
        check("History: day keys follow the local calendar", UsageHistory.key(noon) == "2030-01-08")

        // The calendar's tanks: each day's lowest balance per limit (estimates and older readings ignored).
        check("History: a day keeps its lowest weekly balance", near(h.day("claude", noon)?.lowestLeft(.limit), 84))
        check("History: a day keeps its lowest session balance", near(s.day("claude", noon)?.lowestLeft(.sessions), 0.4)
              && near(s.day("claude", noon)?.lowestLeft(.limit), 87))
        check("History: a watched day with no use is a full tank", DayUsage().tankLeft(.limit) == 100 && DayUsage().tankLeft(.sessions) == 100)
        check("History: a day with use but no saved balance has no reading",
              DayUsage(used: 4).tankLeft(.limit) == nil
              && DayUsage(estimated: true, tokens: TokenCounts(input: 50)).tankLeft(.limit) == nil
              && DayUsage(estimated: true, tokens: TokenCounts(input: 50)).tankLeft(.sessions) == nil)
        check("History: older days' session peak gives their lowest session balance",
              near(DayUsage(used: 4, peakSession: 30).tankLeft(.sessions), 70))
        let oldJSON = #"{"claude":{"days":{"2030-01-08":{"used":3,"peakSession":20,"sessionWindows":[],"hitLimit":false,"window":"Week"}}}}"#
        check("History: files saved before balances keep loading", {
            guard let a = try? JSONDecoder().decode([String: AppHistory].self, from: Data(oldJSON.utf8)),
                  let d = a["claude"]?.days["2030-01-08"] else { return false }
            return d.lowest == nil && d.lowestLeft(.limit) == nil && near(d.lowestLeft(.sessions), 80)
        }())
        let ms = UsageHistory(file: nil); ms.fillSample("claude")
        check("History: This month finds the lowest day", ms.summary("claude", month: Date()).lowestDay != nil)

        // A calendar day and a main tank at the same % left draw the same pixels: blue, yellow and red,
        // in Light and Dark Mode. Sampled deep in the water and high in the tint above it, away
        // from the logo and the day number.
        for scheme in [ColorScheme.light, .dark] {
            for pct in [80.0, 30.0, 20.0] {
                let lvl = Store.level(pct, red: 25, yellow: 40)
                let tile = LiquidDot(glyph: nil, symbol: "", pct: pct, liquid: Palette.water(lvl), size: DayCell.size,
                                     flowing: false, glyphScale: 0.01, tintedTank: true)
                let day = DayCell(day: 24, left: pct, level: lvl)
                let a = pixels(tile.environment(\.colorScheme, scheme)), b = pixels(day.environment(\.colorScheme, scheme))
                check("Calendar day matches the main tank at \(Int(pct))% (\(scheme == .dark ? "Dark" : "Light"))",
                      a?.count == 2 && a == b)
            }
        }

        // Plans.
        check("Plans: Claude tiers map to Max and Ultra, a bare \"max\" asks",
              PlanCatalog.candidates(app: "claude", reported: "default_claude_max_5x").map(\.id) == ["claude.max"]
              && PlanCatalog.candidates(app: "claude", reported: "default_claude_max_20x").map(\.id) == ["claude.ultra"]
              && PlanCatalog.candidates(app: "claude", reported: "claude_max").count == 2
              && PlanCatalog.candidates(app: "claude", reported: "max").count == 2
              && PlanCatalog.candidates(app: "claude", reported: "pro").map(\.id) == ["claude.pro"]
              && PlanCatalog.candidates(app: "claude", reported: "claude_team").isEmpty
              && PlanCatalog.candidates(app: "claude", reported: "claude_enterprise").isEmpty)
        check("Plans: ChatGPT plus and prolite map, a bare \"pro\" asks",
              PlanCatalog.candidates(app: "codex", reported: "plus").map(\.id) == ["codex.plus"]
              && PlanCatalog.candidates(app: "codex", reported: "prolite").map(\.id) == ["codex.pro100"]
              && PlanCatalog.candidates(app: "codex", reported: "pro").count == 3
              && PlanCatalog.candidates(app: "codex", reported: "team").isEmpty)
        check("Plans: odd or missing plan values never crash and ask instead",
              PlanCatalog.candidates(app: "claude", reported: nil).isEmpty && PlanCatalog.candidates(app: "codex", reported: "").isEmpty
              && PlanCatalog.candidates(app: "codex", reported: "x\u{0}y").isEmpty && PlanCatalog.plans("cursor").isEmpty)
        check("Plans: current names (Max and Ultra, not Max 5x and 20x)",
              PlanCatalog.plans("claude").map(\.name) == ["Free", "Pro", "Max", "Ultra"]
              && PlanCatalog.plan("claude.ultra")?.noSessionLimit == true)

        // Plan check.
        let sc = UsageHistory(file: nil); sc.fillSample("claude")
        let claudeAdvice = PlanAdvice.make(app: "claude", history: sc)
        check("Plan check: the sample Max user is told Pro saves 80%",
              claudeAdvice.verdict == .switchDown(to: PlanCatalog.plan("claude.pro")!, savePercent: 80)
              && claudeAdvice.useLabel == "Very low use")
        check("Plan check: what you get for what you pay ($14 of $100 on Max, $14 of $20 on Pro)",
              Int(claudeAdvice.dollarsUsed.rounded()) == 14
              && claudeAdvice.projected(PlanCatalog.plan("claude.pro")!).map { Int(($0.usual * 20 / 100).rounded()) } == 14)
        let sg = UsageHistory(file: nil); sg.fillSample("codex")
        let gptAdvice = PlanAdvice.make(app: "codex", history: sg)
        check("Plan check: the sample Plus user is a good fit", gptAdvice.verdict == .goodFit && gptAdvice.useLabel == "Good use")
        let fresh = UsageHistory(file: nil)
        fresh.record("claude", account: "a", limits: week(5, resets: weekEnd), at: noon)
        check("Plan check waits for two weeks of history",
              PlanAdvice.make(app: "claude", history: fresh, now: noon).verdict == .needsHistory(days: 1))
        let unknown = UsageHistory(file: nil); unknown.fillSample("claude"); unknown.notePlan("claude", reported: "claude_max")
        check("Plan check asks when the plan could be Max or Ultra", PlanAdvice.make(app: "claude", history: unknown).verdict == .unknownPlan)
        unknown.choosePlan("claude", planID: "claude.max")
        check("Plan check: the person's own pick wins", PlanAdvice.make(app: "claude", history: unknown).current?.id == "claude.max")
        let team = UsageHistory(file: nil); team.fillSample("claude"); team.notePlan("claude", reported: "claude_team")
        check("Plan check doesn't compare team plans", PlanAdvice.make(app: "claude", history: team).verdict == .notCompared)
        // Running out on Pro: three weeks that fill the weekly limit, and a 5-hour limit that ran
        // out on 3 more days (6 in all). Plan check suggests the cheapest bigger plan that fits (Max).
        let heavy = UsageHistory(file: nil)
        let start = cal.date(from: DateComponents(year: 2030, month: 3, day: 4))!
        var lastDay = start
        for i in 0..<21 {
            let day = cal.date(byAdding: .day, value: i, to: start)!
            let reset = cal.date(byAdding: .day, value: (i / 7 + 1) * 7, to: start)!
            let base = Double(i % 7) * 16
            let ranOut = i % 7 == 3
            heavy.record("claude", account: "a", limits: week(base, resets: reset), at: day.addingTimeInterval(9 * 3600))
            heavy.record("claude", account: "a", limits: week(base + 16, resets: reset, session: ranOut ? 100 : 40,
                                                              sessionReset: day.addingTimeInterval(20 * 3600)), at: day.addingTimeInterval(18 * 3600))
            lastDay = day.addingTimeInterval(19 * 3600)
        }
        heavy.notePlan("claude", reported: "claude_pro")
        let up = PlanAdvice.make(app: "claude", history: heavy, now: lastDay)
        check("Plan check: running out suggests the cheapest bigger plan that fits",
              { if case .switchUp(let p, let days) = up.verdict { return p.id == "claude.max" && days == 6 }; return false }()
              && up.busiestWeek >= 95 && up.useLabel == "Near the limit")
        let freePlans = PlanCatalog.plans("codex").filter { $0.weekly == nil }.map(\.id)
        check("Plan check never suggests plans with unpublished limits", freePlans == ["codex.free", "codex.go", "codex.pro100", "codex.pro200", "codex.pro500"]
              && !PlanAdvice(current: PlanCatalog.plan("codex.plus"), verdict: .goodFit, usualWeek: 1, busiestWeek: 1).fits(PlanCatalog.plan("codex.free")!))
        check("Plan check use labels", PlanAdvice(current: nil, verdict: .goodFit, usualWeek: 24).useLabel == "Very low use"
              && PlanAdvice(current: nil, verdict: .goodFit, usualWeek: 59).useLabel == "Good use"
              && PlanAdvice(current: nil, verdict: .goodFit, usualWeek: 84).useLabel == "Heavy use"
              && PlanAdvice(current: nil, verdict: .goodFit, usualWeek: 85).useLabel == "Near the limit")
    }

    /// Past activity from local logs (v5.1), on small fixture logs in a temporary folder: a reply
    /// split over two lines, a reply repeated by a resumed session, a broken line, a day boundary
    /// in a time zone ahead of UTC, a second import, and a day TAB tracked live. Nothing here
    /// touches the real logs or the real history.
    private static func importChecks() {
        let fm = FileManager.default
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tab-selftest-import-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let cal = Calendar.current
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let today = cal.startOfDay(for: Date())
        // Day A at 12:00 and 23:30, day B at 00:30, local time: an hour apart, two days.
        let dayA = cal.date(byAdding: .day, value: -10, to: today)!
        let aNoon = dayA.addingTimeInterval(12 * 3600), aLate = dayA.addingTimeInterval(23.5 * 3600)
        let bEarly = cal.date(byAdding: .day, value: 1, to: dayA)!.addingTimeInterval(0.5 * 3600)
        let keyA = HistoryImport.dayKey(aLate), keyB = HistoryImport.dayKey(bEarly)
        func json(_ o: [String: Any]) -> String {
            String(data: try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]), encoding: .utf8)!
        }
        func write(_ lines: [String], _ path: String) {
            let u = tmp.appendingPathComponent(path)
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? (lines.joined(separator: "\n") + "\n").write(to: u, atomically: true, encoding: .utf8)
        }

        // Claude Code.
        func reply(_ id: String, _ at: Date, session: String, input: Int, output: Int, write w: Int = 0, read r: Int = 0,
                   model: String = "claude-opus-5-5", text: String = "a reply") -> String {
            json(["type": "assistant", "timestamp": iso.string(from: at), "sessionId": session, "requestId": "req_" + id,
                  "uuid": UUID().uuidString,
                  "message": ["id": "msg_" + id, "model": model, "role": "assistant",
                              "content": [["type": "text", "text": text]],
                              "usage": ["input_tokens": input, "output_tokens": output,
                                        "cache_creation_input_tokens": w, "cache_read_input_tokens": r] as [String: Any]] as [String: Any]])
        }
        let r1 = reply("1", aLate, session: "s1", input: 100, output: 50, write: 1000, read: 10000, text: "first block")
        let r1b = reply("1", aLate, session: "s1", input: 100, output: 50, write: 1000, read: 10000, text: "second block")
        let longAgo = cal.date(byAdding: .month, value: -9, to: today)!
        write([json(["type": "user", "timestamp": iso.string(from: aLate), "message": ["content": "what's my usage?"]]),
               r1, r1b,
               reply("2", bEarly, session: "s1", input: 200, output: 100),
               "{\"type\":\"assistant\",\"usage\": broken",
               reply("syn", bEarly, session: "s1", input: 0, output: 0, model: "<synthetic>"),
               reply("old", longAgo, session: "s1", input: 9999, output: 9999)],
              "claude/projects/-Users-x-proj/s1.jsonl")
        // A resumed session copies reply 1 into its own file, then adds reply 3.
        write([r1, reply("3", aNoon, session: "s2", input: 10, output: 10, model: "claude-sonnet-4-6")],
              "claude/projects/-Users-x-proj/s2.jsonl")
        let claudeRoot = tmp.appendingPathComponent("claude/projects")
        let c = HistoryImport.readClaude(root: claudeRoot)
        let a = c.days[keyA], b = c.days[keyB]
        check("Import: Claude Code replies split over lines and repeated by a resumed session count once",
              a?.tokens == TokenCounts(input: 110, output: 60, cacheWrite: 1000, cacheRead: 10000) && a?.logSessions == 2)
        check("Import: Claude Code days follow this Mac's time zone (23:30 and 00:30 are two days)",
              keyA != keyB && b?.tokens == TokenCounts(input: 200, output: 100, cacheWrite: 0, cacheRead: 0) && b?.logSessions == 1)
        check("Import: broken lines, \"<synthetic>\" replies, user text and days older than 6 months are skipped",
              c.days.count == 2 && c.report.files == 2 && c.report.unreadableFiles == 0)
        check("Import: a day's model is the one with the most tokens, and every day is marked estimated",
              a?.model == "claude-opus-5-5" && a?.isEstimated == true && b?.isEstimated == true && a?.knowsPercent == false)
        // The same moments in Tokyo (UTC+9), where 23:30 and 00:30 local fall on one UTC date.
        do {
            var tokyo = Calendar(identifier: .gregorian)
            tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
            let tDay = tokyo.date(byAdding: .day, value: -10, to: tokyo.startOfDay(for: Date()))!
            let late = tDay.addingTimeInterval(23.5 * 3600), early = tDay.addingTimeInterval(24.5 * 3600)
            write([reply("t1", late, session: "t", input: 1, output: 1), reply("t2", early, session: "t", input: 2, output: 2)],
                  "tokyo/projects/p/t.jsonl")
            HistoryImport.zoneForTests = tokyo.timeZone
            let t = HistoryImport.readClaude(root: tmp.appendingPathComponent("tokyo/projects"))
            let k1 = HistoryImport.dayKey(late), k2 = HistoryImport.dayKey(early)
            HistoryImport.zoneForTests = nil
            var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
            check("Import: days are local days, even when two of them share a UTC date (Tokyo)",
                  utc.isDate(late, inSameDayAs: early) && k1 != k2 && t.days[k1]?.tokens?.input == 1 && t.days[k2]?.tokens?.input == 2)
        }
        let tiny = HistoryImport.readClaude(root: claudeRoot, chunk: 7)
        check("Import: reading in small chunks gives the same days", tiny.days == c.days)

        // Codex.
        let reset = Date(timeIntervalSince1970: (bEarly.timeIntervalSince1970 / 60).rounded() * 60 + 3 * 86400)
        func tokenCount(_ at: Date, total: (Int, Int, Int), last: (Int, Int, Int), week: Double) -> String {
            json(["timestamp": iso.string(from: at), "type": "event_msg",
                  "payload": ["type": "token_count",
                              "info": ["total_token_usage": ["input_tokens": total.0, "cached_input_tokens": total.1, "output_tokens": total.2],
                                       "last_token_usage": ["input_tokens": last.0, "cached_input_tokens": last.1, "output_tokens": last.2]] as [String: Any],
                              "rate_limits": ["primary": ["used_percent": 5, "window_minutes": 300] as [String: Any],
                                              "secondary": ["used_percent": week, "window_minutes": 10080,
                                                            "resets_at": reset.timeIntervalSince1970] as [String: Any]]] as [String: Any]])
        }
        let meta = json(["timestamp": iso.string(from: aLate), "type": "session_meta", "payload": ["id": "sess-1", "cwd": "/x"]])
        let ctx = json(["timestamp": iso.string(from: aLate), "type": "turn_context", "payload": ["model": "gpt-5-codex"]])
        let e1 = tokenCount(aLate, total: (1000, 400, 100), last: (1000, 400, 100), week: 20)
        let e2 = tokenCount(bEarly, total: (1500, 600, 150), last: (500, 200, 50), week: 30)
        write([meta, ctx, e1, e1, json(["type": "response_item", "payload": ["content": "token_count in a message"]]), e2],
              "codex/sessions/2030/01/01/rollout-a.jsonl")
        write([meta, e2], "codex/archived_sessions/rollout-a-copy.jsonl")   // the same session again
        write(["compressed"], "codex/sessions/2030/01/02/rollout-b.jsonl.zst")
        var report = ImportReport(app: "codex", folder: "")
        let codexRoots = [tmp.appendingPathComponent("codex/sessions"), tmp.appendingPathComponent("codex/archived_sessions")]
        let files = HistoryImport.logFiles(in: codexRoots, since: HistoryImport.cutoff(now: Date()), report: &report)
        let times = HistoryImport.Timestamps()
        let events = files.flatMap { HistoryImport.codexEvents($0, times: times) ?? [] }
        let x = HistoryImport.codexDays(events)
        check("Import: Codex running totals count once per session, even repeated or in an archived copy",
              x[keyA]?.tokens == TokenCounts(input: 600, output: 100, cacheWrite: 0, cacheRead: 400)
              && x[keyB]?.tokens == TokenCounts(input: 300, output: 50, cacheWrite: 0, cacheRead: 200)
              && x[keyA]?.logSessions == 1 && x[keyA]?.model == "gpt-5-codex")
        check("Import: Codex limits in the logs give the day's share, through the live rules",
              x[keyB].map { abs($0.used - 10) < 0.01 && $0.percentFromLogs == true && $0.knowsPercent } == true
              && x[keyA]?.used == 0)
        check("Import: compressed Codex files are counted as skipped, not read", report.compressedSkipped == 1 && files.count == 2)

        // Merging: estimated, never over a live day or today, and the same twice.
        let h = UsageHistory(file: nil)
        let liveAt = cal.date(byAdding: .day, value: -3, to: today)!.addingTimeInterval(10 * 3600)
        func week(_ used: Double) -> [UsageLimit] { [UsageLimit(kind: .long, label: "Week", percentLeft: 100 - used, resetsAt: liveAt.addingTimeInterval(4 * 86400))] }
        h.record("claude", account: "a", limits: week(10), at: liveAt)
        h.record("claude", account: "a", limits: week(14), at: liveAt.addingTimeInterval(600))
        let liveKey = HistoryImport.dayKey(liveAt), todayKey = HistoryImport.dayKey(Date())
        let liveBefore = h.apps["claude"]?.days[liveKey]
        var incoming = c.days
        incoming[liveKey] = DayUsage(tokens: TokenCounts(input: 5))
        incoming[todayKey] = DayUsage(tokens: TokenCounts(input: 5))
        let first = h.mergeEstimated("claude", days: incoming)
        let afterFirst = h.apps["claude"]
        let second = h.mergeEstimated("claude", days: incoming)
        check("Import: a day TAB tracked live, and today, are never touched",
              h.apps["claude"]?.days[liveKey] == liveBefore && liveBefore?.isEstimated == false && h.apps["claude"]?.days[todayKey] == nil)
        check("Import: running it again changes nothing", first == 2 && second == 0
              && h.apps["claude"]?.days == afterFirst?.days && h.apps["claude"]?.estimatedSince == afterFirst?.estimatedSince)
        _ = h.mergeEstimated("claude", days: [keyB: c.days[keyB]!])
        check("Import: a day whose log was deleted since stays", h.day("claude", aLate) != nil)
        check("Import: estimated days count toward the history's first day and its months",
              h.firstDay("claude").map { HistoryImport.dayKey($0) } == keyA && h.daysRecorded("claude") >= 11)
        check("Import: an empty import of an app with no history adds nothing", { let e = UsageHistory(file: nil); e.mergeEstimated("x", days: [:]); return e.apps.isEmpty }())

        // Levels for days with tokens only: against the person's own typical day.
        let t100 = DayUsage(estimated: true, tokens: TokenCounts(input: 100))
        check("Import: token days are Light, Moderate or Heavy against a typical day",
              DayUsage(estimated: true, tokens: TokenCounts(input: 50)).tier(typical: 100) == .light
              && t100.tier(typical: 100) == .moderate
              && DayUsage(estimated: true, tokens: TokenCounts(input: 200)).tier(typical: 100) == .heavy
              && abs(t100.fill(typical: 100) - 1 / 1.75) < 0.001 && t100.tier(typical: nil) == .light
              && TokenCounts(input: 10, output: 5, cacheWrite: 5, cacheRead: 100).weighted == 30)
        check("Import: a day estimated from tokens shows no share of the limit, and This month doesn't average it",
              { let s = h.summary("claude", month: aLate); return s.activeDays >= 1 && (s.knownDays == 0 || HistoryImport.dayKey(aLate).prefix(7) == liveKey.prefix(7)) }())

        // Plan check: token-only weeks never pass for a share of the plan.
        let pc = UsageHistory(file: nil)
        var many: [String: DayUsage] = [:]
        for i in 1...25 { many[HistoryImport.dayKey(cal.date(byAdding: .day, value: -i, to: today)!.addingTimeInterval(12 * 3600))] = DayUsage(tokens: TokenCounts(input: 1000)) }
        pc.mergeEstimated("claude", days: many)
        pc.notePlan("claude", reported: "default_claude_max_5x")
        check("Plan check counts estimated days toward two weeks, then waits for TAB's own readings",
              pc.daysRecorded("claude") >= 14 && PlanAdvice.make(app: "claude", history: pc).verdict == .needsReadings(days: 0))
        let pg = UsageHistory(file: nil)
        var gpt: [String: DayUsage] = [:]
        for i in 1...25 { gpt[HistoryImport.dayKey(cal.date(byAdding: .day, value: -i, to: today)!.addingTimeInterval(12 * 3600))] = DayUsage(used: 8, percentFromLogs: true) }
        pg.mergeEstimated("codex", days: gpt)
        check("Plan check uses Codex days whose logs had the share of the limit", pg.weeklyTotals("codex").count >= 3)

        // Messages: never silent.
        let missing = HistoryImport.readClaude(root: tmp.appendingPathComponent("nothing-here"))
        check("Import: no logs says so", missing.report.folderMissing && missing.report.message.hasPrefix("No Claude Code logs"))
        let locked = tmp.appendingPathComponent("locked")
        try? fm.createDirectory(at: locked, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        let noAccess = HistoryImport.readClaude(root: locked)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path)
        check("Import: a folder TAB can't read says so", noAccess.report.folderUnreadable && noAccess.report.message.hasPrefix("TAB couldn't read"))
        check("Import: sample stores never read anyone's logs", {
            let st = Store.historyPreview()
            var ran = true
            let sem = DispatchSemaphore(value: 0)
            Task { ran = !(await st.importPastActivity()).isEmpty; sem.signal() }
            while sem.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            return !ran
        }())
    }

    /// `TAB --snapshots <folder>` saves pictures of the main screens so the design can be
    /// checked against Figma without a person taking screenshots.
    static func snapshots(to dir: String) {
        // Glass buttons can't be drawn offscreen, so pictures use their plain look-alike.
        ControlMetrics.capture = true
        defer { ControlMetrics.capture = false }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let folder = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = Store.shared
        store.scan()

        func save(_ rep: NSBitmapImageRep?, _ name: String) {
            guard let png = rep?.representation(using: .png, properties: [:]) else { print("  no picture: \(name)"); return }
            try? png.write(to: folder.appendingPathComponent(name + ".png"))
            print("  saved \(name).png")
        }
        // Shots use the real window background in the given appearance (TAB follows Light and Dark Mode).
        func shot<V: View>(_ v: V, _ size: NSSize, _ name: String, light: Bool = false) {
            let look = NSAppearance(named: light ? .aqua : .darkAqua)!
            var bg = NSColor.windowBackgroundColor.cgColor
            look.performAsCurrentDrawingAppearance { bg = NSColor.windowBackgroundColor.cgColor }
            let host = NSHostingView(rootView: v.environment(\.colorScheme, light ? .light : .dark)
                .frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor)))
            host.frame = NSRect(origin: .zero, size: size)
            host.appearance = look
            host.wantsLayer = true
            host.layer?.backgroundColor = bg
            let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            win.appearance = look
            win.backgroundColor = NSColor(cgColor: bg) ?? .windowBackgroundColor
            win.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            host.display()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)
            if let r = rep { host.cacheDisplay(in: host.bounds, to: r) }
            save(rep, name)
        }
        func render<V: View>(_ v: V, _ name: String) {
            let r = ImageRenderer(content: v.padding(6).background(Color(hex: 0x2A2D3A)))
            r.scale = 8
            guard let img = r.nsImage, let tiff = img.tiffRepresentation else { return }
            save(NSBitmapImageRep(data: tiff), name)
        }

        render(PillView(glyph: store.glyph(store.demoID), symbol: store.symbol(store.demoID), pct: 24, level: .low), "pill-yellow")
        render(PillView(glyph: store.glyph(store.demoID), symbol: store.symbol(store.demoID), pct: 8, level: .out), "pill-red")
        if let g = store.glyph(store.demoID) {
            render(Image(nsImage: g).resizable().frame(width: 64, height: 64).background(Color.black), "logo-mark")
        }
        for step in 1...5 { shot(OnboardingView(store: store, finish: {}, startStep: step), NSSize(width: 800, height: OnboardingView.height), "onboarding-\(step)") }
        if let app = store.detected.first(where: { $0.supported && $0.canConnect }) ?? store.detected.first {
            shot(ConnectSheet(store: store, app: app, done: {}), NSSize(width: 480, height: 600), "connect")
        }
        shot(PopoverView(store: store, openSettings: {}, openConnect: { _, _ in }), NSSize(width: 340, height: 470), "popover")
        shot(IntroCallout(dismiss: {}), NSSize(width: 340, height: 150), "intro")
        render(HStack(spacing: 12) { LimitIcon(kind: .short, size: 14); LimitIcon(kind: .long, size: 14) }.foregroundColor(.white), "limit-icons")

        #if DEBUG
        // Debug builds (dev.sh) also save the sample-data states from Previews.swift.
        let yellow = Store.preview(apps: ["claude": 32, "codex": 88, "cursor": 70])
        let red = Store.preview(apps: ["claude": 62, "codex": 8])
        shot(PopoverView(store: yellow, openSettings: {}, openConnect: { _, _ in }), NSSize(width: 340, height: 470), "dev-popover-yellow")

        // Usage history (v5), drawn on the Figma's day so they compare with docs/usage-history/figma/popovers-2x.
        func tall<V: View>(_ v: V) -> NSSize {
            NSSize(width: 340, height: ceil(NSHostingView(rootView: v.frame(width: 340)).fittingSize.height))
        }
        let today = Store.figmaToday
        let nov24 = Calendar.current.date(byAdding: .day, value: -5, to: today)!
        let nov19 = Calendar.current.date(byAdding: .day, value: -10, to: today)!
        let hist = Store.historyPreview()
        let entry = PopoverView(store: hist, openSettings: {}, openConnect: { _, _ in })
        shot(entry, NSSize(width: 340, height: 400), "v5-14-popover-usage-history-button")
        for light in [false, true] {
            let tag = light ? "-light" : ""
            let claude = UsageHistoryPage(store: hist, back: {}, startApp: "claude", now: today, selected: nov24)
            shot(claude, tall(claude), "v5-15-usage-history-claude" + tag, light: light)
            let gpt = UsageHistoryPage(store: hist, back: {}, startApp: "codex", now: today, selected: nov24)
            shot(gpt, tall(gpt), "v5-15-usage-history-chatgpt" + tag, light: light)
            let hover = UsageHistoryPage(store: hist, back: {}, startApp: "claude", now: today, selected: nov24, hovered: nov19)
            shot(hover, tall(hover), "v5-15-usage-history-claude-hovering-a-day" + tag, light: light)
            let plans = PlansPage(store: hist, history: hist.history, app: "claude", now: today, back: {})
            shot(plans, tall(plans), "v5-17-claude-plans" + tag, light: light)
        }
        // The tooltip on the top row and at both sides, and the plans page for ChatGPT.
        for (n, d) in [("top-left", 28), ("top-right", 23), ("bottom-left", 0)] {
            let day = Calendar.current.date(byAdding: .day, value: -d, to: today)!
            let v = UsageHistoryPage(store: hist, back: {}, startApp: "codex", now: today, selected: nov24, hovered: day)
            shot(v, tall(v), "v5-15-tooltip-" + n)
        }
        // Past activity (v5.1): live days, then days estimated from Claude Code's logs.
        let past = Store.pastActivityPreview()
        let estDay = Calendar.current.date(byAdding: .day, value: -13, to: today)!
        let pastPage = UsageHistoryPage(store: past, back: {}, startApp: "claude", now: today, selected: estDay,
                                        hovered: Calendar.current.date(byAdding: .day, value: -8, to: today)!)
        shot(pastPage, tall(pastPage), "v5.1-past-activity")
        shot(pastPage, tall(pastPage), "v5.1-past-activity-light", light: true)
        let gptPlans = PlansPage(store: hist, history: hist.history, app: "codex", now: today, back: {})
        shot(gptPlans, tall(gptPlans), "v5-17-chatgpt-plans")
        shot(PopoverView(store: red, openSettings: {}, openConnect: { _, _ in }), NSSize(width: 340, height: 470), "dev-popover-red")
        shot(DetailView(store: yellow, id: "claude", back: {}), NSSize(width: 340, height: 440), "dev-detail")
        shot(DetailView(store: yellow, id: "cursor", back: {}), NSSize(width: 340, height: 440), "dev-detail-monthly")
        let greenShot = Store.preview(apps: ["claude": 62, "codex": 80, "cursor": 70])
        greenShot.snapshots["codex"] = ProviderSnapshot(limits: Store.useItLimits("codex"), fetchedAt: Date())
        shot(PopoverView(store: greenShot, openSettings: {}, openConnect: { _, _ in }), NSSize(width: 340, height: 490), "dev-popover-green")
        // Many apps (AK, 2026-11-09): up to 9 show at once in 3 rows with no scrolling; past
        // that, the grid stays 3 rows tall and scrolls.
        let manyIDs = ["claude", "codex", "grokbot", "gemini", "copilot", "zed", "grok", "perplexity",
                       "higgsfield", "elevenlabs", "suno", "manus"]
        for n in [8, 12] {
            let many = Store.preview(apps: Dictionary(uniqueKeysWithValues: manyIDs.prefix(n).enumerated().map { ($1, Double(30 + $0 * 6)) }))
            shot(PopoverView(store: many, openSettings: {}, openConnect: { _, _ in }), NSSize(width: 340, height: n > 9 ? 640 : 600), "dev-popover-\(n)-apps")
        }
        // Every official logo as TAB draws it, to check sizes side by side.
        let logoIDs = BrandLogos.all.keys.sorted()
        shot(LazyVGrid(columns: Array(repeating: GridItem(.fixed(70)), count: 6), spacing: 12) {
            ForEach(logoIDs, id: \.self) { id in
                VStack(spacing: 4) {
                    AppTile(icon: BrandLogos.tile(id), symbol: "questionmark", size: 48)
                    Text(id).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }.padding(14), NSSize(width: 470, height: 260), "dev-logos")
        // The white marks TAB draws in usage circles and pills, for the supported apps.
        let marks = Store.preview(apps: ["claude": 62, "codex": 80, "cursor": 70, "grokbot": 55, "copilot": 90, "gemini": 75])
        shot(HStack(spacing: 14) {
            ForEach(["claude", "codex", "cursor", "grokbot", "copilot", "gemini"], id: \.self) { id in
                VStack(spacing: 4) {
                    LiquidTile(pct: 60, level: .ok, glyph: marks.glyph(id), symbol: marks.symbol(id), size: 56)
                    Text(id).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }.padding(14), NSSize(width: 470, height: 110), "dev-marks")
        let pending = Store.preview(apps: ["claude": 62])
        pending.snapshots["claude"] = nil
        pending.needsApproval = ["claude"]
        shot(DetailView(store: pending, id: "claude", back: {}), NSSize(width: 340, height: 440), "dev-detail-connect")
        shot(SettingsView(store: yellow), NSSize(width: 580, height: 660), "dev-settings")
        let formBefore = Feedback.config
        Feedback.config = .init(formID: "", message: "", email: "", version: "")
        shot(FeedbackPage(back: {}), NSSize(width: 340, height: 330), "dev-feedback-github")
        Feedback.config = formBefore
        shot(FeedbackPage(back: {}), NSSize(width: 340, height: 400), "dev-feedback")
        let recording = Store.preview(apps: ["claude": 62])
        recording.startRecordingShortcut()
        shot(ShortcutEditor(store: recording), NSSize(width: 320, height: 230), "dev-shortcut-box")
        recording.recorded(.failure(.usedByMac("⌘ + Q")))
        shot(ShortcutEditor(store: recording), NSSize(width: 320, height: 230), "dev-shortcut-box-problem")
        recording.recorded(.success(ShortcutChoice(modifier: .control, key: "K", keyCode: UInt16(kVK_ANSI_K))))
        shot(ShortcutEditor(store: recording), NSSize(width: 320, height: 230), "light-shortcut-box-keys", light: true)
        // The real button styles (not the capture look-alike), in both modes.
        let wasCapture = ControlMetrics.capture
        ControlMetrics.capture = false
        let buttons = HStack(spacing: 10) {
            Button("All apps", systemImage: "chevron.left") {}.iconButton()
            ConnectButton(name: "Test", action: {})
            Button {} label: { ButtonText("Copy diagnostics") }.secondaryButton()
            Button {} label: { ButtonText("Next") }.primaryButton()
        }.padding(16)
        shot(buttons, NSSize(width: 420, height: 64), "dev-buttons")
        shot(buttons, NSSize(width: 420, height: 64), "light-buttons", light: true)
        ControlMetrics.capture = wasCapture
        let wide = Store.preview(apps: ["claude": 100, "codex": 100, "copilot": 100, "cursor": 100])
        shot(HoverTip(store: wide), NSSize(width: 360, height: 200), "dev-hover-tip-wide")
        shot(HoverTip(store: yellow), NSSize(width: 380, height: 160), "dev-hover-tip")
        shot(QuickView(store: yellow), NSSize(width: 360, height: 220), "dev-quick-view")
        // Settings rows outside the scrolling form (offscreen captures can't draw forms).
        shot(VStack(spacing: 0) {
            SettingRow("Usage monitoring", subtitle: "Which limit TAB watches for you") { SegmentedChoice(selection: .constant(WatchMode.monthly), options: WatchMode.segments) }
            Divider()
            SettingRow(LevelSlider.yellowTitle, subtitle: LevelSlider.yellowSubtitle) { LevelSlider(store: yellow, red: false) }
            Divider()
            SettingRow(LevelSlider.redTitle, subtitle: LevelSlider.redSubtitle) { LevelSlider(store: yellow, red: true) }
            Divider()
            SettingRow("Welcome screens", subtitle: "See the welcome tour again") { Button("Show welcome screens again", systemImage: "play.fill") {}.iconButton() }
        }.padding(.horizontal, 14).padding(.vertical, 6).frame(width: 520).contentCard().padding(16), NSSize(width: 560, height: 290), "dev-setting-rows")
        shot(OnboardingView(store: Store.preview(apps: ["claude": 62], onboardingDone: false), finish: {}, startStep: 4),
             NSSize(width: 800, height: OnboardingView.height), "dev-onboarding-4-connected")
        shot(VStack(alignment: .trailing, spacing: 12) {
            MorphMark(level: .ok, pct: nil, glyph: nil, symbol: "asterisk")
            MorphMark(level: .low, pct: 32, glyph: yellow.glyph("claude"), symbol: "asterisk")
            MorphMark(level: .out, pct: 8, glyph: yellow.glyph("claude"), symbol: "asterisk")
            MorphMark(level: .use, pct: 85, glyph: yellow.glyph("claude"), symbol: "asterisk")
        }.padding(12), NSSize(width: 140, height: 140), "dev-menubar-states")
        // App cards outside the scroll view, so the Connect button and the check can be compared.
        let cards = Store.preview(apps: ["claude": 62], onboardingDone: false)
        let other = AIApp(id: "perplexity", name: "Perplexity", category: "Search", appURL: nil, supported: false,
                          credentialFound: false, hint: "Usage view planned", source: "")
        shot(VStack(spacing: 10) {
            ForEach(Array(cards.detected.prefix(3))) { app in AppCard(store: cards, app: app, connect: {}) }
            AppCard(store: cards, app: Catalog.webApps[0], connect: {})
            AppCard(store: cards, app: other, connect: {})
        }.padding(12).frame(width: 280), NSSize(width: 280, height: 470), "dev-app-cards")
        // Every web app card, outside a scroll view.
        let soon = Catalog.webApps
        shot(LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(soon) { app in AppCard(store: cards, app: app, connect: {}) }
        }.padding(12).frame(width: 776), NSSize(width: 776, height: CGFloat((soon.count + 2) / 3) * 78 + 24), "dev-web-apps")
        // The same key screens in Light Mode.
        shot(OnboardingView(store: Store.preview(apps: ["claude": 62], onboardingDone: false), finish: {}, startStep: 5),
             NSSize(width: 800, height: OnboardingView.height), "light-onboarding-5", light: true)
        shot(PopoverView(store: yellow, openSettings: {}, openConnect: { _, _ in }), NSSize(width: 340, height: 470), "light-popover-yellow", light: true)
        shot(VStack(spacing: 10) {
            ForEach(cards.detected.prefix(3)) { app in AppCard(store: cards, app: app, connect: {}) }
        }.padding(12).frame(width: 280), NSSize(width: 280, height: 240), "light-app-cards", light: true)
        // Pictures for the README, all in Dark Mode (AK).
        let tour = Store.preview(apps: ["claude": 62, "codex": 80, "cursor": 70, "grokbot": 55], onboardingDone: false)
        shot(OnboardingView(store: tour, finish: {}, startStep: 1), NSSize(width: 800, height: OnboardingView.height), "readme-welcome")
        shot(OnboardingView(store: tour, finish: {}, startStep: 4), NSSize(width: 800, height: OnboardingView.height), "readme-apps")
        shot(OnboardingView(store: yellow, finish: {}, startStep: 5), NSSize(width: 800, height: OnboardingView.height), "readme-nudge")
        shot(PopoverView(store: yellow, openSettings: {}, openConnect: { _, _ in }), NSSize(width: 340, height: 360), "readme-popover")
        shot(DetailView(store: yellow, id: "claude", back: {}), NSSize(width: 340, height: 400), "readme-detail")
        shot(HStack(alignment: .top, spacing: 36) {
            ForEach([("All good", MorphMark(level: .ok, pct: nil, glyph: nil, symbol: "asterisk")),
                     ("Getting low", MorphMark(level: .low, pct: 32, glyph: yellow.glyph("claude"), symbol: "asterisk")),
                     ("Almost out", MorphMark(level: .out, pct: 8, glyph: yellow.glyph("claude"), symbol: "asterisk")),
                     ("Not utilized enough", MorphMark(level: .use, pct: 85, glyph: yellow.glyph("claude"), symbol: "asterisk"))], id: \.0) { item in
                VStack(spacing: 12) {
                    item.1
                    Text(item.0).font(.callout).foregroundStyle(.secondary)
                }
            }
        }.padding(24), NSSize(width: 640, height: 110), "readme-pills")

        // v4 screens 01 to 13 (Figma "Prototype · TAB flow v4"), named to match.
        let v4tour = Store.preview(apps: ["claude": 62, "codex": 80, "cursor": 70, "grokbot": 55], onboardingDone: false)
        let v4fresh = Store.preview(apps: [:], onboardingDone: false)
        shot(OnboardingView(store: v4tour, finish: {}, startStep: 3), NSSize(width: 800, height: OnboardingView.height), "v4-01-counts")
        shot(OnboardingView(store: v4fresh, finish: {}, startStep: 4), NSSize(width: 800, height: OnboardingView.height), "v4-02-apps")
        shot(OnboardingView(store: v4fresh, finish: {}, startStep: 5), NSSize(width: 800, height: OnboardingView.height), "v4-03-alerts")
        for n in 1...4 {
            let tipStore = Store.preview(apps: ["claude": 32, "codex": 88])
            shot(PopoverView(store: tipStore, openSettings: {}, openConnect: { _, _ in }, startTip: n),
                 NSSize(width: 340, height: 420), "v4-0\(n + 3)-tip-\(n)")
        }
        let v4add = Store.preview(apps: ["claude": 32, "codex": 88])
        shot(PopoverView(store: v4add, openSettings: {}, openConnect: { _, _ in }, startAdding: true), NSSize(width: 340, height: 440), "v4-08-add-app")
        if let gpt = Catalog.webApp("chatgpt") {
            shot(ConnectSheet(store: v4add, app: gpt, done: {}), NSSize(width: 480, height: 600), "v4-09-web-sign-in")
        }
        let v4multi = Store.preview(apps: [:])
        v4multi.addSampleAccounts("claude", first: 32, second: 81)
        v4multi.addSampleAccounts("codex", first: 88, second: 64)
        shot(PopoverView(store: v4multi, openSettings: {}, openConnect: { _, _ in }), NSSize(width: 340, height: 360), "v4-10-accounts")
        shot(DetailView(store: v4multi, id: "claude", back: {}), NSSize(width: 340, height: 340), "v4-11-account-detail")
        let v4settings = Store.preview(apps: ["codex": 80])
        v4settings.addSampleAccounts("claude", first: 32, second: 81)
        shot(SettingsView(store: v4settings), NSSize(width: 580, height: 660), "v4-12-settings")
        shot(VStack(alignment: .leading, spacing: 0) {
            SettingRow("Usage monitoring", subtitle: "Which limit TAB watches for you") { SegmentedChoice(selection: .constant(WatchMode.session), options: WatchMode.segments) }
            Divider()
            SettingRow(LevelSlider.yellowTitle, subtitle: LevelSlider.yellowSubtitle) { LevelSlider(store: v4settings, red: false) }
            Divider()
            SettingRow(LevelSlider.redTitle, subtitle: LevelSlider.redSubtitle) { LevelSlider(store: v4settings, red: true) }
            Divider()
            SettingRow("TAB \(Updates.current)", subtitle: UpdateChecker.shared.line) { Button {} label: { ButtonText("Check for updates") }.secondaryButton() }
        }.padding(.horizontal, 14).padding(.vertical, 6).frame(width: 540).contentCard().padding(16), NSSize(width: 580, height: 330), "v4-13-settings-rows")
        shot(OnboardingView(store: v4fresh, finish: {}, startStep: 5), NSSize(width: 800, height: OnboardingView.height), "light-v4-03-alerts", light: true)
        #endif
    }

    /// SDK version recorded in this app's own binary.
    static func linkedSDKMajor() -> Int? {
        guard let header = _dyld_get_image_header(0) else { return nil }
        var p = UnsafeRawPointer(header).advanced(by: MemoryLayout<mach_header_64>.size)
        for _ in 0..<Int(header.pointee.ncmds) {
            let lc = p.load(as: load_command.self)
            if lc.cmd == UInt32(LC_BUILD_VERSION) {
                return Int(p.load(as: build_version_command.self).sdk >> 16)
            }
            p = p.advanced(by: Int(lc.cmdsize))
        }
        return nil
    }

    private static func fits<V: View>(_ v: V) -> Bool {
        let host = NSHostingView(rootView: v)
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        host.layoutSubtreeIfNeeded()
        let s = host.fittingSize
        return s.width > 10 && s.height > 10
    }

    /// Colors at two spots of a round tank: deep in the water and high in the tint above it.
    private static func pixels<V: View>(_ v: V) -> [String]? {
        let r = ImageRenderer(content: v)
        r.scale = 2
        guard let cg = r.cgImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        let w = rep.pixelsWide, hgt = rep.pixelsHigh
        return [0.93, 0.08].compactMap { y in
            rep.colorAt(x: w / 2, y: Int(Double(hgt) * y)).map { c in
                let s = c.usingColorSpace(.sRGB) ?? c
                return String(format: "%.3f %.3f %.3f %.3f", s.redComponent, s.greenComponent, s.blueComponent, s.alphaComponent)
            }
        }
    }

    private static func render<V: View>(_ v: V) -> Bool {
        let r = ImageRenderer(content: v)
        r.scale = 2
        guard let img = r.nsImage else { return false }
        return img.size.width > 10
    }

    private static func testIcon(withMark: Bool) -> NSImage {
        NSImage(size: NSSize(width: 128, height: 128), flipped: false) { rect in
            NSColor(red: 0.95, green: 0.55, blue: 0.2, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 8, dy: 8), xRadius: 28, yRadius: 28).fill()
            if withMark {
                NSColor.white.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 40, dy: 40)).fill()
            }
            return true
        }
    }
}
