# Wiring the feature into TAB 0.2.6

The four new files go in `Sources/Tab/` (the `TabKit` target picks them up automatically, no `Package.swift` change):

- `UsageHistory.swift`: the per-day diary, saving, month and week math, sample data
- `Plans.swift`: plan catalog, plan detection, Plan check advice
- `UsageHistoryView.swift`: the history page (screen 15 and its states)
- `PlansView.swift`: the plans page (screen 17)

Then make the edits below. Line numbers are from the 0.2.6 source and may drift. Find each spot by its code, not by its number.

---

## 1. `Models.swift`: a reading can carry the plan

```swift
/// What one read of a sign-in gives back: the limits and, when the sign-in carries it, its email.
struct Reading {
    var limits: [UsageLimit]
    var email: String?
    /// The plan the service reports for this sign-in ("default_claude_max_5x", "plus"). Used by
    /// Plan check only; never logged.
    var plan: String? = nil
}
```

The default value means every existing `Reading(limits:email:)` call still compiles.

## 2. `Store.swift`: the store owns the diary

Add this next to `accountSnapshots` (around line 69):

```swift
/// Usage history (v5): what each app used per day, built from the readings above. Only the real
/// store saves it; previews, sample data and the self-test keep it in memory.
lazy var history = UsageHistory(file: (defaults === UserDefaults.standard && !Store.isPreview) ? UsageHistory.defaultFile : nil)
```

Use `defaults === UserDefaults.standard`, the same test `onboardingDone` uses. Don't use `self === Store.shared`, which would create the shared store from inside a preview.

In `disconnect(_:)`, after `snapshots[id] = nil`:

```swift
history.remove(id)   // removing an app removes its history too
```

In `refresh(_:interactive:manual:)`, pass the plan through (around line 522):

```swift
setReading(id, account: acc.id, limits: r.limits, at: Date(), email: r.email, plan: r.plan)
```

## 3. `Accounts.swift`: record every reading of the account in use

```swift
func setReading(_ id: String, account accountID: String, limits: [UsageLimit], at: Date, email: String?, plan: String? = nil) {
    // ... existing body unchanged ...
    useAccountInUse(id)
    // Usage history follows the account in use, like the pill and the tiles.
    if accountInUse(id)?.id == accountID {
        history.record(id, account: accountID, limits: limits, at: at)
        history.notePlan(id, reported: plan)
    }
}
```

In `refreshAccounts(...)` (around line 73) pass `plan: reading.plan`. Also pass the plan in the `discoverAccounts` calls (around lines 157, 166 and 204) where a `Reading` is in hand. The Codex local-file readings have no plan, so leave them as they are.

## 4. `Providers.swift`: read the plan the services already send

**Claude.** TAB already calls `GET https://api.anthropic.com/api/oauth/profile` for the email (`ClaudeProvider.email(token:)`). Turn that into one cached profile read that returns both values:

```swift
/// The account's email and plan from Claude's OAuth profile, sent only to api.anthropic.com,
/// cached per sign-in, never logged. The plan prefers `organization.rate_limit_tier`
/// ("default_claude_max_5x"), the only field that tells Max from Ultra.
static func profile(token: String) async -> (email: String?, plan: String?) { ... }
static func email(token: String) async -> String? { await profile(token: token).email }
```

Plan value, in this order:
1. `J.dig(o, "organization", "rate_limit_tier") as? String`
2. `J.dig(o, "organization", "organization_type") as? String`
3. `"claude_max"` if `account.has_claude_max == true`, `"claude_pro"` if `account.has_claude_pro == true`

For the `"code"` source, Claude Code's own credential already holds it: `claudeAiOauth.rateLimitTier`, then `claudeAiOauth.subscriptionType`. `CodeCredential.document` has it, so no network call is needed. Return `Reading(limits:email:plan:)` from every branch of `read(source:interactive:)`.

**ChatGPT (`codex`).** The `wham/usage` reply has a top-level `"plan_type"` (`"free"`, `"go"`, `"plus"`, `"prolite"`, `"pro"`, `"team"`...). Make `usage(access:account:)` return it with the limits (`J.find(r, keys: ["plan_type"]) as? String`). As a fallback, use the id token claim `J.dig(claims, "https://api.openai.com/auth", "chatgpt_plan_type") as? String`, which `read(source:)` already decodes for the email. Return `Reading(limits:email:plan:)`.

Never log either value. `Diagnostics.log` lines stay as they are.

## 5. `PopoverView.swift`: the entry point and the page

State, next to `feedback`:

```swift
@State private var showingHistory = false
```

In `body`'s `ZStack`, add a branch after `adding` and before the `detailID` branch:

```swift
} else if showingHistory {
    UsageHistoryPage(store: store, back: { withAnimation(Motion.morph) { showingHistory = false } })
        .modifier(MeasureHeight())
        .transition(pushed)
```

In `main`, the row with Add app becomes (Figma screen 14):

```swift
HStack {
    if !store.connected.isEmpty {
        Button { withAnimation(Motion.morph) { showingHistory = true } } label: {
            ButtonText("View usage history", systemImage: "calendar")
        }
        .secondaryButton()
        .help("Day-by-day use and a plan check")
    }
    Spacer()
    // Add app button exactly as before
}
```

The two buttons must fit the 308pt row. Check the snapshot. If they don't fit, shorten the label to "Usage history" rather than squeezing the buttons.

**Tall pages.** The history page is about 770pt tall. The popover follows its content (`sizingOptions = .preferredContentSize`). On screens where it can't fit (visible height < page + 60), keep the header and app switcher fixed and let the cards scroll. Cap the height at `NSScreen.main.visibleFrame.height - 80`.

## 6. `Developer.swift`: sample history and Start fresh

- Under **Screens**, add "Usage history (sample)". It shows `UsageHistoryPage` for a `Store.preview()` store after `fillSample("claude")` and `fillSample("codex")`, the same way the other Screens entries open. Never fill the real store: `fillSample` refuses a history that has a file.
- In `devStartFresh()`, before relaunching, run `try? FileManager.default.removeItem(at: UsageHistory.defaultFile)`.

## 7. `SelfTest.swift`: checks (run by `make_dmg.sh` on every build)

Add them after the account checks:

```swift
// Usage history (v5)
let noon = Calendar.current.date(from: DateComponents(year: 2030, month: 1, day: 8, hour: 12))!
let weekEnd = noon.addingTimeInterval(3 * 86400)
func week(_ used: Double, resets: Date?) -> [UsageLimit] {
    [UsageLimit(kind: .long, label: "Week", percentLeft: 100 - used, resetsAt: resets)]
}
let h = UsageHistory(file: nil)
h.record("claude", account: "a", limits: week(10, resets: weekEnd), at: noon)
check("History: the first reading is only a starting point", h.day("claude", noon)?.used == 0)
h.record("claude", account: "a", limits: week(16, resets: weekEnd), at: noon.addingTimeInterval(600))
check("History: use between two readings counts", abs((h.day("claude", noon)?.used ?? 0) - 6) < 0.01)
h.record("claude", account: "a", limits: week(15.8, resets: weekEnd), at: noon.addingTimeInterval(1200))
check("History: a small dip is not counted as use", abs((h.day("claude", noon)?.used ?? 0) - 6) < 0.01)
let after = weekEnd.addingTimeInterval(600)
h.record("claude", account: "a", limits: week(3, resets: weekEnd.addingTimeInterval(7 * 86400)), at: after)
check("History: a new week counts what was used since it reset", abs((h.day("claude", after)?.used ?? 0) - 3) < 0.01)
h.record("claude", account: "b", limits: week(50, resets: weekEnd.addingTimeInterval(7 * 86400)), at: after.addingTimeInterval(600))
check("History: switching accounts never counts the other account's total", abs((h.day("claude", after)?.used ?? 0) - 3) < 0.01)
check("History: Light, Moderate and Heavy days",
      DayUsage(used: 5).tier == .light && DayUsage(used: 12).tier == .moderate
      && DayUsage(used: 22).tier == .heavy && DayUsage(used: 1, hitLimit: true).tier == .heavy)
check("Plans: Claude tiers map to Max and Ultra, a bare \"max\" asks",
      PlanCatalog.candidates(app: "claude", reported: "default_claude_max_5x").map(\.id) == ["claude.max"]
      && PlanCatalog.candidates(app: "claude", reported: "default_claude_max_20x").map(\.id) == ["claude.ultra"]
      && PlanCatalog.candidates(app: "claude", reported: "claude_max").count == 2
      && PlanCatalog.candidates(app: "claude", reported: "claude_team").isEmpty)
check("Plans: ChatGPT plus and prolite map, a bare \"pro\" asks",
      PlanCatalog.candidates(app: "codex", reported: "plus").map(\.id) == ["codex.plus"]
      && PlanCatalog.candidates(app: "codex", reported: "prolite").map(\.id) == ["codex.pro5x"]
      && PlanCatalog.candidates(app: "codex", reported: "pro").count == 2)
let sc = UsageHistory(file: nil); sc.fillSample("claude")
check("Plan check: the sample Max user is told Pro saves 80%",
      PlanAdvice.make(app: "claude", history: sc).verdict == .switchDown(to: PlanCatalog.plan("claude.pro")!, savePercent: 80))
let sg = UsageHistory(file: nil); sg.fillSample("codex")
check("Plan check: the sample Plus user is a good fit", PlanAdvice.make(app: "codex", history: sg).verdict == .goodFit)
let fresh = UsageHistory(file: nil)
fresh.record("claude", account: "a", limits: week(5, resets: weekEnd), at: noon)
check("Plan check waits for two weeks of history",
      PlanAdvice.make(app: "claude", history: fresh, now: noon).verdict == .needsHistory(days: 1))
```

Add layout checks next to "Popover lays out":

```swift
store.history.fillSample("claude"); store.history.fillSample("codex")
check("Usage history lays out", fits(UsageHistoryPage(store: store, back: {})))
check("Plans page lays out", fits(PlansPage(store: store, history: store.history, app: "claude", back: {})))
```

Also add the reply-parsing checks for the plan fields. Use a Claude profile with `organization.rate_limit_tier` and a `wham/usage` reply with `plan_type`, through whatever parse functions you add in step 4.

## 8. Snapshots and previews

- In `SelfTest.snapshots(to:)`, add shots of the history page (Claude, ChatGPT; dark and light) and the plans page, 340pt wide. Use a preview store with `fillSample`. These go to `build-snapshots/`. Compare them with `figma/popovers-2x/`.
- In `Previews.swift`, add `#Preview("Usage history, Claude")`, `#Preview("Usage history, ChatGPT")` (pass `startApp: "codex"`) and `#Preview("Claude plans")`, with `previewDesk()` like the popover previews.

## 9. `README.md`

Add a short "Usage history" section in the same plain voice:
- what it shows
- that it's built from TAB's own readings
- that it's kept 6 months on this Mac and deleted when an app is removed
- that Plan check is an estimate and never changes a plan
