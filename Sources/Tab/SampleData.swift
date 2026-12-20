import SwiftUI

// Sample data for the Xcode previews, the Developer menu and the self-test. It is in release
// builds too, because `--self-test` runs on the installed app. A sample store saves to a scratch
// settings suite and never fetches anything.

extension Store {
    /// Sample apps for previews and fakes. Uses the real app (with its icon) when it is installed.
    func sampleApp(_ id: String) -> AIApp {
        if let a = app(id) { return a }
        let e = Catalog.entry(id)
        return AIApp(id: id, name: e?.name ?? id.capitalized, category: e?.category ?? "AI app", appURL: nil,
                     supported: e?.providerID != nil, credentialFound: true, hint: e?.hint ?? "", source: e?.source ?? "")
    }

    /// Limits for one app at `pct` left: a session limit plus a roomier weekly one.
    static func sampleLimits(_ id: String, pct: Double) -> [UsageLimit] {
        let hour: TimeInterval = 3600
        if id == "cursor" {
            return [UsageLimit(kind: .only, label: "Month", percentLeft: pct, resetsAt: Date().addingTimeInterval(12 * 24 * hour))]
        }
        return [UsageLimit(kind: .short, label: "5 hours", percentLeft: pct, resetsAt: Date().addingTimeInterval(2.5 * hour)),
                UsageLimit(kind: .long, label: "Week", percentLeft: min(100, pct + 35), resetsAt: Date().addingTimeInterval(4 * 24 * hour))]
    }

    /// A weekly limit that resets in 9 hours with 85% left: TAB's "use it" recommendation.
    static func useItLimits(_ id: String) -> [UsageLimit] {
        [UsageLimit(kind: .short, label: "5 hours", percentLeft: 90, resetsAt: Date().addingTimeInterval(3 * 3600)),
         UsageLimit(kind: .long, label: "Week", percentLeft: 85, resetsAt: Date().addingTimeInterval(9 * 3600))]
    }

    /// A store filled with sample data, for previews. Nothing is saved and nothing is fetched.
    static func preview(apps: [String: Double] = ["claude": 62, "codex": 88],
                        onboardingDone: Bool = true, threshold: Double = 40,
                        mode: WatchMode = .session) -> Store {
        // A scratch settings suite, so sample data never touches the real settings.
        let suite = "edu.umd.inst474.tab.preview"
        let scratch = UserDefaults(suiteName: suite) ?? UserDefaults()
        scratch.removePersistentDomain(forName: suite)
        let s = Store(defaults: scratch)
        s.devFrozen = true
        s.detected = Detector.scan()
        for id in apps.keys where s.app(id) == nil { s.detected.append(s.sampleApp(id)) }
        s.watch = mode
        s.setLevels(red: min(25, threshold - Store.levelGap), yellow: threshold)
        s.onboardingDone = onboardingDone
        s.connected = apps.keys.sorted()
        for (id, pct) in apps {
            s.snapshots[id] = ProviderSnapshot(limits: sampleLimits(id, pct: pct), fetchedAt: Date())
        }
        s.tipsSeen = true
        return s
    }

    /// The day the usage history screens are drawn on in Figma: Sunday, November 29, 2026.
    nonisolated static let figmaToday = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 12)) ?? Date()

    /// A sample store with Claude and ChatGPT and their sample usage history (v5), for previews,
    /// the Developer menu and snapshots. Memory only: a preview store's history has no file.
    static func historyPreview(now: Date = figmaToday) -> Store {
        let s = preview(apps: ["claude": 24, "codex": 88])
        s.connected = ["claude", "codex"]
        s.history.fillSample("claude", now: now)
        s.history.fillSample("codex", now: now)
        return s
    }

    /// A sample Claude history right after install (v5.1): three days tracked live, and the weeks
    /// before estimated from Claude Code's logs (tokens only). Memory only.
    static func pastActivityPreview(now: Date = figmaToday) -> Store {
        let s = preview(apps: ["claude": 62])
        s.connected = ["claude"]
        let cal = Calendar.current
        let pattern = [0, 3, 8, 2, 0, 12, 5, 1, 0, 6, 20, 4, 0, 0, 9, 3, 7, 0, 2, 15, 6, 0, 4, 3, 11, 0, 5, 2]
        var days: [String: DayUsage] = [:]
        for (i, m) in pattern.enumerated() where m > 0 {
            guard let d = cal.date(byAdding: .day, value: -(i + 3), to: now) else { continue }
            days[HistoryImport.dayKey(d)] = DayUsage(tokens: TokenCounts(input: m * 2_000, output: m * 9_000, cacheWrite: m * 40_000, cacheRead: m * 900_000),
                                                     model: "claude-opus-5-5", logSessions: max(1, m / 4))
        }
        let start = cal.date(byAdding: .day, value: -2, to: now)!
        func week(_ used: Double, _ at: Date) -> [UsageLimit] {
            [UsageLimit(kind: .short, label: "5 hours", percentLeft: 100 - used * 2, resetsAt: at.addingTimeInterval(3 * 3600)),
             UsageLimit(kind: .long, label: "Week", percentLeft: 100 - used, resetsAt: start.addingTimeInterval(5 * 86400))]
        }
        for (i, u) in [(0, 2.0), (0, 6.0), (1, 9.0), (2, 12.0), (2, 13.0)] {
            s.history.record("claude", account: "auto", limits: week(u, start), at: start.addingTimeInterval(Double(i) * 86400 + Double(u) * 600))
        }
        s.history.mergeEstimated("claude", days: days, now: now)
        s.history.notePlan("claude", reported: "default_claude_max_5x")
        return s
    }

    /// Sample accounts for the v4 screens: two Claude sign-ins (and two ChatGPT ones when asked),
    /// the work one low and the personal one with room. Dummy emails only.
    func addSampleAccounts(_ id: String, first: Double = 24, second: Double = 81) {
        let emails = ["maya@brightpixel.co", "maya.chen@gmail.com"]
        accounts[id] = [Account(id: "\(id)-1", email: emails[0], source: "auto", order: 0),
                        Account(id: "\(id)-2", email: emails[1], source: "code", order: 1)]
        accountSnapshots[id] = ["\(id)-1": ProviderSnapshot(limits: Self.sampleLimits(id, pct: first), fetchedAt: Date()),
                                "\(id)-2": ProviderSnapshot(limits: Self.sampleLimits(id, pct: second), fetchedAt: Date())]
        if !connected.contains(id) { connected.append(id) }
        useAccountInUse(id)
        updateAlerts()
    }
}
