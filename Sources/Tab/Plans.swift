import Foundation

// Plan check (v5, Figma "Plan check" card and "17 · Claude plans, recommendation").
//
// Prices and allowances change often: re-check them against the sources in
// docs/usage-history/DATA_AND_LOGIC.md and update `PlanCatalog.checkedOn`.

/// One plan of one app. Allowances are compared with the app's base paid plan
/// (Claude Pro = 1, ChatGPT Plus = 1). Nil means the company doesn't publish it.
struct Plan: Identifiable, Hashable {
    let id: String
    let app: String              // TAB's app id: "claude", "codex" (shown as ChatGPT)
    let name: String             // "Pro", "Max", "Ultra", "Plus"
    let monthlyPrice: Double     // US dollars, monthly billing
    let weekly: Double?
    let session: Double?
    /// The plan has no 5-hour limit at all (Claude Ultra, verified accounts).
    var noSessionLimit = false
    /// The allowance is TAB's estimate, not a published number (Claude Free).
    var approximate = false

    var priceText: String { monthlyPrice == 0 ? "$0" : "$\(Int(monthlyPrice))/mo" }
}

enum PlanCatalog {
    /// When the prices and allowances below were last checked against the companies' own pages.
    static let checkedOn = "December 8, 2026"

    /// claude.com/pricing, Dec 2026: Pro $20 (or $17 a month billed yearly), Max $100 with 5x Pro
    /// every 5 hours and every week, Ultra $200 with 10x Pro every week and no 5-hour limit for
    /// verified accounts. Ultra was called Max 20x until late October 2026. Anthropic gives no number
    /// for Free ("Limited"; Pro has "more usage per session"), so Free's fifth of Pro is TAB's estimate.
    static let claude: [Plan] = [
        Plan(id: "claude.free", app: "claude", name: "Free", monthlyPrice: 0, weekly: 0.2, session: 0.2, approximate: true),
        Plan(id: "claude.pro", app: "claude", name: "Pro", monthlyPrice: 20, weekly: 1, session: 1),
        Plan(id: "claude.max", app: "claude", name: "Max", monthlyPrice: 100, weekly: 5, session: 5),
        Plan(id: "claude.ultra", app: "claude", name: "Ultra", monthlyPrice: 200, weekly: 10, session: nil, noSessionLimit: true),
    ]

    /// help.openai.com "What is ChatGPT Pro?" and openai.com (ChatGPT Go), checked Dec 8, 2026: Go $8,
    /// Plus $20, and Pro in three tiers, Pro 100 ($100), Pro 200 ($200) and Pro 500 ($500). OpenAI
    /// only says each Pro tier "includes more usage" than the one below, with no multiple of Plus,
    /// and publishes no Free or Go limits either. So TAB compares none of them; their rows say so.
    /// (Until late 2026 OpenAI described the $100 and $200 tiers as 5x and 20x Plus.)
    static let chatgpt: [Plan] = [
        Plan(id: "codex.free", app: "codex", name: "Free", monthlyPrice: 0, weekly: nil, session: nil),
        Plan(id: "codex.go", app: "codex", name: "Go", monthlyPrice: 8, weekly: nil, session: nil),
        Plan(id: "codex.plus", app: "codex", name: "Plus", monthlyPrice: 20, weekly: 1, session: 1),
        Plan(id: "codex.pro100", app: "codex", name: "Pro 100", monthlyPrice: 100, weekly: nil, session: nil),
        Plan(id: "codex.pro200", app: "codex", name: "Pro 200", monthlyPrice: 200, weekly: nil, session: nil),
        Plan(id: "codex.pro500", app: "codex", name: "Pro 500", monthlyPrice: 500, weekly: nil, session: nil),
    ]

    static func plans(_ app: String) -> [Plan] {
        switch app {
        case "claude": return claude
        case "codex", "chatgpt": return chatgpt
        default: return []
        }
    }

    static func plan(_ id: String?) -> Plan? {
        guard let id else { return nil }
        return (claude + chatgpt).first { $0.id == id }
    }

    /// Where "Switch to ... on claude.ai" goes. TAB never changes a plan itself.
    static func manageURL(_ app: String) -> URL? {
        switch app {
        case "claude": return URL(string: "https://claude.ai/settings/billing")
        case "codex", "chatgpt": return URL(string: "https://chatgpt.com/#pricing")
        default: return nil
        }
    }

    static func siteName(_ app: String) -> String { app == "claude" ? "claude.ai" : "chatgpt.com" }

    /// Where the prices come from, for the plans page's note.
    static func pricesSite(_ app: String) -> String { app == "claude" ? "claude.com" : "chatgpt.com" }

    /// The plans a reported plan string can mean. One plan: TAB knows it. Several or none: the
    /// Plan check card asks the person once ("Which plan are you on?").
    /// Claude reports `organization.rate_limit_tier` ("default_claude_max_5x",
    /// "default_claude_max_20x"), `organization.organization_type` ("claude_max", "claude_pro") or
    /// Claude Code's `subscriptionType` / `rateLimitTier`. Prefer the rate limit tier: it is the only
    /// one that tells Max from Ultra. ChatGPT reports `plan_type` ("free", "go", "plus", "prolite", "pro").
    static func candidates(app: String, reported raw: String?) -> [Plan] {
        guard let raw = raw?.lowercased(), !raw.isEmpty else { return [] }
        let list = plans(app)
        func p(_ id: String) -> [Plan] { list.filter { $0.id == id } }
        switch app {
        case "claude":
            if raw.contains("team") || raw.contains("enterprise") { return [] }   // not compared
            if raw.contains("ultra") || raw.contains("20x") { return p("claude.ultra") }
            if raw.contains("5x") { return p("claude.max") }
            // "claude_max" or "max" alone can be Max or Ultra (Ultra was Max 20x until Oct 2026). Ask.
            if raw.contains("max") { return p("claude.max") + p("claude.ultra") }
            if raw.contains("pro") { return p("claude.pro") }
            if raw.contains("free") { return p("claude.free") }
            return []
        case "codex", "chatgpt":
            switch raw {
            case "free": return p("codex.free")
            case "go": return p("codex.go")
            case "plus": return p("codex.plus")
            case "prolite", "pro_lite", "pro5x", "pro_5x", "pro100", "pro_100": return p("codex.pro100")
            case "pro200", "pro_200": return p("codex.pro200")
            case "pro500", "pro_500": return p("codex.pro500")
            // "pro" has meant the $200 plan; since the other tiers arrived it may mean any of them. Ask.
            case "pro": return p("codex.pro100") + p("codex.pro200") + p("codex.pro500")
            default: return []
            }
        default:
            return []
        }
    }
}

/// What Plan check says about one app.
struct PlanAdvice {
    enum Verdict: Equatable {
        case needsHistory(days: Int)   // fewer than 14 days recorded
        /// 14 days are there, but only estimated from tokens (Claude Code's logs), which say nothing
        /// about the share of a limit. Waits for 5 days of TAB's own readings in one week (v5.1).
        case needsReadings(days: Int)
        case unknownPlan               // ask "Which plan are you on?"
        case notCompared               // team/enterprise plans, or apps with no catalog
        case goodFit
        case switchDown(to: Plan, savePercent: Int)
        case switchUp(to: Plan, limitDays: Int)
    }

    var current: Plan?
    var verdict: Verdict
    /// Share of the current plan's weekly limit a usual week uses (median of the last 4 weeks).
    var usualWeek: Double = 0
    var busiestWeek: Double = 0
    /// Days in the last 30 a limit ran out.
    var limitDays = 0
    var sessionPeaks: [Double] = []

    /// "Very low use" ... "Near the limit", the right side of the Plan check row.
    var useLabel: String {
        switch usualWeek {
        case ..<25: return "Very low use"
        case ..<60: return "Good use"
        case ..<85: return "Heavy use"
        default: return "Near the limit"
        }
    }

    /// "What you get for what you pay": the dollars of the plan a usual week's use is worth.
    var dollarsUsed: Double { (current?.monthlyPrice ?? 0) * min(usualWeek, 100) / 100 }

    /// The same use on another plan, as a share of that plan's weekly limit. Nil: not comparable.
    func projected(_ p: Plan) -> (usual: Double, busiest: Double)? {
        guard let cur = current?.weekly, let other = p.weekly else { return nil }
        return (usualWeek * cur / other, busiestWeek * cur / other)
    }

    /// Days in the last 30 the 5-hour limit would have run out on another plan.
    func sessionLimitDays(on p: Plan) -> Int? {
        guard let cur = current else { return nil }
        if p.noSessionLimit { return 0 }
        guard let c = cur.session, let o = p.session else { return nil }
        return sessionPeaks.filter { $0 * c / o >= 100 }.count
    }

    /// A plan fits when the busiest week stays under 90% of it, a usual week under 75%, and the
    /// 5-hour limit would have run out on two days or fewer.
    func fits(_ p: Plan) -> Bool {
        guard let pr = projected(p) else { return false }
        return pr.busiest <= 90 && pr.usual <= 75 && (sessionLimitDays(on: p) ?? 0) <= 2
    }

    static let minimumDays = 14

    @MainActor
    static func make(app: String, history: UsageHistory, now: Date = Date()) -> PlanAdvice {
        let list = PlanCatalog.plans(app)
        guard !list.isEmpty else { return PlanAdvice(current: nil, verdict: .notCompared) }
        let h = history.apps[app]
        let chosen = PlanCatalog.plan(h?.chosenPlan)
        let reported = PlanCatalog.candidates(app: app, reported: h?.reportedPlan)
        let current = chosen ?? (reported.count == 1 ? reported.first : nil)

        let weeks = history.weeklyTotals(app, now: now)
        let s = history.recentSessions(app, now: now)
        var a = PlanAdvice(current: current, verdict: .goodFit,
                           usualWeek: Self.median(weeks), busiestWeek: weeks.max() ?? 0,
                           limitDays: s.limitDays, sessionPeaks: s.peaks)

        let days = history.daysRecorded(app, now: now)
        if days < minimumDays { a.verdict = .needsHistory(days: days); return a }
        if weeks.isEmpty {
            let live = history.apps[app]?.since.map { s in
                (Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: s), to: Calendar.current.startOfDay(for: now)).day ?? 0) + 1
            } ?? 0
            a.verdict = .needsReadings(days: min(max(live, 0), 5))
            return a
        }
        guard let cur = current else {
            let teamOrUnknown = h?.reportedPlan != nil && reported.isEmpty
            a.verdict = teamOrUnknown ? .notCompared : .unknownPlan
            return a
        }
        guard cur.weekly != nil else { a.verdict = .notCompared; return a }

        // Running out: suggest the next plan up that would have covered it.
        if a.busiestWeek >= 95 || a.limitDays >= 3 {
            if let up = list.filter({ ($0.weekly ?? 0) > (cur.weekly ?? 0) }).sorted(by: { $0.monthlyPrice < $1.monthlyPrice })
                .first(where: { a.fits($0) }) ?? list.filter({ ($0.weekly ?? 0) > (cur.weekly ?? 0) }).max(by: { ($0.weekly ?? 0) < ($1.weekly ?? 0) }) {
                a.verdict = .switchUp(to: up, limitDays: a.limitDays)
                return a
            }
        }
        // Paying for more than is used: the cheapest plan that still fits.
        if let down = list.filter({ $0.monthlyPrice < cur.monthlyPrice && a.fits($0) }).min(by: { $0.monthlyPrice < $1.monthlyPrice }) {
            let save = Int(((cur.monthlyPrice - down.monthlyPrice) / cur.monthlyPrice * 100).rounded())
            a.verdict = .switchDown(to: down, savePercent: save)
            return a
        }
        a.verdict = .goodFit
        return a
    }

    static func median(_ v: [Double]) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
