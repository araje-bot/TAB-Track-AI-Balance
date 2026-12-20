# Prompt for Claude Code: add Usage History to TAB

> Paste everything below the line into Claude Code, started in an empty folder, with this kit folder (`TAB-usage-history-kit/`) sitting next to where the repo will be cloned. Or start Claude Code inside the kit folder.

---

You're adding a new feature, **Usage History**, to **TAB (Track AI Balance)**. TAB is a macOS menu bar app (SwiftUI + AppKit, a Swift package, macOS 13+) that shows how much of each AI plan (Claude, ChatGPT, Cursor…) is left. The feature is fully designed in Figma, and this kit holds everything you need: the spec, the data rules, pictures of every screen and component, and a first draft of the Swift code. Work carefully. I want this to match the design closely and ship with as few bugs as possible.

## 0. Set up the repo

1. I'm already signed in to GitHub here. Fork `https://github.com/araje-bot/TAB-Track-AI-Balance` to my account and clone it (`gh repo fork araje-bot/TAB-Track-AI-Balance --clone --remote`). If my fork already exists, clone that instead and pull `main` from `upstream`. **Never push to `araje-bot`.**
2. Create a branch `feature/usage-history` from `main`.
3. Copy this whole kit into the repo at `docs/usage-history/`: `PROMPT.md`, `DESIGN_SPEC.md`, `DATA_AND_LOGIC.md`, `figma/`, `code/`. Don't name anything `CLAUDE.md` or `HANDOFF.md`, because the repo's `.gitignore` drops those.
4. Commit: "Add usage history design kit".

## 1. Read before you write code

**From the kit (`docs/usage-history/`):**
- `DESIGN_SPEC.md`: every size, color, string and state, plus Figma node links.
- `DATA_AND_LOGIC.md`: how the daily numbers are built from TAB's existing readings, storage, privacy, the plan catalog (prices checked Dec 8, 2026) and the Plan check math.
- `code/INTEGRATION.md`: the exact edits to existing files.
- `code/*.swift`: draft code (see section 3).
- **Look at every image** in `figma/popovers-2x/` (each screen at 2x) and `figma/components/`. The PDFs in `figma/pdf/` are vector versions of the same screens.

**From the repo:**
- `README.md` ("How TAB works", privacy promises) and `docs/SYNC-PLAN.md` ("Rules every new reader follows").
- `Sources/Tab/`: `Store.swift`, `Accounts.swift`, `Models.swift`, `Providers.swift` (`ClaudeProvider`, `CodexProvider`, `JWT`, `J`), `PopoverView.swift` (pages, `DetailView`, `MeasureHeight`, `TipBubble`, `BubbleShape`), `Components.swift` (`WaveShape`, `LiquidDot`, `MenuAnchor`, `ActionItem`, `AppMenuItems`), `Glass.swift` (`Card`, button styles, `SegmentedChoice`, `ControlMetrics`), `Util.swift` (`Palette`, `Pill`, `Format`, `Diagnostics`), `SelfTest.swift`, `Previews.swift`, `Developer.swift`, `dev.sh`.

Then give me a short summary, 10 bullets at most: how the feature fits the code, and **anything in the kit that contradicts the code**. Keep going after that without waiting for me, unless something is a real blocker.

## 2. What you're building

Full detail is in `DESIGN_SPEC.md`. In short:

1. **Screen 14, the entry point.** The main popover gets a **"View usage history"** button (secondary capsule, `calendar` symbol) to the left of **Add app**. It opens the history page with the same push transition as an app's detail page.
2. **Screen 15, Usage history, one app at a time.** There is **no "All apps" view, on purpose**: each plan has its own limits, so adding apps together is misleading. Top to bottom:
   - **Header:** back button, then "Usage history".
   - **App switcher:** chips with each app's logo, then the note "One app at a time. Each AI has its own plan and limits, so TAB never adds them together."
   - **Plan check card:** plan name, then "Change to save 80%" or other advice, then "Very low use" / "Good use"….
   - **Calendar card:**
     - the month pill opens a native month menu (last 6 months, check on the current one, "TAB keeps 6 months of history")
     - ‹ › arrows that disable at the ends
     - weekday letters
     - a grid of round day "tanks" filled with water: **blue = light, amber = moderate, red = heavy**
     - today ring, selected ring, and a legend
   - **Hover tooltip** on a day: "Thu, Nov 19 · **12%** of your Claude plan · Weekly limit · Max".
   - **Selected day card:** a "Weekly limit / 5-hour sessions" menu and the value.
   - **This month card:** active days, avg. day, heaviest day.
3. **Screen 17, Claude plans** (or ChatGPT plans), opened from Plan check:
   - one row per plan: price, tag, fit bar, one line
   - a "What you get for what you pay" card
   - "Not now" and "Switch to Pro on claude.ai", which only opens the website
   - **Use the current plan names** from `PlanCatalog`: Claude Free / Pro / Max / **Ultra**. The Figma frame still says "Max 5x / Max 20x" (renamed in Oct 2026).
4. **The data behind it.** A local diary of daily use per app, built **only from readings TAB already takes**, and the plan each service already reports. **No new network calls.**

## 3. The draft code

`code/UsageHistory.swift`, `code/Plans.swift`, `code/UsageHistoryView.swift` and `code/PlansView.swift` were written against TAB 0.2.6's real APIs, **but without a compiler** (they were drafted off a Mac).

- Move them into `Sources/Tab/`.
- Apply `code/INTEGRATION.md`.
- Build, and fix whatever the compiler and the self-test find.
- Keep the behavior in `DATA_AND_LOGIC.md` and the look in `DESIGN_SPEC.md`.

If you see a cleaner way that fits TAB's existing patterns better, take it and tell me what you changed and why. Don't remove behavior to make something compile.

## 4. Rules (match the codebase)

**Platform:**
- Swift 5.9, deployment target macOS 13. Guard macOS 14 and 26 APIs with `#available`, as `Glass.swift` does. No new packages or dependencies.

**Look:**
- Use TAB's own pieces: `Card`, `.iconButton()`, `.secondaryButton()`, `.primaryButton()`, `ButtonText`, `LiquidDot`, `WaveShape`, `BubbleShape`, `MenuAnchor` + `NSMenu` (like `AppMenuItems.show`), `Motion`.
- Use `Palette` and `Pill` colors, and the system text styles in the spec's mapping table.
- It must look right in **Light and Dark Mode**. Add no raw hex colors outside `Pill` and `Palette`.
- **Accessibility:** VoiceOver labels on days, chips, the month pill and the arrows; real Buttons and Menus for the keyboard; `.help` tooltips; nothing that moves on its own (Reduce Motion).

**Privacy (`README.md`, `SYNC-PLAN.md`):**
- Read numbers only.
- Never log plan names, emails or history values.
- The history file lives in the app's Application Support folder (0600).
- Removing an app removes its history.
- Developer > Start fresh deletes it.
- Previews, sample data and the self-test never write it.
- The undocumented plan fields must never make a reading fail. If they're missing or odd, Plan check asks the person instead.

**Scope:**
- Don't change unrelated behavior: sign-in paths, `minGap` rate limits, the pill, onboarding, signing scripts.

**Comments:** write them in the repo's voice: short plain sentences that say *why*, tagged `(v5)` where it helps.

**Tests:** every rule in `DATA_AND_LOGIC.md` that can be checked without the network gets a `SelfTest` check (`code/INTEGRATION.md` §7 has a starting set).

## 5. Order of work (commit after each step)

1. **Data layer.**
   - Add `UsageHistory.swift` and `Plans.swift`.
   - Make the `Reading.plan`, `Store.history`, `setReading(…, plan:)` and `disconnect` edits.
   - Add the self-test checks.
   - Run `swift build`, then `./dev.sh --no-run --no-shots --test`. All checks must pass.
2. **Plan fields from the services.**
   - Claude: the profile's `organization.rate_limit_tier` / `organization_type` / `account.has_claude_*`, through one cached profile read shared with the email; Claude Code's `rateLimitTier` / `subscriptionType`.
   - ChatGPT: `wham/usage` `plan_type`, plus the id token's `chatgpt_plan_type`.
   - Add parse tests with sample replies.
3. **Views.**
   - Add `UsageHistoryView.swift` and `PlansView.swift`, the popover entry button and the page branch.
   - When the page is taller than the screen allows (visible height − 80), keep the header and app switcher fixed and scroll the cards.
4. **Developer and previews.**
   - "Usage history (sample)" under Developer > Screens, using a preview store with `fillSample`.
   - Start fresh deletes the history file.
   - `#Preview`s for Claude, ChatGPT and the plans page.
   - Snapshot shots in `SelfTest.snapshots` (dark and light).
5. **Visual pass. This matters most to me.**
   - Run `./dev.sh`, open `build-snapshots/`, and compare each history and plans shot **side by side** with the matching PNG in `figma/popovers-2x/` (view both images).
   - Fix differences in spacing, sizes, corner radii, colors, weights and wrapping until they match within about 2pt.
   - Then check Light Mode on its own.
   - In the running **TAB Dev**, check by hand:
     - hovering days in the first and last columns and the top row (the tooltip must stay inside the card and point at the day)
     - the month menu and the arrows at both ends
     - switching apps
     - the push and back transitions
     - the popover resizing smoothly
6. **Real data check.**
   - With TAB Dev running and Claude connected, use Claude a little and click Sync twice a few minutes apart.
   - Open Usage history: today's circle should fill a little.
   - Look at `~/Library/Application Support/edu.umd.inst474.tab.dev/usage-history.json`. It must contain only numbers, dates and plan ids.
   - Tell me what plan value Claude and ChatGPT actually reported, so we know the mapping is right.
7. **Prices.**
   - Re-check the plan prices and allowances against the sources listed in `DATA_AND_LOGIC.md` (claude.com/pricing, the Claude Max and Ultra help articles, OpenAI's ChatGPT Pro help article and chatgpt.com/pricing).
   - Update `PlanCatalog` and `checkedOn` if anything changed, and tell me.
8. **README:** add a short "Usage history" section in the README's plain voice.
9. **Pull request.**
   - Push the branch and open a PR **into my fork's `main`**, not araje-bot's.
   - Title: "Usage history: per-app calendar, hover tooltip and plan check".
   - The PR body has: what and why, the snapshot PNGs next to the Figma PNGs, self-test output, and open questions.

## 6. Done means

- [ ] The main popover has "View usage history" left of Add app; it's hidden when no app is connected; both fit the row.
- [ ] The app switcher shows chips plus the "One app at a time…" note. No "All apps" anywhere.
- [ ] The month pill opens a native menu: up to 6 months, a check on the shown one, and the dimmed note. The ‹ › arrows step through months and disable at the ends.
- [ ] The week starts on the Mac's first weekday. Future days are dimmed and can't be clicked. Today has a blue ring and the selected day a white ring.
- [ ] Days are blue, amber or red per the tier rules, with water heights per the formula, and the legend is shown.
- [ ] The hover tooltip shows the date, the % in the tier color and the plan. It is placed correctly at every edge and never shows on empty or future days.
- [ ] The selected-day card has its metric menu, and This month shows correct numbers.
- [ ] Plan check: all states are reachable and correct (switch down, switch up, needs history, which plan?, not compared, good fit). The sample Claude Max user sees "Change to save 80%"; the sample ChatGPT Plus user sees "Good use".
- [ ] Screen 17 uses the current plan names and opens the right billing page. TAB never changes a plan.
- [ ] Removing an app deletes its history, Start fresh deletes the file, and previews and the self-test never write it.
- [ ] `swift build` shows no new warnings, and `./dev.sh --test` passes every check.
- [ ] Snapshots match the Figma PNGs in Dark Mode, and Light Mode looks right.
- [ ] No new network requests: there is no new `URLRequest` / `URLSession` use in the diff beyond reading fields from replies TAB already gets.

## 7. Tell me (don't guess) if

- a real reading shows plan values not in the mapping. Map them, but log nothing.
- you think removing an app should keep its history instead.
- something in the design can't be done with stock SwiftUI and AppKit on macOS 13.
- the plans page buttons can't both fit at 308pt.
