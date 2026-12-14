# Usage History: design spec

The source of truth is the Figma file **Mati-TUM** (`7j5SPS8Wz0Ns2N5r2bzZUw`), page **TAB · Usage history**. This spec writes down every value in it so the build can match without opening Figma. The pictures are in `figma/`:

| File | What it is |
|---|---|
| `figma/popovers-2x/*.png` | Each screen's popover, cropped at 2x. **Compare against these.** |
| `figma/screens/*.png` | Full 1440×900 desktop at 2x (the plans screen is 1x) |
| `figma/pdf/*.pdf` | Vector exports from Figma (selectable text) |
| `figma/components/*.png` | Component sheets: calendar day states, month picker, month menu, app switcher, tooltip |

The design is drawn in Dark Mode. TAB follows Light and Dark Mode, so the build uses system colors and TAB's `Palette` / `Pill` values. Those match the Figma values in Dark Mode (see the color table).

---

## Figma links

Open any node with `https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=<id with - instead of :>`.

| Screen or component | Node | Link |
|---|---|---|
| Section with all v5 screens | `158:1325` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=158-1325) |
| 14 · Popover, View usage history button | `158:1326` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=158-1326) |
| 15 · Usage history, Claude | `158:1368` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=158-1368) |
| 15 · Usage history, Claude · hovering a day | `163:1631` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=163-1631) |
| 15 · Usage history, Claude · month list open | `163:1459` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=163-1459) |
| 15 · Usage history, ChatGPT | `163:1803` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=163-1803) |
| 17 · Claude plans, recommendation | `78:672` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=78-672) |
| Components frame | `72:13` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=72-13) |
| Calendar day (19 variants) | `73:141` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=73-141) |
| Month picker (Default, Open) | `162:1467` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=162-1467) |
| Month menu | `162:1468` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=162-1468) |
| App switcher (Claude, ChatGPT) | `165:2442` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=165-2442) |
| Day tooltip (Light, Moderate, Heavy) | `165:2473` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=165-2473) |
| Stat tile | `165:2474` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=165-2474) |
| App badge | `73:57` | [open](https://www.figma.com/design/7j5SPS8Wz0Ns2N5r2bzZUw/Mati-TUM?node-id=73-57) |

The team's original TAB file (`tdIBRqSVMxOCNeuIQNyOxy`, page "Prototype · TAB flow v4") is where the popover, buttons, segmented control and water circles come from. The app's code already matches it.

**Superseded, don't build:** the "TAB v5 · Usage history" section (`78:791`) has older screens 15 ("all apps", with a "Most used" card) and 16. The new design shows one app at a time on purpose: adding apps together is misleading, because each plan has its own limits. Only screen **17** (plans) from that section is still current.

---

## Type and color

Figma uses SF Pro in points. Use the macOS text styles. They come out at the same sizes and scale with the system.

| Figma | SwiftUI |
|---|---|
| Semibold 15 (page titles) | `.title3.weight(.semibold)` |
| Semibold 13 (card titles, values) | `.body.weight(.semibold)` |
| Medium 13 (names, chips, month) | `.body.weight(.medium)` |
| Regular 12 (subtitles, right-side notes) | `.callout` |
| Regular / Medium 11 (legend, note, weekdays, tooltip date) | `.subheadline` |
| Semibold 15 (stat tile value) | `.title3.weight(.semibold)` + `.monospacedDigit()` |
| Day numbers, 12 Medium (Semibold for today and selected) | `.system(size: 12, weight: …)` + `.monospacedDigit()` |

| Figma (Dark) | Code |
|---|---|
| white 85–90% text | `.primary` |
| white 50–55% text | `Palette.subtitle` |
| white 42% text | `Palette.faint` |
| card fill white 5%, radius 18, padding 12 | `Card { }` (it uses `.fill.tertiary`) |
| popover `#262629` 80% + blur | the system popover (already there) |
| blue water `#4FA3FF` | `Pill.blueLiquid` |
| amber water `#FFB800` | `Pill.amberLiquid` (text: `Palette.amberText`) |
| red water `#FF6165` | `Pill.redLiquid` (text: `Palette.redText`) |
| green `#5EDB82` ("Change to save 80%", best fit) | `Pill.greenText` / `Pill.greenLiquid` |
| today ring and primary button `#3478F6` | `Color.accentColor` |
| tooltip card `#3A3A3C` | `Palette.tipFill` |
| controls fill white 8%, selected 16% | `Color.primary.opacity(0.08 / 0.16)`, the same as `SegmentedChoice` |

---

## Screen 14: the entry point

Picture: `figma/popovers-2x/14-popover-view-usage-history-button.png`

The main popover, unchanged except for its bottom row:
- **"View usage history"**: a secondary capsule button with the `calendar` symbol, on the **left**.
- **Add app**: unchanged, on the right.
- Both are 28pt tall, in a 308pt-wide row. Hide the history button when no app is connected.
- The blue "New in v5" box beside the popover in Figma is a design note, not UI.

## Screen 15: Usage history (one app at a time)

Pictures: `15-usage-history-claude.png`, `15-usage-history-chatgpt.png`, `…-hovering-a-day.png`, `…-month-list-open.png`

The popover is 340pt wide, with padding 16 and **12pt** between sections. Top to bottom:

### Header
A back button (28pt circle, `chevron.left`, `iconButton()`), a 10pt gap, then **"Usage history"** (title3 semibold). Back returns to the main popover with the push transition the detail page uses.

### App switcher (`AppSwitcher`)
- **Chips:** one per connected app TAB can read, in connection order, 6pt apart.
- **Chip size:** 32pt tall, radius 16, padding 5 left and 13 right. A 22pt app badge, 7pt gap, then the name.
- **Selected chip:** fill white 14%, 1pt stroke white 20%, name semibold at full strength.
- **Other chips:** fill white 5%, name medium at 55%, badge at 55% opacity.
- **More than 3 apps:** the row scrolls sideways.
- **No "All apps" option. This is deliberate.**

### Plan check card
- **Header:** "Plan check" (semibold 13) on the left, "Last 30 days" (12, faint) on the right.
- **Row:** 28pt app badge, then a stack of the plan name ("Claude Max", "ChatGPT Plus", medium 13) over the line below. On the right, the use label (12, subtitle): **Very low use / Good use / Heavy use / Near the limit**.

The line under the plan name depends on the advice:

| Advice | Line under the plan name |
|---|---|
| A cheaper plan fits | **"Change to save 80%"** in green semibold 12. A link that opens screen 17 |
| Running out | "Ran out on 4 days. See Ultra" in amber. Opens screen 17 |
| Under 14 days of history | "Ready after 2 weeks of history · 5 of 14 days" |
| Plan unknown or ambiguous | a menu: "Which plan are you on?" |
| Good fit | nothing (as in the ChatGPT screen) |

Right-clicking the row lets the person pick their plan.

### Calendar card (`UsageCalendar`)
Card padding 12, **10pt** between its rows.

**1. Month picker row (28pt tall):**
- **Month pill:** fill white 8% (16% while the menu is open), radius 14, padding 12 left and 11 right. "November 2026" (semibold 13), a 6pt gap, then `chevron.down` (9pt bold, secondary).
- **Arrows:** a spacer, then two 28pt `iconButton()` circles 6pt apart, `chevron.left` and `chevron.right`.
- **Disabled arrows:** back on the oldest month with history; forward on the current month (Figma shows it at 35%).
- **Clicking the pill** opens a **native NSMenu** below it: up to 6 months newest first, a check on the month shown, a separator, then a dimmed "TAB keeps 6 months of history". The Figma menu (`month-menu.png`) shows the intended content. A native menu gets the system look, keyboard and VoiceOver for free.

**2. Weekday row:** 11pt medium at 42%, one letter per column, starting on the Mac's first weekday (`Calendar.current.firstWeekday`; Sunday in the US).

**3. Grid:**
- 7 columns 4pt apart (284pt inner width gives about 37pt columns), rows 4pt apart.
- Leading empty cells before day 1.
- A 30-day month starting Sunday has 5 rows; some months have 6.

**4. Day cell (`DayCell`, 37×37 circle):**
- The main tank at its lowest point that day (`TankFill`, shared with the usage tiles): base `#1C1C1E`, tint at 22%, back wave at 45%, solid water. Blue `#4FA3FF`, yellow `#FFB800`, red `#FF6165`, by the person's alert levels. Water height is the real % left (never under 12%, like the tiles).
- The waves don't move: 42 moving waves would cost too much.
- Number SF Pro Bold 13, white. No reading: dashed empty circle, number at 55%. Future days: fill 5%, number at 28%.
- **Rings (2pt, inside):** selected day white (black in Light Mode); today accent blue; hovered day 60% at 1.5pt. Selected wins over today.
- Clicking a past day selects it. Future days are disabled.

**5. Legend row:** "Plenty", "Low", "Almost out", each with an 8pt dot in the water color and a 5pt gap, 14pt between items. Then a spacer and "Today" with a 9pt accent ring. 11pt at 50%.

### Hover tooltip (`DayTooltip`)
Picture: `15-usage-history-claude-hovering-a-day.png`, component `day-tooltip-light-moderate-heavy.png`

- **Shown when:** the pointer is over a day with a reading.
- **Position:** above the day, the arrow (14×7) pointing at its center, kept inside the card (it may overhang by 6pt).
- **Card:** `Palette.tipFill`, radius 9, 0.5pt stroke at 12%, shadow black 35%, radius 16, y 6. Padding 8 top and bottom, 10 sides. 118pt wide.
- **Line 1:** "Thu, Nov 19" (11 medium, subtitle).
- **Line 2:** **"75% left"** (semibold 13, blue, or the amber and red text colors).
- The hovered day also gets the white 60% ring.
- **Never shows** for days with no reading or future days. No hit testing.

### Selected day card
- **Header:** "Tuesday, Nov 24" (semibold 13) on the left, the metric menu on the right (12, subtitle): **"Weekly limit"** or **"5-hour sessions"**. It is plain text when the app has no session limit.
- **Row:** 28pt badge, then the app name (medium 13), then a spacer, then the value (semibold 13).

| Metric | Value | Subtitle |
|---|---|---|
| Weekly limit | the day's lowest point, "96% left", or "—" | none, or "A limit ran out" |
| 5-hour sessions | the day's lowest session point, "40% left" | "3 sessions · highest point" |

The calendar follows this menu.

When the day has no use, the subtitle reads "No use recorded" ("Nothing yet today" for today).

### This month card
- **Header:** "This month" (semibold 13), or the month name for past months. On the right, "Claude · November" (12, faint).
- **Tiles:** three stat tiles, 8pt apart, each filling the width. Tile fill white 5%, radius 12, padding 8 top and bottom, 10 sides. Value in title3 semibold over the label (11, subtitle).
  - **"21" / "active days"**
  - **"5%" / "used per day"** (the average share on active days)
  - **"Nov 23" / "lowest day"** (the day with the least left)

The sample numbers in Figma: Claude 21 / 5% / Nov 19, ChatGPT 25 / 11% / Nov 24.

## Screen 17: plans (opened from Plan check)

Picture: `figma/popovers-2x/17-claude-plans-recommendation.png`

- **Header:** back button, then **"Claude plans"**.
- **Intro (12, subtitle):** "Based on your last 30 days of Claude. The bar shows how much of each plan your usual week would fill."
- **Plan rows:** one card per plan, 8pt apart. Each has:
  - the name (semibold 13), then the price (12, subtitle), then a spacer, then a tag (a capsule with an 11pt semibold label):
    - **"Current"**: accent color
    - **"Best fit · save $80"**: green; this row also gets a 1pt green 45% outline
    - **"Too small"**: neutral
  - a 6pt fit bar showing how much of that plan a usual week would fill. Green for the cheaper plan that fits, blue for the current plan and bigger ones, red when it wouldn't fit.
  - one line (12, subtitle), for example "Your usual week fills about 70%. Busiest week, about 90%." or "Your plan now. You use about 14% of it."
- **"What you get for what you pay" card:**
  - "Now · Max", "$14 of $100", blue bar
  - "On Pro", "$14 of $20", green bar
- **Note (11, faint):** "Estimates from TAB's own readings. Prices as listed on claude.com on <date>. TAB never changes your plan."
- **Buttons, on the right:** "Not now" (secondary) and **"Switch to Pro on claude.ai"** (primary). The primary button opens `https://claude.ai/settings/billing` (ChatGPT: `https://chatgpt.com/#pricing`) in the browser.

**The plan names in this Figma frame are out of date.** The frame shows "Max 5x $100" and "Max 20x $200". In late October 2026 Anthropic renamed them: **Max** ($100, 5× Pro every 5 hours and every week) and **Ultra** ($200, 10× Pro every week, no 5-hour limit for verified accounts). Build from `PlanCatalog`, not from the frame's labels. See DATA_AND_LOGIC.md.

---

## Motion and accessibility

- Page pushes use `Motion.morph` with the detail page's `.move(edge: .trailing)` + opacity transition. Selection changes use `Motion.standard`. The tooltip fades in 0.12s.
- Reduce Motion: nothing in this feature moves on its own.
- **VoiceOver labels:**
  - each day: "Thursday, November 19, moderate use, 12 percent of your Claude plan"
  - app chips: the app name, with the selected trait
  - the month pill: "Month, November 2026"
  - the arrows: "Previous month" / "Next month"
- **Keyboard:** every control is a real Button or Menu, so Tab and Space work. The month menu is a native menu.
- **Help tooltips (`.help`):** on the arrows, the month pill, the chips, the legend (it explains the tiers) and the Switch button.
