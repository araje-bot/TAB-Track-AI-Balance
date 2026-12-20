import Foundation
import SwiftUI

// Usage history (v5, Figma "15 · Usage history"). The rules are in docs/usage-history/DATA_AND_LOGIC.md.
//
// TAB keeps a small diary of how much of each app's plan was used per day. It is built only from
// the readings TAB already takes (no new calls to any service). Numbers only: never prompts,
// chats, files or emails. Kept 6 months, on this Mac only, and deleted when the app is removed.

/// One day of one app.
struct DayUsage: Codable, Hashable {
    /// Share of the plan's long limit (the weekly one, or the app's only limit) used this day,
    /// in percentage points of that limit. 14.3 is "an even share of a week".
    var used: Double = 0
    /// The highest share of the 5-hour session limit seen this day (0...100). Nil when the app has
    /// no session limit (Cursor, Claude Ultra).
    var peakSession: Double? = nil
    /// Session windows that had any use this day, by their reset time (minutes since 1970).
    var sessionWindows: [Int] = []
    /// A limit ran out this day.
    var hitLimit = false
    /// The label of the limit `used` is a share of: "Week", "Month", "Day".
    var window: String = "Week"

    // Past activity (v5.1): days before TAB was installed, estimated from the apps' own local logs.
    // All optional, so history files saved before keep loading with no migration.

    /// True for a day estimated from local logs. TAB never overwrites a day it tracked live.
    var estimated: Bool? = nil
    /// The day's `used` and `peakSession` come from limits the app wrote in its own logs (Codex),
    /// so they are a real share of the limit. Claude Code's logs have tokens only.
    var percentFromLogs: Bool? = nil
    /// Tokens in the logs that day. Counts only, never text.
    var tokens: TokenCounts? = nil
    /// The model with the most tokens that day ("claude-opus-5-5").
    var model: String? = nil
    /// Sessions (conversations) in the logs that day.
    var logSessions: Int? = nil
    /// The lowest % left seen this day, by limit: "long" (weekly, monthly or the app's only
    /// limit) and "short" (5-hour session). What the main tank showed at its lowest point.
    /// Optional, so history files saved before keep loading.
    var lowest: [String: Double]? = nil

    var sessions: Int { sessionWindows.count }
    var isEstimated: Bool { estimated == true }
    /// The share of the limit is known: a live day, or a Codex day with limits in its logs.
    var knowsPercent: Bool { !isEstimated || percentFromLogs == true }
    var isEmpty: Bool { used < 0.05 && (peakSession ?? 0) < 0.5 && !hitLimit && (tokens?.weighted ?? 0) <= 0 }
}

/// Tokens from an app's local logs.
struct TokenCounts: Codable, Hashable {
    var input = 0
    var output = 0
    var cacheWrite = 0
    var cacheRead = 0

    /// A day's size: cache reads cost about a tenth of new input, and are most of the raw total.
    var weighted: Double { Double(input + cacheWrite + output) + 0.1 * Double(cacheRead) }
    var total: Int { input + output + cacheWrite + cacheRead }

    static func + (a: TokenCounts, b: TokenCounts) -> TokenCounts {
        TokenCounts(input: a.input + b.input, output: a.output + b.output,
                    cacheWrite: a.cacheWrite + b.cacheWrite, cacheRead: a.cacheRead + b.cacheRead)
    }
}

/// How full a day was, compared with an even share of the limit (`pace`).
enum DayTier: Equatable {
    case none, light, moderate, heavy
}

extension DayUsage {
    /// The lowest % left recorded this day for a limit, or nil with no reading. Days saved before
    /// TAB kept balances still know their session's lowest point: 100 less its highest use.
    func lowestLeft(_ m: DayMetric) -> Double? {
        switch m {
        case .limit: return lowest?["long"]
        case .sessions:
            if let v = lowest?["short"] { return v }
            guard knowsPercent, let p = peakSession else { return nil }
            return max(0, min(100, 100 - p))
        }
    }

    /// What the day's tank in the calendar shows: its lowest % left, or full on a day TAB was
    /// watching with no use at all. Nil when there is no reading: never shown full or empty.
    func tankLeft(_ m: DayMetric) -> Double? {
        if !isEstimated && isEmpty { return 100 }
        return lowestLeft(m)
    }

    /// Keeps the lower of the saved and the new % left for a limit.
    mutating func noteLowest(_ key: String, _ left: Double) {
        let v = max(0, min(100, left))
        var l = lowest ?? [:]
        l[key] = min(l[key] ?? v, v)
        lowest = l
    }

    /// An even share of the limit per day: 100 / 7 for a weekly limit.
    var pace: Double { 100 / UsageHistory.windowDays(window) }

    /// Light under 0.75 of an even day, Moderate under 1.5, Heavy above, or whenever a limit ran out.
    var tier: DayTier { tier(typical: nil) }
    var fill: Double { fill(typical: nil) }

    /// How the day compares: with an even day's share of the limit, or, for a day estimated from
    /// tokens only, with the person's own `typical` active day (`UsageHistory.typicalTokens`).
    /// Same thresholds either way: under 0.75 Light, under 1.5 Moderate, above Heavy.
    func tier(typical: Double?) -> DayTier {
        if hitLimit { return .heavy }
        if isEmpty { return .none }
        let r = ratio(typical: typical)
        if r < 0.75 { return .light }
        if r < 1.5 { return .moderate }
        return .heavy
    }

    /// How high the water stands in the day's circle (0...1). A day that ran out is full.
    func fill(typical: Double?) -> Double {
        if hitLimit { return 1 }
        if isEmpty { return 0 }
        return min(1, max(0.12, ratio(typical: typical) / 1.75))
    }

    /// The day against an even day of the limit, or against a typical day's tokens.
    private func ratio(typical: Double?) -> Double {
        if knowsPercent { return used / pace }
        guard let t = tokens?.weighted, let typical, typical > 0 else { return 0 }
        return t / typical
    }
}

/// The last reading the diary saw for an app, so the next one can be turned into "used since".
struct HistoryMark: Codable, Hashable {
    var at: Date
    var account: String
    var label: String
    var used: Double
    var resetsAt: Date?
}

struct AppHistory: Codable {
    /// Days by local date, "2026-11-24".
    var days: [String: DayUsage] = [:]
    var last: HistoryMark? = nil
    /// When TAB first recorded this app live. Plan check waits for two weeks of history.
    var since: Date? = nil
    /// The first day estimated from local logs (v5.1). Counts toward those two weeks.
    var estimatedSince: Date? = nil
    /// The plan the account in use reported ("claude_max", "plus", ...), and the person's own pick.
    var reportedPlan: String? = nil
    var chosenPlan: String? = nil
}

/// What a month adds up to, for the "This month" card.
struct MonthSummary {
    var activeDays: Int
    /// Average share of the limit used on active days.
    var averageDay: Double
    var heaviest: (date: Date, used: Double)?
    /// Active days whose share of the limit is known (not estimated from tokens only).
    var knownDays = 0
    /// The day with the least left, for the limit picked in the day card.
    var lowestDay: (date: Date, left: Double)? = nil
}

@MainActor
final class UsageHistory: ObservableObject {
    /// How long days are kept (AK: "TAB keeps 6 months of history").
    nonisolated static let keepMonths = 6

    @Published private(set) var apps: [String: AppHistory] = [:]

    /// Nil keeps everything in memory (previews, sample data, the self-test).
    private let file: URL?
    /// False for previews, sample stores and the self-test, which never write the file.
    var savesToDisk: Bool { file != nil }
    private var saveTask: Task<Void, Never>?
    /// A change waits to be saved.
    private var dirty = false

    init(file: URL?) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file) else { return }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        if let saved = try? d.decode([String: AppHistory].self, from: data) { apps = saved }
        prune()
    }

    /// ~/Library/Application Support/<bundle id>/usage-history.json. The bundle id keeps TAB Dev's
    /// diary apart from the real TAB's, like their settings.
    static var defaultFile: URL {
        let folder = Bundle.main.bundleIdentifier ?? "TAB"
        return homeURL("Library/Application Support/\(folder)/usage-history.json")
    }

    // MARK: Recording

    /// Called with every reading of the account in use (`Store.setReading`). The first reading
    /// of an app, or of another account, is only a starting point: nothing is counted, because
    /// TAB can't know when that use happened.
    func record(_ id: String, account: String, limits: [UsageLimit], at: Date) {
        guard let long = limits.first(where: { $0.kind == .long }) ?? limits.first(where: { $0.kind == .only }),
              !long.isEstimate else { return }
        var h = apps[id] ?? AppHistory()
        if let last = h.last, at <= last.at { return }
        let used = max(0, min(100, 100 - long.percentLeft))
        let key = Self.key(at)
        // A live reading on a day that only had an estimate starts that day afresh: live wins.
        var day = h.days[key].flatMap { $0.isEstimated ? nil : $0 } ?? DayUsage(window: long.label)

        if let last = h.last, last.account == account, last.label == long.label {
            day.used += Self.delta(from: last, used: used, resetsAt: long.resetsAt)
        }
        if let s = limits.first(where: { $0.kind == .short }) {
            let su = max(0, min(100, 100 - s.percentLeft))
            day.peakSession = max(day.peakSession ?? 0, su)
            if su > 0.5, let r = s.resetsAt {
                let m = Int(r.timeIntervalSince1970 / 60)
                // Reset times move by a minute or two between readings of the same window.
                if !day.sessionWindows.contains(where: { abs($0 - m) <= 2 }) { day.sessionWindows.append(m) }
            }
            if s.percentLeft <= 0.5 { day.hitLimit = true }
        }
        if long.percentLeft <= 0.5 { day.hitLimit = true }
        // The day's lowest balance per limit, skipping limits whose reset already passed.
        if !long.isReset { day.noteLowest("long", long.percentLeft) }
        if let s = limits.first(where: { $0.kind == .short }), !s.isReset, !s.isEstimate {
            day.noteLowest("short", s.percentLeft)
        }
        day.window = long.label
        h.days[key] = day
        h.last = HistoryMark(at: at, account: account, label: long.label, used: used, resetsAt: long.resetsAt)
        if h.since == nil { h.since = at }
        apps[id] = h
        prune()
        scheduleSave()
    }

    /// Percentage points used between two readings of one limit.
    /// - Same window (reset time within an hour of the last one): what went up. A small dip is
    ///   the service correcting itself, not use.
    /// - A new window (the reset time moved on, or the number fell a lot with no reset time):
    ///   everything used since that reset.
    nonisolated static func delta(from last: HistoryMark, used: Double, resetsAt: Date?) -> Double {
        let newWindow: Bool
        if let a = last.resetsAt, let b = resetsAt {
            newWindow = abs(a.timeIntervalSince(b)) >= 3600
        } else {
            newWindow = used < last.used - 5
        }
        let d = newWindow ? used : max(0, used - last.used)
        return d > 0.05 ? min(d, 100) : 0
    }

    func notePlan(_ id: String, reported: String?) {
        guard let reported, apps[id]?.reportedPlan != reported else { return }
        var h = apps[id] ?? AppHistory()
        h.reportedPlan = reported
        apps[id] = h
        scheduleSave()
    }

    func choosePlan(_ id: String, planID: String?) {
        var h = apps[id] ?? AppHistory()
        h.chosenPlan = planID
        apps[id] = h
        scheduleSave()
    }

    // MARK: Reading

    func day(_ id: String, _ date: Date) -> DayUsage? { apps[id]?.days[Self.key(date)] }

    /// The first day TAB knows anything about: the first live reading or the first estimated day.
    func firstDay(_ id: String) -> Date? {
        [apps[id]?.since, apps[id]?.estimatedSince].compactMap { $0 }.min()
    }

    /// Days recorded so far (since the first reading, or the first day estimated from logs).
    func daysRecorded(_ id: String, now: Date = Date()) -> Int {
        guard let s = firstDay(id) else { return 0 }
        return max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: s),
                                                      to: Calendar.current.startOfDay(for: now)).day ?? 0) + 1
    }

    /// The months the month menu offers: this month and the five before it, newest first, but
    /// never months before the first reading.
    func months(_ id: String, now: Date = Date()) -> [Date] {
        let cal = Calendar.current
        let thisMonth = Self.monthStart(now)
        let first = firstDay(id).map(Self.monthStart) ?? thisMonth
        return (0..<Self.keepMonths).compactMap { cal.date(byAdding: .month, value: -$0, to: thisMonth) }
            .filter { $0 >= first }
    }

    func summary(_ id: String, month: Date, metric: DayMetric = .limit) -> MonthSummary {
        let cal = Calendar.current
        let start = Self.monthStart(month)
        guard let range = cal.range(of: .day, in: .month, for: start) else { return MonthSummary(activeDays: 0, averageDay: 0, heaviest: nil) }
        var active = 0, known = 0, total = 0.0
        var heaviest: (Date, Double)? = nil
        var heaviestTokens: (Date, Double)? = nil
        var lowestDay: (date: Date, left: Double)? = nil
        for d in range {
            guard let date = cal.date(byAdding: .day, value: d - 1, to: start), let u = day(id, date) else { continue }
            // A tie goes to the later day, the one people remember.
            if let left = u.tankLeft(metric), lowestDay == nil || left <= lowestDay!.left { lowestDay = (date, left) }
            guard !u.isEmpty else { continue }
            active += 1
            if let t = u.tokens?.weighted, heaviestTokens == nil || t >= heaviestTokens!.1 { heaviestTokens = (date, t) }
            // Days estimated from tokens only have no share of the limit: they count as active, but
            // the average and the heaviest day use the days whose share is known.
            guard u.knowsPercent else { continue }
            known += 1
            total += u.used
            // A tie goes to the later day, the one people remember.
            if heaviest == nil || u.used >= heaviest!.1 { heaviest = (date, u.used) }
        }
        // A month of estimated days only: its heaviest day by tokens.
        let top = heaviest.map { (date: $0.0, used: $0.1) } ?? heaviestTokens.map { (date: $0.0, used: 0) }
        return MonthSummary(activeDays: active, averageDay: known > 0 ? total / Double(known) : 0,
                            heaviest: top, knownDays: known, lowestDay: lowestDay)
    }

    /// Use of the long limit in the last `weeks` 7-day blocks ending today, newest first. A block
    /// with fewer than 5 recorded days is left out, so a half-recorded week doesn't look light.
    /// A day counts as recorded when TAB tracked it live, or its logs held the share of the limit
    /// (Codex). Days estimated from tokens only don't: a share of 0 would make a week look light.
    func weeklyTotals(_ id: String, weeks: Int = 4, now: Date = Date()) -> [Double] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let since = apps[id]?.since.map { cal.startOfDay(for: $0) } ?? cal.date(byAdding: .day, value: 1, to: today)!
        return (0..<weeks).compactMap { w -> Double? in
            var sum = 0.0, covered = 0
            for i in 0..<7 {
                guard let d = cal.date(byAdding: .day, value: -(w * 7 + i), to: today) else { continue }
                let u = day(id, d)
                if d >= since {
                    if u?.isEstimated == true && u?.percentFromLogs != true { continue }
                } else if !(u?.isEstimated == true && u?.percentFromLogs == true) {
                    continue
                }
                covered += 1
                sum += u?.used ?? 0
            }
            return covered >= 5 ? sum : nil
        }
    }

    /// A typical active day for an app, in weighted tokens: the median of its days with tokens.
    /// Days estimated from Claude Code's logs are compared with it (they have no share of a limit).
    func typicalTokens(_ id: String) -> Double? {
        let v = (apps[id]?.days.values.compactMap { $0.tokens?.weighted }.filter { $0 > 0 }) ?? []
        guard !v.isEmpty else { return nil }
        return PlanAdvice.median(v)
    }

    /// Merges days estimated from local logs (v5.1). A day TAB tracked live is never touched, nor
    /// today or any day after the first live reading. An estimated day is replaced only when the
    /// logs still cover it, so a log the app deleted later doesn't erase an earlier import.
    /// Running it again with the same logs changes nothing. Returns how many days changed.
    @discardableResult
    func mergeEstimated(_ id: String, days new: [String: DayUsage], now: Date = Date()) -> Int {
        if new.isEmpty && apps[id] == nil { return 0 }
        var h = apps[id] ?? AppHistory()
        let cal = Calendar.current
        let firstLive = h.since.map { cal.startOfDay(for: $0) } ?? cal.startOfDay(for: now)
        let limitKey = Self.key(min(firstLive, cal.startOfDay(for: now)))
        guard let cutoff = cal.date(byAdding: .month, value: -(Self.keepMonths - 1), to: Self.monthStart(now)) else { return 0 }
        let cutKey = Self.key(cutoff)
        var changed = 0
        for (key, var d) in new where key < limitKey && key >= cutKey {
            if let old = h.days[key], !old.isEstimated { continue }   // tracked live: untouched
            d.estimated = true
            if h.days[key] != d { h.days[key] = d; changed += 1 }
        }
        let firstKey = h.days.filter { $0.value.isEstimated }.keys.min()
        let first = firstKey.flatMap { Self.date(fromKey: $0) }
        if h.estimatedSince != first { h.estimatedSince = first }
        if changed > 0 || apps[id] == nil || apps[id]?.estimatedSince != h.estimatedSince {
            apps[id] = h
            scheduleSave()
        }
        return changed
    }

    /// Noon on a "yyyy-MM-dd" day, in this Mac's time zone.
    static func date(fromKey k: String) -> Date? {
        let p = k.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
    }

    /// The highest session peak and the days a limit ran out, over the last 30 days.
    func recentSessions(_ id: String, now: Date = Date()) -> (peaks: [Double], limitDays: Int) {
        let cal = Calendar.current
        var peaks: [Double] = [], limitDays = 0
        for i in 0..<30 {
            guard let d = cal.date(byAdding: .day, value: -i, to: now), let u = day(id, d) else { continue }
            if let p = u.peakSession { peaks.append(p) }
            if u.hitLimit { limitDays += 1 }
        }
        return (peaks, limitDays)
    }

    // MARK: Removing

    /// Removing an app in TAB removes its history too (nothing stays behind unseen).
    func remove(_ id: String) {
        guard apps[id] != nil else { return }
        apps[id] = nil
        scheduleSave()
    }

    /// Developer > Start fresh: forgets everything and deletes the file. A save that was waiting
    /// is dropped, so quitting right after can't write it back.
    func clearAll() {
        apps = [:]
        dirty = false
        saveTask?.cancel()
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    /// Drops days before the oldest month the month menu offers (this month and the five before).
    private func prune(now: Date = Date()) {
        guard let cutoff = Calendar.current.date(byAdding: .month, value: -(Self.keepMonths - 1), to: Self.monthStart(now)) else { return }
        let cutKey = Self.key(cutoff)
        for (id, h) in apps {
            let kept = h.days.filter { $0.key >= cutKey }   // "yyyy-MM-dd" sorts like dates
            if kept.count != h.days.count { apps[id]?.days = kept }
        }
    }

    // MARK: Saving

    /// Saves a few seconds after the last change, so a burst of readings writes once.
    private func scheduleSave() {
        guard file != nil else { return }
        dirty = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Saves a change that is still waiting, when TAB quits.
    func flush() {
        if dirty { saveNow() }
    }

    func saveNow() {
        guard let file else { return }
        saveTask?.cancel()
        dirty = false
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        guard let data = try? e.encode(apps) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        do {
            try data.write(to: file, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            Diagnostics.log("history: save failed: \(Diagnostics.describe(error))")
        }
    }

    // MARK: Dates

    private static let keyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// The local calendar day of a moment: "2026-11-24".
    static func key(_ d: Date) -> String {
        keyFormatter.timeZone = .current   // follows the Mac when the person travels
        return keyFormatter.string(from: d)
    }

    nonisolated static func monthStart(_ d: Date) -> Date {
        let cal = Calendar.current
        return cal.date(from: cal.dateComponents([.year, .month], from: d)) ?? cal.startOfDay(for: d)
    }

    /// Days in a limit's window, from its label: "Week" 7, "Month" about 30, "Day" 1, "3 days" 3.
    /// Nonisolated: `DayUsage` (a plain value) calls it.
    nonisolated static func windowDays(_ label: String) -> Double {
        switch label {
        case "Week": return 7
        case "Month": return 30.4
        case "Day": return 1
        default:
            if let n = Double(label.split(separator: " ").first ?? ""), label.hasSuffix("days") { return max(1, n) }
            return 7
        }
    }
}

// MARK: Sample history (previews, Developer menu, self-test)

extension UsageHistory {
    /// Fills an app with the Figma sample months (October and November 2026 in the design), shifted
    /// so the last sample day is today. Memory only: only call it on a store whose history has no
    /// file (previews, the self-test, the Developer menu's sample store).
    func fillSample(_ id: String, now: Date = Date()) {
        guard file == nil else { return }   // never into the real diary
        // Oldest first: October (31 days), then November 1 to 29. The last value is "today".
        let claudeOct: [Int] = [1,2,1,0, 1,2,1,2,3,1,0, 0,2,1,2,1,1,0, 0,1,2,1,2,1,0, 0,2,3,1,1,1]
        let claudeNov: [Int] = [1,2,2,1,3,1,0, 0,2,3,2,1,1,0, 0,1,2,2,3,1,0, 0,2,2,1,0,1,0, 1]
        let gptOct: [Int] = [2,3,1,0, 2,3,2,3,4,1,0, 1,2,3,4,2,1,0, 0,2,3,3,4,1,1, 0,2,4,3,2,1]
        let gptNov: [Int] = [1,2,3,2,4,2,0, 1,3,4,3,2,2,1, 0,2,3,2,4,1,1, 0,3,4,2,1,1,0, 2]
        let tiers = id == "claude" ? claudeOct + claudeNov : gptOct + gptNov
        // Points of the weekly limit per tier. Claude is on Max and barely uses it (the design's
        // "Very low use, change to save 80%"); ChatGPT is on Plus and uses it well ("Good use").
        // Claude comes out at a usual week of 14% of Max, which is 70% of Pro (screen 17's numbers).
        // ChatGPT's lightest tier is 3, not 4: at 4 a usual week is 61% of Plus, which reads
        // "Heavy use" instead of the design's "Good use". 22 keeps its heavy days red.
        let points: [Double] = id == "claude" ? [0, 0.5, 1, 11, 22] : [0, 3, 8, 13, 22]
        let peakPerTier: Double = id == "claude" ? 4 : 21
        let cal = Calendar.current
        var h = AppHistory()
        let today = cal.startOfDay(for: now)
        // The weekly balance, oldest day first: it resets every 7 days, so each day's lowest point
        // is what was left at its end. A day with no use was still watched (TAB was running).
        var spent = 0.0
        for (j, t) in tiers.enumerated() {
            let i = tiers.count - 1 - j
            guard let d = cal.date(byAdding: .day, value: -i, to: today) else { continue }
            if j % 7 == 0 { spent = 0 }
            spent += points[t]
            let peak = min(100, Double(t) * peakPerTier)
            var day = DayUsage(used: points[t], peakSession: t > 0 ? peak : nil,
                               sessionWindows: t > 0 ? Array(0..<max(1, t - 1)).map { i * 1440 + $0 * 300 } : [],
                               hitLimit: false, window: "Week")
            day.noteLowest("long", 100 - spent)
            day.noteLowest("short", 100 - (t > 0 ? peak : 0))
            h.days[Self.key(d)] = day
        }
        h.since = cal.date(byAdding: .day, value: -(tiers.count - 1), to: today)
        h.reportedPlan = id == "claude" ? "default_claude_max_5x" : "plus"
        apps[id] = h
    }
}
