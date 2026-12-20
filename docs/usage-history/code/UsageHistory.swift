import Foundation
import SwiftUI

// Usage history (v5, Figma "15 · Usage history").
//
// DRAFT FOR CLAUDE CODE: written against TAB 0.2.6 without a compiler. Build it, fix what the
// compiler finds, and keep the behavior described in DATA_AND_LOGIC.md.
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

    var sessions: Int { sessionWindows.count }
    var isEmpty: Bool { used < 0.05 && (peakSession ?? 0) < 0.5 && !hitLimit }
}

/// How full a day was, compared with an even share of the limit (`pace`).
enum DayTier: Equatable {
    case none, light, moderate, heavy
}

extension DayUsage {
    /// An even share of the limit per day: 100 / 7 for a weekly limit.
    var pace: Double { 100 / UsageHistory.windowDays(window) }

    /// Light under 0.75 of an even day, Moderate under 1.5, Heavy above, or whenever a limit ran out.
    var tier: DayTier {
        if hitLimit { return .heavy }
        if isEmpty { return .none }
        if used < 0.75 * pace { return .light }
        if used < 1.5 * pace { return .moderate }
        return .heavy
    }

    /// How high the water stands in the day's circle (0...1). A day that ran out is full.
    var fill: Double {
        if hitLimit { return 1 }
        if isEmpty { return 0 }
        return min(1, max(0.12, used / (1.75 * pace)))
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
    /// When TAB first recorded this app. Plan check waits for two weeks of history.
    var since: Date? = nil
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
}

@MainActor
final class UsageHistory: ObservableObject {
    /// How long days are kept (AK: "TAB keeps 6 months of history").
    static let keepMonths = 6

    @Published private(set) var apps: [String: AppHistory] = [:]

    /// Nil keeps everything in memory (previews, sample data, the self-test).
    private let file: URL?
    private var saveTask: Task<Void, Never>?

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
        var day = h.days[key] ?? DayUsage(window: long.label)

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

    /// Days recorded so far (since the first reading).
    func daysRecorded(_ id: String, now: Date = Date()) -> Int {
        guard let s = apps[id]?.since else { return 0 }
        return max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: s),
                                                      to: Calendar.current.startOfDay(for: now)).day ?? 0) + 1
    }

    /// The months the month menu offers: this month and the five before it, newest first, but
    /// never months before the first reading.
    func months(_ id: String, now: Date = Date()) -> [Date] {
        let cal = Calendar.current
        let thisMonth = Self.monthStart(now)
        let first = apps[id]?.since.map(Self.monthStart) ?? thisMonth
        return (0..<Self.keepMonths).compactMap { cal.date(byAdding: .month, value: -$0, to: thisMonth) }
            .filter { $0 >= first }
    }

    func summary(_ id: String, month: Date) -> MonthSummary {
        let cal = Calendar.current
        let start = Self.monthStart(month)
        guard let range = cal.range(of: .day, in: .month, for: start) else { return MonthSummary(activeDays: 0, averageDay: 0, heaviest: nil) }
        var active = 0, total = 0.0
        var heaviest: (Date, Double)? = nil
        for d in range {
            guard let date = cal.date(byAdding: .day, value: d - 1, to: start), let u = day(id, date), !u.isEmpty else { continue }
            active += 1
            total += u.used
            if heaviest == nil || u.used > heaviest!.1 { heaviest = (date, u.used) }
        }
        return MonthSummary(activeDays: active, averageDay: active > 0 ? total / Double(active) : 0,
                            heaviest: heaviest.map { (date: $0.0, used: $0.1) })
    }

    /// Use of the long limit in the last `weeks` 7-day blocks ending today, newest first. A block
    /// with fewer than 5 recorded days is left out, so a half-recorded week doesn't look light.
    func weeklyTotals(_ id: String, weeks: Int = 4, now: Date = Date()) -> [Double] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let since = apps[id]?.since.map { cal.startOfDay(for: $0) } ?? today
        return (0..<weeks).compactMap { w -> Double? in
            var sum = 0.0, covered = 0
            for i in 0..<7 {
                guard let d = cal.date(byAdding: .day, value: -(w * 7 + i), to: today), d >= since else { continue }
                covered += 1
                sum += day(id, d)?.used ?? 0
            }
            return covered >= 5 ? sum : nil
        }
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

    func clearAll() {
        apps = [:]
        saveTask?.cancel()
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    private func prune(now: Date = Date()) {
        guard let cutoff = Calendar.current.date(byAdding: .month, value: -Self.keepMonths, to: Self.monthStart(now)) else { return }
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
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        guard let file else { return }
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
        let points: [Double] = id == "claude" ? [0, 0.5, 1, 11, 22] : [0, 4, 8, 13, 22]
        let peakPerTier: Double = id == "claude" ? 4 : 21
        let cal = Calendar.current
        var h = AppHistory()
        let today = cal.startOfDay(for: now)
        for (i, t) in tiers.reversed().enumerated() {
            guard t > 0, let d = cal.date(byAdding: .day, value: -i, to: today) else { continue }
            let peak = min(100, Double(t) * peakPerTier)
            h.days[Self.key(d)] = DayUsage(used: points[t], peakSession: peak,
                                           sessionWindows: Array(0..<max(1, t - 1)).map { i * 1440 + $0 * 300 },
                                           hitLimit: false, window: "Week")
        }
        h.since = cal.date(byAdding: .day, value: -(tiers.count - 1), to: today)
        h.reportedPlan = id == "claude" ? "default_claude_max_5x" : "plus"
        apps[id] = h
    }
}
