# Usage History: data and logic

This is how the numbers behind the screens are made. Read it before changing `UsageHistory.swift` or `Plans.swift`.

## What the services give TAB

TAB already reads each app's limits as **percent left plus a reset time** (`UsageLimit`):

- **Claude** (`api.anthropic.com/api/oauth/usage`): `five_hour` and `seven_day` utilization. Ultra accounts may have no `five_hour` window.
- **ChatGPT** (Codex sign-in, `chatgpt.com/backend-api/wham/usage`): a primary (5-hour) and a secondary (weekly) window, `used_percent`, reset times. The local Codex session file gives the same numbers.

No service gives a day-by-day history. **TAB has to build it itself** from the readings it already takes: on open, on activity, on wake and on Sync. That takes no new network calls.

## The diary (`UsageHistory.record`)

TAB records every reading of the **account in use** (the one the pill and tiles follow). It tracks the app's **long limit** (`kind == .long`, or `.only` for single-limit apps like Cursor's month).

1. **The first reading** of an app, or the first after switching to another account, is only a starting point. **Nothing is counted**, because TAB can't know when that use happened.
2. **Same window** (the reset time is within an hour of the last one): the day gets `used − last.used`, when that is positive. A small dip is the service correcting itself, not use.
3. **New window** (the reset time moved on; with no reset times, the number fell by more than 5 points): the day gets everything used since that reset (`used`).
4. **Session limit:** the day keeps its highest session use (`peakSession`). It counts session windows with use by their reset time (±2 minutes apart counts as the same window).
5. **Ran out:** if any limit reaches 0% left (≤ 0.5), the day is marked `hitLimit`.
6. **Which day:** use is credited to the local day of the reading. A Mac asleep across midnight credits the next day. That's an accepted estimate.
7. **Ignored readings:** estimates (`isEstimate`) and readings older than the last one.
8. **Kept 6 months**, by calendar month. Older days are pruned on load and on each record.

**Storage:** `~/Library/Application Support/<bundle id>/usage-history.json`. The bundle id keeps "TAB Dev" and TAB apart, as with their settings. The folder is `0700` and the file `0600`. Writes are atomic, 3 seconds after the last change.

The file holds per app: days (`yyyy-MM-dd` → used, session peak, session windows, ran out, window label, lowest % left per limit), the last reading mark, the first-seen date, and the reported and chosen plan. **No emails, no tokens, no prompts.**

**Removing an app in TAB deletes its history** (`Store.disconnect`). That follows TAB's rule that nothing stays behind unseen. Developer > Start fresh deletes the file.

Previews, sample stores and the self-test use `UsageHistory(file: nil)`: memory only, never saved. `fillSample` refuses a history that has a file.

## Calendar days (the tanks)

A calendar day is the main tank at its lowest point that day, for the limit picked in the day card's menu ("Weekly limit" or "5-hour sessions").

- **Saved:** every reading lowers `lowest["long"]` (weekly, monthly or only limit) and `lowest["short"]` (5-hour session) for its day. Estimates and limits whose reset already passed are skipped.
- **Drawn:** with `TankFill`, the same view as the usage tiles and the menu bar pill. Water height is `TankFill.waterLevel(pct)` (never under 12%, like the tiles). Color is `Palette.water(store.level(pct))`, so it follows the person's alert levels (default yellow at 40% or less, red at 25% or less).
- **A day TAB watched with no use** is a full tank.
- **No reading** (before TAB, nothing recorded, or a day saved before TAB kept balances): a dashed empty circle. A balance is never invented. For "5-hour sessions", days saved before keep their session's lowest point as `100 − peakSession`.
- **Tooltip:** "Thu, Nov 19", then "75% left". **Selected day:** "96% left".

`DayUsage.tier` and `fill` (light, moderate, heavy) still exist for the past-activity import's checks but no longer color the calendar.

## Month numbers ("This month")

- **Active days:** days with any use.
- **Used per day:** the mean `used` over active days.
- **Lowest day:** the day with the least left for the picked limit.
- **Heaviest day:** the day with the most `used`.
- **The month menu:** this month and the 5 before it, but never months before TAB first recorded the app.
- **The arrows** stay inside that list.

## Plans (`PlanCatalog`)

**Checked December 8, 2026.** Re-check before shipping and update `checkedOn`.

| App | Plan | Price (monthly) | Weekly allowance | 5-hour allowance |
|---|---|---|---|---|
| Claude | Free | $0 | ≈0.2× Pro (TAB's estimate; Anthropic only says "Limited") | ≈0.2× |
| Claude | Pro | $20 ($17/mo billed yearly) | 1× (base) | 1× |
| Claude | Max | $100 | 5× Pro | 5× Pro |
| Claude | Ultra | $200 | 10× Pro | **no 5-hour limit** (verified accounts) |
| ChatGPT | Free | $0 | not published | not published |
| ChatGPT | Go | $8 | not published | not published |
| ChatGPT | Plus | $20 | 1× (base) | 1× |
| ChatGPT | Pro 100 | $100 | not published ("more usage") | not published |
| ChatGPT | Pro 200 | $200 | not published | not published |
| ChatGPT | Pro 500 | $500 | not published | not published |

**Ultra was called "Max 20x" until late October 2026,** and Max was "Max 5x". The Figma plans frame still shows the old names.

**Sources:**
- Claude pricing: https://claude.com/pricing (Free, Pro, Max, Ultra)
- Max plan: https://support.claude.com/en/articles/11049741 ("five times the Pro plan's usage every five hours and every week")
- Ultra plan: https://support.claude.com/en/articles/17728952 (Max 20x renamed Ultra; 10× Pro weekly; no 5-hour limit for verified accounts; $200)
- Pro plan: https://support.claude.com/en/articles/8325606 ($20/month US)
- ChatGPT Pro tiers: https://help.openai.com/en/articles/9793128 (Pro 100 $100, Pro 200 $200, Pro 500 $500; each "includes more usage" than the one below, no multiple of Plus given. Re-checked Dec 8, 2026: the 5×/20× multiples are no longer published, so TAB doesn't compare Pro tiers.)
- ChatGPT Go: https://openai.com/index/introducing-chatgpt-go ($8/month US)
- ChatGPT pricing: https://chatgpt.com/pricing

## Which plan the person is on

| App | Where | Field | Values seen |
|---|---|---|---|
| Claude | `GET api.anthropic.com/api/oauth/profile` (TAB already calls it for the email) | `organization.rate_limit_tier` | `default_claude_max_5x`, `default_claude_max_20x` |
| | | `organization.organization_type` | `claude_max`, `claude_pro`, `claude_team`, `claude_enterprise` |
| | | `account.has_claude_max`, `account.has_claude_pro` | booleans |
| Claude | Claude Code credential (`claudeAiOauth` in the Keychain or `~/.claude/.credentials.json`) | `rateLimitTier`, `subscriptionType` | `max`, `pro` |
| ChatGPT | `wham/usage` reply | `plan_type` (top level) | `free`, `go`, `plus`, `prolite` (the $100 Pro), `pro`, `team` |
| ChatGPT | Codex id token (JWT, already decoded for the email) | `https://api.openai.com/auth` → `chatgpt_plan_type` | same values |

`PlanCatalog.candidates` turns a value into the plans it can mean:

| Value | Plans |
|---|---|
| contains `20x` or `ultra` | Ultra |
| contains `5x` | Max |
| bare `max` / `claude_max` | **ask** (Max or Ultra) |
| `pro` (Claude) | Pro |
| team / enterprise | not compared |
| `plus` | Plus |
| `prolite` | Pro 100 |
| bare `pro` (ChatGPT) | **ask** (Pro 100, 200 or 500) |

The person's own pick (Plan check menu or right-click) always wins over what the service reports.

These fields are undocumented, like the usage calls TAB already uses. The code must accept anything, never fail a reading because of them, and fall back to asking.

## Plan check (`PlanAdvice.make`)

1. **Too new:** fewer than **14 days** recorded → "Ready after 2 weeks of history".
2. **Weekly totals:** sums of the last 4 seven-day blocks ending today. A block with fewer than 5 recorded days is skipped. **Usual week** = the median; **busiest** = the max. Both are shares of the *current* plan's weekly limit.
3. **Another plan:** the same use is `share × current.weekly / other.weekly`. The 5-hour limit is checked the same way with each day's session peak over the last 30 days.
4. **A plan fits when:** the busiest week ≤ 90%, the usual week ≤ 75%, and the 5-hour limit would have run out on ≤ 2 days.
5. **Running out** (busiest ≥ 95%, or a limit ran out on ≥ 3 of the last 30 days): suggest the cheapest bigger plan that fits, or the biggest.
6. **Paying for more than you use:** suggest the **cheapest** cheaper plan that fits. "Change to save X%", where X = (current − new) / current.
7. **Otherwise:** good fit.
8. **Use label** (usual week): < 25% Very low use, < 60% Good use, < 85% Heavy use, otherwise Near the limit.
9. **"What you get for what you pay":** price × usual week. For example, Max $100 × 14% = **$14 of $100**. On Pro the same work is 70% of $20 = **$14 of $20**.

Plans with unpublished limits (ChatGPT Free and Go) are never suggested. Their row says the limits aren't published.

## Sample data (previews, Developer menu, self-test)

`fillSample("claude")` and `fillSample("codex")` lay the Figma calendars (October plus November 1–29) back from today.

- **Claude:** day points `[0, 0.5, 1, 11, 22]` per tier. A usual week is 14% of Max, or 70% of Pro, so the advice is **"Change to save 80%"**, as in the design.
- **ChatGPT:** points `[0, 4, 8, 13, 22]`. A usual week is about 61% of Plus, so **Good use, good fit**.

The self-test checks both results.

## Edge cases to handle

- **Claude Ultra:** no `five_hour` window, so no session numbers. The selected-day menu becomes plain "Weekly limit".
- **Apps with one monthly limit** (Cursor, Copilot, Zed): the calendar works (the window is "Month", an even day ≈ 3.3%). There is no Plan check card yet: no catalog, `PlanCatalog.plans(app)` is empty.
- **Account switches** (several Claude or ChatGPT accounts): the diary follows the account in use. The first reading after a switch is a new starting point, so the other account's total is never counted.
- **Readings while TAB is closed:** that use lands in the next reading's day as one block. That's accepted: the week's total stays right even when the split between days is off. Don't add UI for it.
- **Time zones and travel:** day keys use the current time zone at the time of each reading.
- **The first day of use:** the calendar shows empty days until readings arrive. The selected-day card says "Nothing yet today".
- **Clock changes and DST:** use `Calendar.current` for day math everywhere, never `86400 ×` days, except in the self-test's fixed dates.
