import SwiftUI
import AppKit

// Usage history page (v5). Figma: "15 · Usage history, Claude", "· hovering a day",
// "· month list open", "15 · Usage history, ChatGPT". See DESIGN_SPEC.md.
//
// Built only from TAB's own pieces (Card, LiquidDot, WaveShape, BubbleShape, iconButton, MenuAnchor,
// ActionItem, Palette, Pill, Motion), in system text styles, so it follows Light and Dark Mode.

/// A "% left" in its tank's color, readable on TAB's cards (amber and red use the text shades).
enum HistoryColor {
    static func text(_ l: Level) -> Color {
        l == .ok ? Pill.blueLiquid : Palette.text(l)
    }
}

/// What the selected-day card shows: the share of the long limit, or the 5-hour sessions.
enum DayMetric: String, CaseIterable, Identifiable {
    case limit, sessions
    var id: String { rawValue }
}

@MainActor
struct UsageHistoryPage: View {
    @ObservedObject var store: Store
    @ObservedObject var history: UsageHistory
    var back: () -> Void
    /// "Today". Previews and snapshots pin it to the Figma's day (Sunday, November 29, 2026).
    var now: Date = Date()

    @State private var app: String
    @State private var month: Date
    @State private var selected: Date
    @State private var hovered: Date?
    @State private var metric: DayMetric = .limit
    @State private var showingPlans = false
    @State private var topHeight: CGFloat = 0
    @State private var cardsHeight: CGFloat = 0

    /// `startApp`, `selected` and `hovered` open the page on a given state (previews, snapshots).
    init(store: Store, back: @escaping () -> Void, startApp: String? = nil, now: Date = Date(),
         selected: Date? = nil, hovered: Date? = nil, showingPlans: Bool = false) {
        self.store = store
        self.history = store.history
        self.back = back
        self.now = now
        let apps = Self.historyApps(store)
        _app = State(initialValue: startApp ?? (apps.contains("claude") ? "claude" : apps.first ?? "claude"))
        _month = State(initialValue: UsageHistory.monthStart(now))
        _selected = State(initialValue: Calendar.current.startOfDay(for: selected ?? now))
        _hovered = State(initialValue: hovered.map { Calendar.current.startOfDay(for: $0) })
        _showingPlans = State(initialValue: showingPlans)
    }

    /// Connected apps TAB can read, in the order the person connected them (like the tiles).
    static func historyApps(_ store: Store) -> [String] {
        store.displayOrder.filter { store.readsUsage($0) }
    }

    /// The tallest the popover may get: the screen's visible height less 80pt. Past it, the header
    /// and app switcher stay put and the cards scroll.
    static var maxHeight: CGFloat { (NSScreen.main?.visibleFrame.height ?? 900) - 80 }

    private var pushed: AnyTransition {
        .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .trailing).combined(with: .opacity))
    }

    var body: some View {
        ZStack(alignment: .top) {
            if showingPlans {
                PlansPage(store: store, history: history, app: app, now: now,
                          back: { withAnimation(Motion.morph) { showingPlans = false } })
                    .transition(pushed)
            } else {
                main.transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity),
                                            removal: .move(edge: .leading).combined(with: .opacity)))
            }
        }
    }

    private var main: some View {
        let advice = PlanAdvice.make(app: app, history: history, now: now)
        // 16 above and below the page, 12 between the top and the cards.
        let room = Self.maxHeight - topHeight - 44
        return VStack(spacing: 12) {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    // Icon-only back, like an app's detail page. VoiceOver says "Back".
                    Button("Back", systemImage: "chevron.left", action: back)
                        .iconButton()
                        .help("Back")
                    Text("Usage history").font(.title3.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                AppSwitcher(store: store, apps: Self.historyApps(store), selection: $app)
            }
            .background(HeightReader(height: $topHeight))

            if cardsHeight > 0, topHeight > 0, cardsHeight > room {
                ScrollView(.vertical) { cards(advice) }
                    .frame(height: max(160, room))
            } else {
                cards(advice)
            }
        }
        .padding(16)
        // A different app: the month stays if it has history there, otherwise back to this month.
        .onChange(of: app) { newApp in
            hovered = nil
            if !history.months(newApp, now: now).contains(month) { month = UsageHistory.monthStart(now) }
            if !Self.hasSessions(store, history, newApp) { metric = .limit }
        }
    }

    private func cards(_ advice: PlanAdvice) -> some View {
        VStack(spacing: 12) {
            // Past activity found nothing (or couldn't read the logs): say so, never silently (v5.1).
            if let r = store.pastActivity[app], r.daysFound == 0 {
                Label { Text(r.message).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "clock.arrow.circlepath") }
                    .font(.subheadline)
                    .foregroundStyle(r.folderUnreadable ? Palette.amberText : Palette.subtitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 2)
            }
            if !PlanCatalog.plans(app).isEmpty {
                PlanCheckCard(store: store, history: history, app: app, advice: advice,
                              openPlans: { withAnimation(Motion.morph) { showingPlans = true } })
            }

            // The calendar shows the limit picked in the day card's menu.
            let shown: DayMetric = Self.hasSessions(store, history, app) ? metric : .limit
            UsageCalendar(store: store, history: history, app: app, appName: store.name(app),
                          metric: shown, month: $month, selected: $selected,
                          hovered: $hovered, now: now)

            SelectedDayCard(store: store, history: history, app: app, date: selected, now: now,
                            hasSessions: Self.hasSessions(store, history, app), metric: $metric)

            ThisMonthCard(store: store, history: history, app: app, month: month, metric: shown, now: now)
        }
        .background(HeightReader(height: $cardsHeight))
    }

    /// The app has a 5-hour limit: its latest reading has one, or a day recorded a session.
    /// Claude Ultra and the monthly apps don't, so their day card has no metric menu.
    static func hasSessions(_ store: Store, _ history: UsageHistory, _ app: String) -> Bool {
        if let limits = store.snapshots[app]?.limits { return limits.contains { $0.kind == .short } }
        return history.apps[app]?.days.values.contains { $0.peakSession != nil } ?? false
    }
}

/// Reports a view's own height into a binding, to decide when the cards need to scroll.
private struct HeightReader: View {
    @Binding var height: CGFloat
    var body: some View {
        GeometryReader { g in
            Color.clear
                .onAppear { height = g.size.height }
                .onChange(of: g.size.height) { height = $0 }
        }
    }
}

// MARK: App switcher

/// One chip per app. Apps are never added together: each plan has its own limits.
struct AppSwitcher: View {
    @ObservedObject var store: Store
    let apps: [String]
    @Binding var selection: String

    var body: some View {
        Group {
            if apps.count > 3 {
                ScrollView(.horizontal, showsIndicators: false) { chips }
            } else {
                chips
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var chips: some View {
        HStack(spacing: 6) {
            ForEach(apps, id: \.self) { chip($0) }
        }
    }

    private func chip(_ id: String) -> some View {
        let chosen = id == selection
        return Button { withAnimation(Motion.standard) { selection = id } } label: {
            HStack(spacing: 7) {
                AppBadge(store: store, id: id, size: 22)
                    .opacity(chosen ? 1 : 0.55)
                Text(store.name(id))
                    .font(.body.weight(chosen ? .semibold : .medium))
                    .foregroundStyle(chosen ? Color.primary : Color.secondary)
                    .lineLimit(1)
            }
            .padding(.leading, 5)
            .padding(.trailing, 13)
            .frame(height: 32)
            .background(Capsule().fill(Color.primary.opacity(chosen ? 0.14 : 0.05)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(chosen ? 0.2 : 0), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Show \(store.name(id))'s history")
        .accessibilityLabel(store.name(id))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// An app's logo in a small still water circle (the tiles' look, without the flow).
struct AppBadge: View {
    @ObservedObject var store: Store
    let id: String
    var size: CGFloat = 28

    var body: some View {
        LiquidDot(glyph: store.glyph(id), symbol: store.symbol(id), pct: 55, liquid: Pill.blueLiquid,
                  size: size, flowing: false, glyphScale: 0.5, tintedTank: true)
            .accessibilityHidden(true)
    }
}

// MARK: Plan check

struct PlanCheckCard: View {
    @ObservedObject var store: Store
    @ObservedObject var history: UsageHistory
    let app: String
    let advice: PlanAdvice
    var openPlans: () -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Plan check").font(.body.weight(.semibold))
                    Spacer()
                    Text("Last 30 days").font(.callout).foregroundStyle(Palette.faint)
                }
                HStack(spacing: 10) {
                    AppBadge(store: store, id: app)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.body.weight(.medium)).lineLimit(1)
                        detail
                    }
                    Spacer(minLength: 8)
                    if advice.current != nil, !needsHistory {
                        Text(advice.useLabel).font(.callout).foregroundStyle(Palette.subtitle)
                    }
                }
                .contentShape(Rectangle())
                .contextMenu { planMenuItems }
            }
        }
    }

    private var title: String {
        if let p = advice.current { return "\(store.name(app)) \(p.name)" }
        return store.name(app)
    }

    private var needsHistory: Bool {
        switch advice.verdict {
        case .needsHistory, .needsReadings: return true
        default: return false
        }
    }

    @ViewBuilder private var detail: some View {
        switch advice.verdict {
        case .switchDown(_, let save):
            Button("Change to save \(save)%", action: openPlans)
                .buttonStyle(.plain)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Pill.greenText)
                .help("Compare \(store.name(app)) plans")
        case .switchUp(let to, let days):
            Button(days > 0 ? "Ran out on \(days) days. See \(to.name)" : "Near the limit. See \(to.name)", action: openPlans)
                .buttonStyle(.plain)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Palette.amberText)
        case .needsReadings(let days):
            Text("Ready after a week of TAB's own readings · \(days) of 5 days")
                .font(.callout).foregroundStyle(Palette.subtitle)
                .help("Past days from Claude Code's logs show tokens, not your plan's limit, so Plan check waits for TAB's own readings")
        case .needsHistory(let days):
            Text("Ready after 2 weeks of history · \(min(days, PlanAdvice.minimumDays)) of \(PlanAdvice.minimumDays) days")
                .font(.callout).foregroundStyle(Palette.subtitle)
        case .unknownPlan:
            PopUpText(title: "Which plan are you on?", color: Color.accentColor,
                      items: PlanCatalog.plans(app).map { p in .init(title: "\(p.name) · \(p.priceText)", checked: false) { history.choosePlan(app, planID: p.id) } })
                .help("Tell TAB your plan, so Plan check can compare")
        case .notCompared:
            Text("Team and work plans aren't compared").font(.callout).foregroundStyle(Palette.subtitle)
        case .goodFit:
            EmptyView()
        }
    }

    /// The person can always say which plan they're on (right-click the row).
    @ViewBuilder private var planMenuItems: some View {
        ForEach(PlanCatalog.plans(app)) { p in
            Button("\(p.name) · \(p.priceText)") { history.choosePlan(app, planID: p.id) }
        }
        if history.apps[app]?.chosenPlan != nil {
            Divider()
            Button("Use the plan \(store.name(app)) reports") { history.choosePlan(app, planID: nil) }
        }
    }
}

// MARK: Calendar

/// Where each day sits, for the hover tooltip.
private struct DayAnchorKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

struct UsageCalendar: View {
    @ObservedObject var store: Store
    @ObservedObject var history: UsageHistory
    let app: String
    let appName: String
    /// The limit picked in the day card: the weekly (or only) limit, or the 5-hour session.
    var metric: DayMetric = .limit
    @Binding var month: Date
    @Binding var selected: Date
    @Binding var hovered: Date?
    var now: Date = Date()

    @State private var anchor = MenuAnchor.Holder()
    @State private var menuOpen = false
    private let cal = Calendar.current

    var body: some View {
        Card {
            VStack(spacing: 10) {
                monthPicker
                weekdays
                grid
                legend
            }
            // Above the grid, so a tooltip on the top row can open over the row below it.
            .overlayPreferenceValue(DayAnchorKey.self) { anchors in tooltip(anchors) }
        }
    }

    // Month picker: the month in a capsule that opens the month menu, then back and forward.

    private var months: [Date] { history.months(app, now: now) }

    private var monthPicker: some View {
        HStack(spacing: 6) {
            Button(action: showMonthMenu) {
                HStack(spacing: 6) {
                    Text(Self.monthTitle(month)).font(.body.weight(.semibold))
                    Image(systemName: menuOpen ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 12)
                .padding(.trailing, 11)
                .frame(height: ControlMetrics.round)
                .background(Capsule().fill(Color.primary.opacity(menuOpen ? 0.16 : 0.08)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .background(MenuAnchor(holder: anchor))
            .help("Choose a month")
            .accessibilityLabel("Month, \(Self.monthTitle(month))")
            .accessibilityHint("Opens a list of months")

            Spacer(minLength: 0)

            Button("Previous month", systemImage: "chevron.left") { step(-1) }
                .iconButton()
                .disabled(!canStep(-1))
                .help("Previous month")
            Button("Next month", systemImage: "chevron.right") { step(1) }
                .iconButton()
                .disabled(!canStep(1))
                .help("Next month")
        }
    }

    /// A standard Mac pop-up menu under the month (HIG: pull-down for a choice from a list), with a
    /// check on the month shown and a dimmed note at the end.
    private func showMonthMenu() {
        guard let view = anchor.view else { return }
        let menu = NSMenu()
        for m in months {
            let item = ActionItem(Self.monthTitle(m), symbol: "", action: {
                withAnimation(Motion.standard) { month = m }
            })
            item.image = nil
            item.state = cal.isDate(m, equalTo: month, toGranularity: .month) ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let note = NSMenuItem(title: "TAB keeps \(UsageHistory.keepMonths) months of history", action: nil, keyEquivalent: "")
        note.isEnabled = false
        menu.addItem(note)
        menuOpen = true
        // popUp returns when the menu closes.
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
        menuOpen = false
    }

    private func canStep(_ d: Int) -> Bool {
        guard let m = cal.date(byAdding: .month, value: d, to: month) else { return false }
        return months.contains { cal.isDate($0, equalTo: m, toGranularity: .month) }
    }

    private func step(_ d: Int) {
        guard canStep(d), let m = cal.date(byAdding: .month, value: d, to: month) else { return }
        hovered = nil
        withAnimation(Motion.standard) { month = m }
    }

    // Weekday letters, starting on the Mac's first weekday (Sunday in the US, Monday in Spain).

    private var weekdays: some View {
        let s = cal.veryShortStandaloneWeekdaySymbols
        let f = cal.firstWeekday - 1
        let ordered = Array(s[f...] + s[..<f])
        return HStack(spacing: 4) {
            ForEach(Array(ordered.enumerated()), id: \.offset) { _, d in
                Text(d).font(.subheadline.weight(.medium)).foregroundStyle(Palette.faint)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private var cells: [Date?] {
        guard let range = cal.range(of: .day, in: .month, for: month) else { return [] }
        let lead = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
        return Array(repeating: nil, count: lead) + range.compactMap { cal.date(byAdding: .day, value: $0 - 1, to: month) }
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, d in
                if let d { dayButton(d) } else { Color.clear.frame(height: DayCell.size) }
            }
        }
        .id(UsageHistory.key(month) + app)
        .transition(.opacity)
    }

    /// The day's tank: its lowest % left for the picked limit, nil with no reading.
    private func left(_ d: Date) -> Double? { history.day(app, d)?.tankLeft(metric) }

    private func dayButton(_ d: Date) -> some View {
        let today = cal.isDate(d, inSameDayAs: now)
        let future = !today && d > now
        let l = future ? nil : left(d)
        return Button { withAnimation(Motion.standard) { selected = d } } label: {
            DayCell(day: cal.component(.day, from: d), left: l, level: store.level(l), isToday: today,
                    isSelected: cal.isDate(d, inSameDayAs: selected), isFuture: future,
                    isHovered: hovered.map { cal.isDate($0, inSameDayAs: d) } ?? false)
        }
        .buttonStyle(.plain)
        .disabled(future)
        .anchorPreference(key: DayAnchorKey.self, value: .bounds) { [UsageHistory.key(d): $0] }
        .onHover { inside in
            if inside { hovered = d } else if let h = hovered, cal.isDate(h, inSameDayAs: d) { hovered = nil }
        }
        .accessibilityLabel(Self.spoken(d, l))
    }

    /// The hover tooltip: above the day, its arrow pointing at it, kept inside the card. On the
    /// top row there is no room above, so it opens below the day instead, its arrow pointing up.
    @ViewBuilder private func tooltip(_ anchors: [String: Anchor<CGRect>]) -> some View {
        GeometryReader { g in
            if let h = hovered, let a = anchors[UsageHistory.key(h)], let l = left(h) {
                let r = g[a]
                let w = DayTooltip.width
                // The card's padding is 12; the tooltip may overhang the content by 6.
                let x = min(max(r.midX - w / 2, -6), g.size.width - w + 6)
                let below = r.minY < DayTooltip.height + 2
                DayTooltip(date: h, left: l, level: store.level(l), arrowX: r.midX - x, arrowUp: below)
                    .frame(height: below ? nil : max(r.minY - 1, 0), alignment: .bottom)
                    .offset(x: x, y: below ? r.maxY + 1 : 0)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .id(UsageHistory.key(h))
            }
        }
        .animation(.easeOut(duration: 0.12), value: hovered)
    }

    private var legend: some View {
        HStack(spacing: 14) {
            legendItem(.ok, "Plenty")
            legendItem(.low, "Low")
            legendItem(.out, "Almost out")
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                Circle().strokeBorder(Color.accentColor, lineWidth: 1.5).frame(width: 9, height: 9)
                Text("Today")
            }
        }
        .font(.subheadline)
        .foregroundStyle(Palette.subtitle)
    }

    private func legendItem(_ l: Level, _ t: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(Palette.water(l)).frame(width: 8, height: 8)
            Text(t)
        }
    }

    static func monthTitle(_ d: Date) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return f.string(from: d)
    }

    static func spoken(_ d: Date, _ left: Double?) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        let day = f.string(from: d)
        guard let left else { return "\(day), no reading" }
        return "\(day), \(Int(left.rounded())) percent left"
    }
}

/// One day: the main tank at its lowest point that day, for the picked limit. Full and blue is
/// plenty left; it drains as the balance drops and turns yellow, then red, like the usage tiles.
struct DayCell: View {
    static let size: CGFloat = 37
    let day: Int
    /// The day's lowest % left. Nil: no reading (before TAB, or nothing recorded).
    let left: Double?
    var level: Level = .ok
    var isToday = false
    var isSelected = false
    var isFuture = false
    var isHovered = false

    var body: some View {
        ZStack {
            if isFuture {
                Circle().fill(Color.primary.opacity(0.05))
            } else if let left {
                // The same tank as the usage tiles, held still (42 moving circles would be heavy).
                TankFill(pct: left, liquid: Palette.water(level), size: Self.size)
            } else {
                Circle().strokeBorder(Color.primary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            Text("\(day)")
                .font(.system(size: 13, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(numberColor)
        }
        .clipShape(Circle())
        .overlay { ring }
        .frame(width: Self.size, height: Self.size)
        .contentShape(Circle())
    }

    private var numberColor: Color {
        if isFuture { return Color.primary.opacity(0.28) }
        return left == nil ? Color.primary.opacity(0.55) : .white
    }

    @ViewBuilder private var ring: some View {
        if isSelected {
            Circle().strokeBorder(Color.primary.opacity(0.95), lineWidth: 2)
        } else if isToday {
            Circle().strokeBorder(Color.accentColor, lineWidth: 2)
        } else if isHovered {
            Circle().strokeBorder(Color.primary.opacity(0.6), lineWidth: 1.5)
        }
    }
}

/// "Thu, Nov 19", then "75% left", on TAB's tip card.
struct DayTooltip: View {
    static let width: CGFloat = 118
    /// About how tall it is with its arrow, to tell whether it fits above a day.
    static let height: CGFloat = 60
    let date: Date
    let left: Double
    var level: Level = .ok
    let arrowX: CGFloat
    var arrowUp = false
    private let arrow: CGFloat = 7

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(Self.title(date)).font(.subheadline.weight(.medium)).foregroundStyle(Palette.subtitle)
            Text("\(Int(left.rounded()))% left").font(.body.weight(.semibold)).monospacedDigit()
                .foregroundStyle(HistoryColor.text(level))
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.top, 8 + (arrowUp ? arrow : 0))
        .padding(.bottom, 8 + (arrowUp ? 0 : arrow))
        .frame(width: Self.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            let s = BubbleShape(arrowX: arrowX, arrowUp: arrowUp, arrow: arrow, radius: 9)
            s.fill(Palette.tipFill)
                .overlay(s.stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        }
        .accessibilityElement(children: .combine)
    }

    static func title(_ d: Date) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return f.string(from: d)
    }
}

// MARK: Selected day

struct SelectedDayCard: View {
    @ObservedObject var store: Store
    @ObservedObject var history: UsageHistory
    let app: String
    let date: Date
    var now: Date = Date()
    /// The app has a 5-hour limit, so the card offers "5-hour sessions" too.
    var hasSessions = true
    @Binding var metric: DayMetric

    var body: some View {
        let u = history.day(app, date)
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Self.title(date)).font(.body.weight(.semibold))
                    Spacer()
                    if hasSessions {
                        PopUpText(title: metric == .limit ? limitName(u) : "5-hour sessions", items: [
                            .init(title: limitName(u), checked: metric == .limit) { metric = .limit },
                            .init(title: "5-hour sessions", checked: metric == .sessions) { metric = .sessions },
                        ])
                        .help("Show the day's share of the limit, or its 5-hour sessions")
                        .accessibilityLabel("Show, \(metric == .limit ? limitName(u) : "5-hour sessions")")
                    } else {
                        Text(limitName(u)).font(.callout).foregroundStyle(Palette.subtitle)
                    }
                }
                HStack(spacing: 10) {
                    AppBadge(store: store, id: app)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.name(app)).font(.body.weight(.medium))
                        if let sub = subtitle(u) {
                            Text(sub).font(.callout).foregroundStyle(Palette.subtitle)
                        }
                        if u?.isEstimated == true {
                            Text("Estimated from local logs").font(.subheadline).foregroundStyle(Palette.faint)
                                .help("From \(app == "claude" ? "Claude Code" : "Codex")'s own logs on this Mac, from before TAB was tracking. They show tokens, not your plan's limit.")
                        }
                    }
                    Spacer(minLength: 8)
                    Text(value(u)).font(.body.weight(.semibold)).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func limitName(_ u: DayUsage?) -> String {
        switch u?.window ?? "Week" { case "Month": return "Monthly limit"; case "Day": return "Daily limit"; default: return "Weekly limit" }
    }

    /// "96% left": the day's lowest point for the picked limit, as in the calendar.
    private func value(_ u: DayUsage?) -> String {
        guard let left = u?.tankLeft(metric) else { return "—" }
        return (u?.isEstimated == true ? "≈" : "") + "\(Int(left.rounded()))% left"
    }

    private func subtitle(_ u: DayUsage?) -> String? {
        guard let u, !u.isEmpty else {
            return Calendar.current.isDate(date, inSameDayAs: now) ? "Nothing yet today" : "No use recorded"
        }
        if u.isEstimated {
            let n = u.logSessions ?? 0
            var parts = ["\(TokenFormat.short(u.tokens?.total ?? 0)) tokens"]
            if n > 0 { parts.append("\(n) session\(n == 1 ? "" : "s")") }
            if u.hitLimit { parts.append("a limit ran out") }
            return parts.joined(separator: " · ")
        }
        switch metric {
        case .limit: return u.hitLimit ? "A limit ran out" : nil
        case .sessions:
            if u.peakSession == nil { return "No 5-hour sessions recorded" }
            return u.sessions == 1 ? "1 session · highest point" : "\(u.sessions) sessions · highest point"
        }
    }

    static func title(_ d: Date) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEEMMMd")
        return f.string(from: d)
    }
}

// MARK: This month

struct ThisMonthCard: View {
    @ObservedObject var store: Store
    @ObservedObject var history: UsageHistory
    let app: String
    let month: Date
    var metric: DayMetric = .limit
    var now: Date = Date()

    var body: some View {
        let s = history.summary(app, month: month, metric: metric)
        let isThisMonth = Calendar.current.isDate(month, equalTo: now, toGranularity: .month)
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(isThisMonth ? "This month" : Self.monthName(month)).font(.body.weight(.semibold))
                    Spacer()
                    Text("\(store.name(app)) · \(Self.monthName(month))").font(.callout).foregroundStyle(Palette.faint)
                }
                HStack(spacing: 8) {
                    StatTile(value: "\(s.activeDays)", label: "active days")
                    // Days estimated from tokens only have no share of the limit, so they aren't averaged.
                    StatTile(value: s.knownDays > 0 ? "\(Int(s.averageDay.rounded()))%" : "—", label: "used per day")
                    StatTile(value: s.lowestDay.map { Self.short($0.date) } ?? "—", label: "lowest day")
                }
            }
        }
    }

    static func monthName(_ d: Date) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMM")
        return f.string(from: d)
    }

    static func short(_ d: Date) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f.string(from: d)
    }
}

struct StatTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            Text(label).font(.subheadline).foregroundStyle(Palette.subtitle).lineLimit(1)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Plain text with a small chevron that opens a native menu under it (HIG pull-down), with a
/// check on the current choice. Used where a bordered pop-up button would be too loud (Figma).
struct PopUpText: View {
    struct Item {
        var title: String
        var checked: Bool
        var action: () -> Void
    }
    let title: String
    var color: Color = Palette.subtitle
    let items: [Item]
    @State private var anchor = MenuAnchor.Holder()

    var body: some View {
        Button(action: show) {
            HStack(spacing: 4) {
                Text(title).font(.callout)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(color)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .background(MenuAnchor(holder: anchor))
    }

    private func show() {
        guard let view = anchor.view else { return }
        let menu = NSMenu()
        for i in items {
            let item = ActionItem(i.title, symbol: "", action: i.action)
            item.image = nil
            item.state = i.checked ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }
}

/// Token counts in a few characters: "850", "12K", "1.2M".
enum TokenFormat {
    static func short(_ n: Int) -> String {
        let d = Double(n)
        if d >= 1_000_000_000 { return String(format: "%.1fB", d / 1_000_000_000) }
        if d >= 10_000_000 { return "\(Int((d / 1_000_000).rounded()))M" }
        if d >= 1_000_000 { return String(format: "%.1fM", d / 1_000_000) }
        if d >= 1_000 { return "\(Int((d / 1_000).rounded()))K" }
        return "\(n)"
    }

    /// For VoiceOver: "1.2 million".
    static func spoken(_ n: Int) -> String {
        let d = Double(n)
        if d >= 1_000_000 { return String(format: "%.1f million", d / 1_000_000) }
        if d >= 1_000 { return "\(Int((d / 1_000).rounded())) thousand" }
        return "\(n)"
    }
}
