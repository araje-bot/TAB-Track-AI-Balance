import SwiftUI
import AppKit

// Usage history page (v5). Figma: "15 · Usage history, Claude", "· hovering a day",
// "· month list open", "15 · Usage history, ChatGPT". See DESIGN_SPEC.md.
//
// DRAFT FOR CLAUDE CODE: written against TAB 0.2.6 without a compiler. Build it, fix what the
// compiler finds, then compare `./dev.sh` snapshots with figma/popovers-2x/.
//
// Built only from TAB's own pieces (Card, LiquidDot, WaveShape, BubbleShape, iconButton, MenuAnchor,
// ActionItem, Palette, Pill, Motion), in system text styles, so it follows Light and Dark Mode.

/// The water colors of a day, the same three as the usage circles and the menu bar pill.
enum HistoryColor {
    static func liquid(_ t: DayTier) -> Color {
        switch t {
        case .light: return Pill.blueLiquid
        case .moderate: return Pill.amberLiquid
        case .heavy: return Pill.redLiquid
        case .none: return .clear
        }
    }
    /// Numbers in a day's color, readable on TAB's cards (amber and red use the text shades).
    static func text(_ t: DayTier) -> Color {
        switch t {
        case .light: return Pill.blueLiquid
        case .moderate: return Palette.amberText
        case .heavy: return Palette.redText
        case .none: return .primary
        }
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
    var now: Date = Date()

    @State private var app: String
    @State private var month: Date
    @State private var selected: Date
    @State private var hovered: Date?
    @State private var metric: DayMetric = .limit
    @State private var showingPlans = false

    init(store: Store, back: @escaping () -> Void, startApp: String? = nil, now: Date = Date()) {
        self.store = store
        self.history = store.history
        self.back = back
        self.now = now
        let apps = Self.historyApps(store)
        _app = State(initialValue: startApp ?? (apps.contains("claude") ? "claude" : apps.first ?? "claude"))
        _month = State(initialValue: UsageHistory.monthStart(now))
        _selected = State(initialValue: Calendar.current.startOfDay(for: now))
    }

    /// Connected apps TAB can read, in the order the person connected them (like the tiles).
    static func historyApps(_ store: Store) -> [String] {
        store.displayOrder.filter { store.readsUsage($0) }
    }

    private var pushed: AnyTransition {
        .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .trailing).combined(with: .opacity))
    }

    var body: some View {
        ZStack(alignment: .top) {
            if showingPlans {
                PlansPage(store: store, history: history, app: app,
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
        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                // Icon-only back, like an app's detail page. VoiceOver says "Back".
                Button("Back", systemImage: "chevron.left", action: back)
                    .iconButton()
                    .help("Back")
                Text("Usage history").font(.title3.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }

            AppSwitcher(store: store, apps: Self.historyApps(store), selection: $app)

            if !PlanCatalog.plans(app).isEmpty {
                PlanCheckCard(store: store, history: history, app: app, advice: advice,
                              openPlans: { withAnimation(Motion.morph) { showingPlans = true } })
            }

            UsageCalendar(history: history, app: app, appName: store.name(app),
                          planName: advice.current?.name, month: $month, selected: $selected,
                          hovered: $hovered, now: now)

            SelectedDayCard(store: store, history: history, app: app, date: selected,
                            planName: advice.current?.name, metric: $metric)

            ThisMonthCard(store: store, history: history, app: app, month: month, now: now)
        }
        .padding(16)
        // A different app: the month stays if it has history there, otherwise back to this month.
        .onChange(of: app) { newApp in
            hovered = nil
            if !history.months(newApp, now: now).contains(month) { month = UsageHistory.monthStart(now) }
        }
    }
}

// MARK: App switcher

/// One chip per app, then a note that apps are never added together (AK, 2026-12-08: "all apps"
/// in one calendar was misleading, since each plan has its own limits).
struct AppSwitcher: View {
    @ObservedObject var store: Store
    let apps: [String]
    @Binding var selection: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if apps.count > 3 {
                ScrollView(.horizontal, showsIndicators: false) { chips }
            } else {
                chips
            }
            Label {
                Text("One app at a time. Each AI has its own plan and limits, so TAB never adds them together.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "info.circle")
            }
            .font(.subheadline)
            .foregroundStyle(Palette.subtitle)
            .padding(.leading, 2)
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
            VStack(alignment: .leading, spacing: 10) {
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
        if case .needsHistory = advice.verdict { return true }
        return false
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
        case .needsHistory(let days):
            Text("Ready after 2 weeks of history · \(min(days, PlanAdvice.minimumDays)) of \(PlanAdvice.minimumDays) days")
                .font(.callout).foregroundStyle(Palette.subtitle)
        case .unknownPlan:
            Menu { planMenuItems } label: { Text("Which plan are you on?") }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .font(.callout)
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
    @ObservedObject var history: UsageHistory
    let app: String
    let appName: String
    var planName: String?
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
        .overlayPreferenceValue(DayAnchorKey.self) { anchors in tooltip(anchors) }
        .id(UsageHistory.key(month) + app)
        .transition(.opacity)
    }

    private func dayButton(_ d: Date) -> some View {
        let today = cal.isDate(d, inSameDayAs: now)
        let future = !today && d > now
        let u = future ? nil : history.day(app, d)
        return Button { withAnimation(Motion.standard) { selected = d } } label: {
            DayCell(day: cal.component(.day, from: d), usage: u, isToday: today,
                    isSelected: cal.isDate(d, inSameDayAs: selected), isFuture: future,
                    isHovered: hovered.map { cal.isDate($0, inSameDayAs: d) } ?? false)
        }
        .buttonStyle(.plain)
        .disabled(future)
        .anchorPreference(key: DayAnchorKey.self, value: .bounds) { [UsageHistory.key(d): $0] }
        .onHover { inside in
            if inside { hovered = d } else if let h = hovered, cal.isDate(h, inSameDayAs: d) { hovered = nil }
        }
        .accessibilityLabel(Self.spoken(d, u, appName: appName))
    }

    /// The hover tooltip: above the day, its arrow pointing at it, kept inside the card's width.
    @ViewBuilder private func tooltip(_ anchors: [String: Anchor<CGRect>]) -> some View {
        GeometryReader { g in
            if let h = hovered, let a = anchors[UsageHistory.key(h)], let u = history.day(app, h), !u.isEmpty {
                let r = g[a]
                let w = DayTooltip.width
                let x = min(max(r.midX - w / 2, -6), g.size.width - w + 6)
                DayTooltip(date: h, usage: u, appName: appName, planName: planName, arrowX: r.midX - x)
                    // The tooltip's bottom (its arrow tip) sits just above the day, the way TAB's
                    // first-open tip sits above Add app.
                    .frame(height: max(r.minY - 1, 0), alignment: .bottom)
                    .offset(x: x)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .animation(.easeOut(duration: 0.12), value: UsageHistory.key(h))
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            legendItem(Pill.blueLiquid, "Light")
            legendItem(Pill.amberLiquid, "Moderate")
            legendItem(Pill.redLiquid, "Heavy")
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                Circle().strokeBorder(Color.accentColor, lineWidth: 1.5).frame(width: 9, height: 9)
                Text("Today")
            }
        }
        .font(.subheadline)
        .foregroundStyle(Palette.subtitle)
        .help("Light: under ¾ of an even day's share of the limit. Moderate: up to 1½ times. Heavy: more, or a limit ran out.")
    }

    private func legendItem(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(c.opacity(0.85)).frame(width: 8, height: 8)
            Text(t)
        }
    }

    static func monthTitle(_ d: Date) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return f.string(from: d)
    }

    static func spoken(_ d: Date, _ u: DayUsage?, appName: String) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        let day = f.string(from: d)
        guard let u, !u.isEmpty else { return "\(day), no use" }
        let tier: String
        switch u.tier { case .light: tier = "light"; case .moderate: tier = "moderate"; case .heavy: tier = "heavy"; case .none: tier = "no" }
        return "\(day), \(tier) use, \(Int(u.used.rounded())) percent of your \(appName) plan"
    }
}

/// One day: a round tank with water up to how much was used, in blue, yellow or red.
struct DayCell: View {
    static let size: CGFloat = 37
    let day: Int
    let usage: DayUsage?
    var isToday = false
    var isSelected = false
    var isFuture = false
    var isHovered = false

    var body: some View {
        let tier = usage?.tier ?? .none
        let c = HistoryColor.liquid(tier)
        ZStack {
            Circle().fill(Color.primary.opacity(isFuture ? 0.025 : 0.05))
            if tier != .none, let u = usage {
                Circle().fill(c.opacity(0.1))
                // A still back crest and the water, like the usage circles (no flow: 42 of them).
                WaveShape(level: min(1, u.fill + 0.05), phase: 1.2, amplitude: 1.3).fill(c.opacity(0.28))
                WaveShape(level: u.fill, phase: 0, amplitude: 1.3).fill(c.opacity(tier == .moderate ? 0.7 : 0.62))
            }
            Text("\(day)")
                .font(.system(size: 12, weight: isToday || isSelected ? .semibold : .medium))
                .monospacedDigit()
                .foregroundStyle(Color.primary.opacity(isFuture ? 0.28 : 0.9))
        }
        .clipShape(Circle())
        .overlay { ring }
        .frame(width: Self.size, height: Self.size)
        .contentShape(Circle())
    }

    @ViewBuilder private var ring: some View {
        if isSelected {
            Circle().strokeBorder(Color.primary.opacity(0.95), lineWidth: 1.5)
        } else if isToday {
            Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
        } else if isHovered {
            Circle().strokeBorder(Color.primary.opacity(0.6), lineWidth: 1.5)
        }
    }
}

/// "Thu, Nov 19 · 12% of your Claude plan · Weekly limit · Max", on TAB's tip card.
struct DayTooltip: View {
    static let width: CGFloat = 196
    let date: Date
    let usage: DayUsage
    let appName: String
    var planName: String?
    let arrowX: CGFloat
    private let arrow: CGFloat = 7

    var body: some View {
        let t = usage.tier
        VStack(alignment: .leading, spacing: 3) {
            Text(Self.title(date)).font(.subheadline.weight(.medium)).foregroundStyle(Palette.subtitle)
            HStack(spacing: 5) {
                Circle().fill(HistoryColor.liquid(t)).frame(width: 7, height: 7)
                Text(percent).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(HistoryColor.text(t))
                Text("of your \(appName) plan").font(.callout).lineLimit(1)
            }
            Text(limitLine).font(.subheadline).foregroundStyle(Palette.faint)
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 8 + arrow)
        .frame(width: Self.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            let s = BubbleShape(arrowX: arrowX, arrowUp: false, arrow: arrow, radius: 9)
            s.fill(Palette.tipFill)
                .overlay(s.stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        }
        .accessibilityElement(children: .combine)
    }

    private var percent: String {
        if usage.used >= 0.5 { return "\(Int(usage.used.rounded()))%" }
        return usage.hitLimit ? "Ran out" : "<1%"
    }

    private var limitLine: String {
        let w: String
        switch usage.window { case "Month": w = "Monthly"; case "Day": w = "Daily"; default: w = "Weekly" }
        return w + " limit" + (planName.map { " · \($0)" } ?? "")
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
    var planName: String?
    @Binding var metric: DayMetric

    var body: some View {
        let u = history.day(app, date)
        let hasSessions = u?.peakSession != nil
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Self.title(date)).font(.body.weight(.semibold))
                    Spacer()
                    if hasSessions {
                        Menu {
                            Button(limitName(u)) { metric = .limit }
                            Button("5-hour sessions") { metric = .sessions }
                        } label: {
                            Text(metric == .limit ? limitName(u) : "5-hour sessions")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .font(.callout)
                        .foregroundStyle(Palette.subtitle)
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
                    }
                    Spacer(minLength: 8)
                    Text(value(u)).font(.body.weight(.semibold)).monospacedDigit()
                }
            }
        }
    }

    private func limitName(_ u: DayUsage?) -> String {
        switch u?.window ?? "Week" { case "Month": return "Monthly limit"; case "Day": return "Daily limit"; default: return "Weekly limit" }
    }

    private func value(_ u: DayUsage?) -> String {
        guard let u, !u.isEmpty else { return "—" }
        switch metric {
        case .limit: return u.used >= 0.5 ? "\(Int(u.used.rounded()))%" : "<1%"
        case .sessions: return "\(Int((u.peakSession ?? 0).rounded()))%"
        }
    }

    private func subtitle(_ u: DayUsage?) -> String? {
        guard let u, !u.isEmpty else {
            return Calendar.current.isDateInToday(date) ? "Nothing yet today" : "No use recorded"
        }
        switch metric {
        case .limit: return u.hitLimit ? "A limit ran out" : nil
        case .sessions: return u.sessions == 1 ? "1 session · highest point" : "\(u.sessions) sessions · highest point"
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
    var now: Date = Date()

    var body: some View {
        let s = history.summary(app, month: month)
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
                    StatTile(value: s.activeDays > 0 ? "\(Int(s.averageDay.rounded()))%" : "—", label: "avg. day")
                    StatTile(value: s.heaviest.map { Self.short($0.date) } ?? "—", label: "heaviest day")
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
