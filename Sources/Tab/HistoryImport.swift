import Foundation

// Past activity (v5.1). Usage history used to start the day TAB was installed. Claude Code and
// Codex already keep logs of their own on this Mac, with a time and token counts for every reply,
// so TAB can fill in the days before. Rules (docs/usage-history/BACKFILL.md):
// - Read only: TAB opens those files for reading and never writes, moves or deletes anything there.
// - Local only: no network. Numbers only: time, token counts, model and session id. Message text is
//   never decoded into anything kept.
// - Days are local days. Repeated entries count once. A day TAB tracked live is never touched, and
//   running it again changes nothing (`UsageHistory.mergeEstimated`).
// - Every day it adds is marked estimated. Claude Code's logs have no share of the limit, so those
//   days compare with the person's own typical day instead (`DayUsage.tier(typical:)`).

/// What one import of one app found, for Settings and the history page.
struct ImportReport: Equatable {
    var app: String
    /// The folder looked in, with the home folder as "~".
    var folder: String
    var folderMissing = false
    var folderUnreadable = false
    var files = 0
    var unreadableFiles = 0
    var compressedSkipped = 0
    /// Local days with any use in the logs (within the last 6 months, before the first live day).
    var daysFound = 0
    /// Days added or updated in the history this time.
    var daysChanged = 0

    var source: String { app == "claude" ? "Claude Code" : "Codex" }

    /// One plain line on what happened. Never silent: no logs and no access each say so.
    var message: String {
        if folderUnreadable { return "TAB couldn't read \(folder). Check that TAB is allowed to open files in your home folder." }
        if folderMissing || (files == 0 && compressedSkipped == 0) { return "No \(source) logs on this Mac, so there's no past activity to add." }
        var s: String
        if daysFound == 0 {
            s = "\(source)'s logs have no use from the last 6 months."
        } else if daysChanged == 0 {
            s = "Past activity is up to date: \(daysFound) day\(daysFound == 1 ? "" : "s") from \(source)'s logs."
        } else {
            s = "Added \(daysChanged) past day\(daysChanged == 1 ? "" : "s") from \(source)'s logs."
        }
        if unreadableFiles > 0 { s += " TAB couldn't read \(unreadableFiles) file\(unreadableFiles == 1 ? "" : "s")." }
        if compressedSkipped > 0 { s += " \(compressedSkipped) compressed file\(compressedSkipped == 1 ? " was" : "s were") skipped." }
        return s
    }
}

/// What the logs add up to, before it's merged into the history.
struct ImportedDays {
    var days: [String: DayUsage] = [:]
    var report: ImportReport
}

enum HistoryImport {
    static var claudeFolder: URL {
        if let d = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !d.isEmpty {
            return URL(fileURLWithPath: d).appendingPathComponent("projects")
        }
        return homeURL(".claude/projects")
    }
    static var codexFolders: [URL] { [CodexLocal.home.appendingPathComponent("sessions"), CodexLocal.home.appendingPathComponent("archived_sessions")] }

    static func display(_ u: URL) -> String {
        let home = homeURL("").path
        return u.path.hasPrefix(home) ? "~/" + u.path.dropFirst(home.count).drop(while: { $0 == "/" }) : u.path
    }

    // MARK: Files

    /// Log files under `roots`, plain `.jsonl` files only (never a link, pipe or folder outside),
    /// changed since `cutoff`: an older file can't hold a day TAB still keeps.
    static func logFiles(in roots: [URL], since cutoff: Date, report: inout ImportReport) -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        var anyFolder = false
        for root in roots {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else { continue }
            anyFolder = true
            guard fm.isReadableFile(atPath: root.path), (try? fm.contentsOfDirectory(atPath: root.path)) != nil else {
                report.folderUnreadable = true
                continue
            }
            let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { continue }
            for case let u as URL in e {
                guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isSymbolicLink != true, v.isRegularFile == true else { continue }
                let name = u.lastPathComponent.lowercased()
                if name.hasSuffix(".jsonl.gz") || name.hasSuffix(".jsonl.zst") || name.hasSuffix(".jsonl.zstd") {
                    if (v.contentModificationDate ?? .distantFuture) >= cutoff { report.compressedSkipped += 1 }
                    continue
                }
                guard u.pathExtension == "jsonl", (v.contentModificationDate ?? .distantFuture) >= cutoff else { continue }
                out.append(u)
            }
        }
        if !anyFolder { report.folderMissing = true }
        report.files = out.count
        return out.sorted { $0.path < $1.path }
    }

    /// Calls `line` for every line of a file, reading it in chunks so a log of hundreds of MB never
    /// sits in memory. `wanted` is checked on the raw bytes first, so most lines are never parsed.
    /// Returns false if the file couldn't be opened.
    @discardableResult
    static func eachLine(of url: URL, chunk: Int = 1 << 20, containing wanted: [Data], _ line: (Data) -> Void) -> Bool {
        // A plain file only, so reading can't hang on a pipe or follow a link somewhere else.
        guard Files.isSmallRegularFile(url.path, max: Int.max), let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        var buffer = Data()
        let newline = UInt8(ascii: "\n")
        func emit(_ d: Data) {
            guard !d.isEmpty, wanted.contains(where: { d.range(of: $0) != nil }) else { return }
            line(d)
        }
        while true {
            let next = autoreleasepool { (try? h.read(upToCount: chunk)) ?? Data() }
            if next.isEmpty { break }
            buffer.append(next)
            var start = buffer.startIndex
            while let nl = buffer[start...].firstIndex(of: newline) {
                emit(buffer.subdata(in: start..<nl))
                start = buffer.index(after: nl)
            }
            buffer = buffer.subdata(in: start..<buffer.endIndex)
        }
        emit(buffer)   // a last line with no newline
        return true
    }

    /// The self-test's day-boundary check runs in another time zone. Never set in the app.
    static var zoneForTests: TimeZone?

    /// The local day of a moment, "2026-11-24", like `UsageHistory.key` but safe off the main thread.
    static func dayKey(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zoneForTests ?? .current
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The oldest moment worth reading: the first day of the oldest month TAB keeps.
    static func cutoff(now: Date) -> Date {
        let cal = Calendar.current
        let month = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now
        return cal.date(byAdding: .month, value: -(UsageHistory.keepMonths - 1), to: month) ?? month
    }

    final class Timestamps {
        private let f1: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
        private let f2: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
        func parse(_ v: Any?) -> Date? {
            guard let s = v as? String else { return nil }
            return f1.date(from: s) ?? f2.date(from: s)
        }
    }

    static func int(_ v: Any?) -> Int { max(0, Int(J.num(v)?.rounded() ?? 0)) }

    /// A model name worth keeping: short and plain, never anything else from the log.
    static func modelName(_ v: Any?) -> String? {
        guard let s = v as? String, s != "<synthetic>", (1...64).contains(s.count),
              s.range(of: #"^[A-Za-z0-9_.:\-]+$"#, options: .regularExpression) != nil else { return nil }
        return s
    }

    /// Adds up tokens per day: model with the most tokens, sessions counted once each.
    struct DayTally {
        var tokens = TokenCounts()
        var models: [String: Double] = [:]
        var sessions: Set<String> = []

        mutating func add(_ t: TokenCounts, model: String?, session: String?) {
            tokens = tokens + t
            if let model { models[model, default: 0] += t.weighted }
            if let session { sessions.insert(session) }
        }

        func apply(to d: inout DayUsage) {
            d.tokens = tokens
            d.model = models.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key
            d.logSessions = sessions.count
        }
    }

    // MARK: Claude Code

    /// One reply from Claude Code's logs. Claude Code writes a reply as several lines (one per
    /// content block), each repeating the same usage, and a resumed session can copy earlier lines
    /// into a new file. `message.id` + `requestId` names the reply, so it counts once.
    struct ClaudeReply {
        var key: String
        var at: Date
        var tokens: TokenCounts
        var model: String?
        var session: String?
    }

    static func claudeReply(_ line: Data, times: Timestamps) -> ClaudeReply? {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              o["type"] as? String == "assistant",
              let m = o["message"] as? [String: Any], let u = m["usage"] as? [String: Any],
              let at = times.parse(o["timestamp"]) else { return nil }
        let id = (m["id"] as? String) ?? ""
        let req = (o["requestId"] as? String) ?? ""
        // No id at all: the line's own uuid still keeps an exact repeat from counting twice.
        let key = id.isEmpty && req.isEmpty ? "uuid:" + ((o["uuid"] as? String) ?? UUID().uuidString) : id + "|" + req
        let t = TokenCounts(input: int(u["input_tokens"]), output: int(u["output_tokens"]),
                            cacheWrite: int(u["cache_creation_input_tokens"]), cacheRead: int(u["cache_read_input_tokens"]))
        let model = modelName(m["model"])
        if model == nil && t.total == 0 { return nil }   // "<synthetic>" replies use no tokens
        return ClaudeReply(key: key, at: at, tokens: t, model: model,
                           session: (o["sessionId"] as? String) ?? (o["session_id"] as? String))
    }

    /// Reads Claude Code's logs into days. Off the main thread.
    static func readClaude(root: URL = claudeFolder, now: Date = Date(), chunk: Int = 1 << 20) -> ImportedDays {
        var report = ImportReport(app: "claude", folder: display(root))
        let cut = cutoff(now: now)
        let files = logFiles(in: [root], since: cut, report: &report)
        let times = Timestamps()
        var replies: [String: ClaudeReply] = [:]
        let wanted = [Data("\"usage\"".utf8)]
        for f in files {
            let ok = eachLine(of: f, chunk: chunk, containing: wanted) { line in
                guard let r = claudeReply(line, times: times), r.at >= cut else { return }
                // A reply repeated with different numbers (rare): the fuller one wins.
                if let old = replies[r.key], old.tokens.total >= r.tokens.total { return }
                replies[r.key] = r
            }
            if !ok { report.unreadableFiles += 1 }
        }
        var tally: [String: DayTally] = [:]
        for r in replies.values { tally[dayKey(r.at), default: DayTally()].add(r.tokens, model: r.model, session: r.session) }
        var days: [String: DayUsage] = [:]
        for (k, t) in tally where t.tokens.total > 0 {
            var d = DayUsage(estimated: true)
            t.apply(to: &d)
            days[k] = d
        }
        report.daysFound = days.count
        return ImportedDays(days: days, report: report)
    }

    // MARK: Codex

    /// One `token_count` event from a Codex session file: the session's running total (and the
    /// last turn's), and the limits Codex saw then.
    struct CodexEvent {
        var at: Date
        var session: String
        var total: TokenCounts?
        var last: TokenCounts?
        var model: String?
        var limits: [UsageLimit]
    }

    static func codexTokens(_ v: Any?) -> TokenCounts? {
        guard let u = v as? [String: Any] else { return nil }
        // Codex counts cached input inside input_tokens; TAB keeps them apart.
        let input = int(u["input_tokens"]), cached = min(int(u["cached_input_tokens"]), input)
        return TokenCounts(input: input - cached, output: int(u["output_tokens"]), cacheWrite: 0, cacheRead: cached)
    }

    /// Reads one Codex session file's events. The session id comes from its `session_meta` line,
    /// else the file name, so the same session in two files (resumed or archived) counts once.
    static func codexEvents(_ url: URL, times: Timestamps, chunk: Int = 1 << 20) -> [CodexEvent]? {
        var session = url.deletingPathExtension().lastPathComponent
        var model: String?
        var out: [CodexEvent] = []
        let wanted = [Data("token_count".utf8), Data("session_meta".utf8), Data("turn_context".utf8)]
        let ok = eachLine(of: url, chunk: chunk, containing: wanted) { line in
            guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
            let p = o["payload"] as? [String: Any] ?? [:]
            switch (o["type"] as? String, p["type"] as? String) {
            case ("session_meta", _):
                if let id = p["id"] as? String, (1...128).contains(id.count) { session = id }
            case ("turn_context", _):
                model = modelName(p["model"]) ?? model
            case (_, "token_count"):
                guard let at = times.parse(o["timestamp"]) else { return }
                let info = p["info"] as? [String: Any]
                var limits: [UsageLimit] = []
                if let rl = p["rate_limits"], !(rl is NSNull) { limits = CodexProvider.limits(from: rl, base: at) }
                let e = CodexEvent(at: at, session: session, total: codexTokens(info?["total_token_usage"]),
                                   last: codexTokens(info?["last_token_usage"]), model: model, limits: limits)
                if e.total != nil || e.last != nil || !e.limits.isEmpty { out.append(e) }
            default:
                break
            }
        }
        // Events seen before the session_meta line (shouldn't happen) still join the right session.
        for i in out.indices { out[i].session = session }
        return ok ? out : nil
    }

    /// Turns Codex events into days. Tokens: each session's running total only goes up, so a day
    /// gets what it rose by (a total that falls means Codex started counting again). Repeated
    /// events (the same session, time and total) count once, so a per-turn number and the running
    /// total are never added together. Limits: replayed through the same rules as live readings.
    @MainActor
    static func codexDays(_ events: [CodexEvent], now: Date = Date()) -> [String: DayUsage] {
        var tally: [String: DayTally] = [:]
        let bySession = Dictionary(grouping: events, by: \.session)
        for (session, list) in bySession {
            var seen = Set<String>()
            let sorted = list.sorted { $0.at < $1.at }.filter { e in
                let sig = "\(e.at.timeIntervalSince1970)|\(e.total?.total ?? -1)|\(e.last?.total ?? -1)"
                return seen.insert(sig).inserted
            }
            var prev: TokenCounts? = nil
            for e in sorted {
                var add: TokenCounts?
                if let t = e.total {
                    if let p = prev, t.total >= p.total {
                        add = TokenCounts(input: max(0, t.input - p.input), output: max(0, t.output - p.output),
                                          cacheWrite: 0, cacheRead: max(0, t.cacheRead - p.cacheRead))
                    } else {
                        add = t
                    }
                    prev = t
                } else if prev == nil {
                    add = e.last   // no running total in this file: the per-turn numbers, once each
                }
                if let a = add, a.total > 0 { tally[dayKey(e.at), default: DayTally()].add(a, model: e.model, session: session) }
                else if add != nil { tally[dayKey(e.at), default: DayTally()].sessions.insert(session) }
            }
        }
        // The limits Codex saw, replayed in time order through TAB's own diary rules (memory only).
        let replay = UsageHistory(file: nil)
        var seenLimits = Set<String>()
        for e in events.filter({ !$0.limits.isEmpty }).sorted(by: { $0.at < $1.at }) {
            let sig = "\(e.at.timeIntervalSince1970)|" + e.limits.map { "\($0.label)\($0.percentLeft)" }.joined()
            guard seenLimits.insert(sig).inserted else { continue }
            replay.record("codex", account: "logs", limits: e.limits, at: e.at)
        }
        var days: [String: DayUsage] = [:]
        for (k, d) in replay.apps["codex"]?.days ?? [:] {
            var d = d
            d.estimated = true
            d.percentFromLogs = true
            days[k] = d
        }
        for (k, t) in tally {
            var d = days[k] ?? DayUsage(estimated: true)
            t.apply(to: &d)
            days[k] = d
        }
        let cut = dayKey(cutoff(now: now))
        return days.filter { $0.key >= cut && !$0.value.isEmpty }
    }

    /// Reads Codex's session files (live and archived). Parsing is off the main thread; the limit
    /// replay is quick and runs on it.
    static func readCodex(roots: [URL] = codexFolders, now: Date = Date(), chunk: Int = 1 << 20) async -> ImportedDays {
        let parsed: (events: [CodexEvent], report: ImportReport) = await Task.detached(priority: .utility) {
            var report = ImportReport(app: "codex", folder: display(roots.first?.deletingLastPathComponent() ?? CodexLocal.home))
            let files = logFiles(in: roots, since: cutoff(now: now), report: &report)
            let times = Timestamps()
            var events: [CodexEvent] = []
            for f in files {
                if let e = codexEvents(f, times: times, chunk: chunk) { events += e } else { report.unreadableFiles += 1 }
            }
            return (events, report)
        }.value
        let days = await MainActor.run { codexDays(parsed.events, now: now) }
        var report = parsed.report
        report.daysFound = days.count
        return ImportedDays(days: days, report: report)
    }

    static func read(_ app: String, now: Date = Date()) async -> ImportedDays? {
        switch app {
        case "claude": return await Task.detached(priority: .utility) { readClaude(now: now) }.value
        case "codex": return await readCodex(now: now)
        default: return nil
        }
    }

    /// Apps whose local logs TAB can read.
    static let apps = ["claude", "codex"]

    #if DEBUG
    /// `TAB --import-dry-run`: what an import would find, in numbers only. Writes nothing.
    @MainActor static func dryRun() {
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            for app in apps {
                let started = Date()
                guard let r = await read(app) else { continue }
                let secs = String(format: "%.1f", Date().timeIntervalSince(started))
                print("\(app): \(r.report.files) files, \(r.days.count) days, \(secs)s. \(r.report.message)")
                var months: [String: (days: Int, tokens: Int, sessions: Int, pct: Int)] = [:]
                for (k, d) in r.days {
                    var m = months[String(k.prefix(7)), default: (0, 0, 0, 0)]
                    m.days += 1; m.tokens += d.tokens?.total ?? 0; m.sessions += d.logSessions ?? 0
                    if d.percentFromLogs == true { m.pct += 1 }
                    months[String(k.prefix(7))] = m
                }
                for (k, m) in months.sorted(by: { $0.key < $1.key }) {
                    print("  \(k): \(m.days) days, \(m.tokens) tokens, \(m.sessions) session-days, \(m.pct) days with limits")
                }
            }
            sem.signal()
        }
        while sem.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    #endif
}

// MARK: Store

extension Store {
    /// Connected apps whose local logs TAB can read.
    var pastActivityApps: [String] { connected.filter { HistoryImport.apps.contains($0) } }

    /// Fills in days before TAB was installed, from local logs (v5.1). In the background; the
    /// history is only touched on the main thread, after the reading is done. Only the real store
    /// imports: previews, sample stores and the self-test never read anyone's logs.
    @discardableResult
    func importPastActivity(_ only: [String]? = nil, now: Date = Date()) async -> [ImportReport] {
        guard history.savesToDisk, !Store.isPreview, !devFrozen, !importingPastActivity else { return [] }
        let ids = (only ?? pastActivityApps).filter { pastActivityApps.contains($0) }
        guard !ids.isEmpty else { return [] }
        importingPastActivity = true
        defer { importingPastActivity = false }
        var out: [ImportReport] = []
        for id in ids {
            guard var r = await HistoryImport.read(id, now: now) else { continue }
            // The app may have been removed while its logs were read: then nothing is added.
            guard connected.contains(id) else { continue }
            r.report.daysChanged = history.mergeEstimated(id, days: r.days, now: now)
            pastActivity[id] = r.report
            out.append(r.report)
            if !pastActivityImported.contains(id) { pastActivityImported.append(id) }
            // Counts only, never paths' contents. The folder is a fixed place, not personal data.
            Diagnostics.log("history import \(id): \(r.report.files) files, \(r.report.daysFound) days, \(r.report.daysChanged) changed")
        }
        return out
    }

    /// The first time an app is connected (and on the first launch after this update), once.
    func autoImportPastActivity() async {
        guard onboardingDone else { return }
        let todo = pastActivityApps.filter { !pastActivityImported.contains($0) }
        if !todo.isEmpty { await importPastActivity(todo) }
    }

    /// Settings' line under "Past activity".
    var pastActivityLine: String {
        if importingPastActivity { return "Reading Claude Code and Codex logs on this Mac…" }
        let lines = pastActivityApps.compactMap { pastActivity[$0]?.message }
        if !lines.isEmpty { return lines.joined(separator: " ") }
        if pastActivityApps.isEmpty { return "Connect Claude or ChatGPT to add days from before TAB was installed" }
        return "Adds days from before TAB was installed, from Claude Code and Codex logs on this Mac"
    }
}
