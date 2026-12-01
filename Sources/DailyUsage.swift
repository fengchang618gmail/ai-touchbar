import Foundation

struct DailyUsage {
    var tokens: Int?
    var isLoading = false
    var since: Date

    var compact: String {
        if isLoading { return "今日 …M" }
        guard let tokens else { return "今日 —M" }
        return "今日 " + String(format: "%.2fM", Double(tokens) / 1_000_000)
    }
}

private func tokenSum(_ values: [Int]) -> Int {
    values.reduce(0) { sum, value in
        let (next, overflow) = sum.addingReportingOverflow(value)
        return overflow ? Int.max : next
    }
}

private struct DailyEvent {
    let session: String
    let timestamp: TimeInterval
    let tokens: Int
}

/// A reader retains numeric usage counters only. It scans history once, then reads appended bytes.
private final class DailyLog {
    let agent: Agent
    var session: String
    var offset: UInt64 = 0
    var inode: UInt64?
    var modified: Date?
    var failed = false
    var skippingLine = false
    var pending = Data()
    var codexHighWater = 0
    var codexToday = 0
    var messageCounters: [String: [String: Int]] = [:]
    var messageEvents: [String: DailyEvent] = [:]
    var resultEvents: [String: DailyEvent] = [:]
    var resultTimes: [String: TimeInterval] = [:]
    var resultCounters: [String: Int] = [:]
    var resultDeltaCounters: [String: Int] = [:]

    init(agent: Agent, session: String) {
        self.agent = agent
        self.session = session
    }

    func read(_ url: URL, size: UInt64, fileID: UInt64?, date: Date, budget: Int,
              since: Date, until: Date) -> Int {
        guard let file = try? FileHandle(forReadingFrom: url) else { failed = true; return 0 }
        defer { try? file.close() }
        var read = 0
        do {
            try file.seek(toOffset: offset)
            while offset < size && read < budget {
                let length = min(1_048_576, min(budget - read, Int(min(size - offset, UInt64(Int.max)))))
                guard let data = try file.read(upToCount: length), !data.isEmpty else { failed = true; break }
                offset += UInt64(data.count)
                read += data.count
                pending.append(data)
                var start = pending.startIndex
                while let newline = pending[start...].firstIndex(of: 10) {
                    if !skippingLine { consume(Data(pending[start..<newline]), since: since, until: until) }
                    skippingLine = false
                    start = pending.index(after: newline)
                }
                pending = Data(pending[start...])
                if pending.count > 8_388_608 {
                    // Don't retain arbitrarily large prompt/image payloads in memory.
                    // Token events are small; skip the oversized non-usage line.
                    if agent == .claude || pending.range(of: Data("token_count".utf8)) != nil { failed = true }
                    pending.removeAll()
                    skippingLine = true
                }
            }
            inode = fileID
            modified = date
        } catch { failed = true }
        return read
    }

    private func consume(_ data: Data, since: Date, until: Date) {
        let marker = agent == .codex ? "token_count" : "\"usage\""
        let isMeta = agent == .codex && data.range(of: Data("\"session_meta\"".utf8)) != nil
        guard isMeta || data.range(of: Data(marker.utf8)) != nil ||
                (agent == .claude && data.range(of: Data("\"model_usage_since_last_result\"".utf8)) != nil) ||
                (agent == .claude && data.range(of: Data("\"modelUsage\"".utf8)) != nil),
              let record = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        if isMeta, record["type"] as? String == "session_meta",
           let payload = record["payload"] as? [String: Any], let id = payload["id"] as? String {
            session = id
            return
        }
        guard let timestamp = UsageMonitor.parseTimestamp(record["timestamp"] as? String),
              timestamp < until.timeIntervalSince1970 else { return }
        let today = timestamp >= since.timeIntervalSince1970
        if agent == .codex {
            guard record["type"] as? String == "event_msg",
                  let payload = record["payload"] as? [String: Any], payload["type"] as? String == "token_count",
                  let info = payload["info"] as? [String: Any],
                  let usage = info["total_token_usage"] as? [String: Any],
                  let count = usage["total_tokens"] as? Int, count >= 0 else { return }
            let delta = max(0, count - codexHighWater)
            codexHighWater = max(codexHighWater, count)
            if today { codexToday = tokenSum([codexToday, delta]) }
            return
        }
        let sid = record["sessionId"] as? String ?? record["session_id"] as? String ?? session
        if record["type"] as? String == "assistant",
           let message = record["message"] as? [String: Any], let id = message["id"] as? String,
           let usage = message["usage"] as? [String: Any] {
            var previous = messageCounters[id] ?? [:]
            for key in ["input_tokens", "output_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"] {
                guard let count = usage[key] as? Int, count >= 0 else { continue }
                let old = previous[key] ?? 0
                previous[key] = max(old, count)
                if today && count > old {
                    messageEvents["\(id)|\(key)|\(count)"] = DailyEvent(session: sid, timestamp: timestamp, tokens: count - old)
                }
            }
            messageCounters[id] = previous
        } else if record["type"] as? String == "result" {
            let resultID = (record["result_index"] as? Int).map { "index:\($0)" }
                ?? record["uuid"] as? String ?? String(timestamp)
            let key = "\(sid)|\(resultID)"
            let total: Int
            if let models = record["model_usage_since_last_result"] as? [String: [String: Any]], !models.isEmpty {
                let current = tokenSum(models.values.map(Self.modelTokens))
                guard current > 0 else { return }
                total = max(0, current - (resultDeltaCounters[key] ?? 0))
                resultDeltaCounters[key] = max(resultDeltaCounters[key] ?? 0, current)
            } else if let models = record["modelUsage"] as? [String: [String: Any]], !models.isEmpty {
                let current = tokenSum(models.values.map(Self.modelTokens))
                guard current > 0 else { return }
                total = max(0, current - (resultCounters[sid] ?? 0))
                resultCounters[sid] = max(resultCounters[sid] ?? 0, current)
            } else if let usage = record["usage"] as? [String: Any] {
                let current = tokenSum(["input_tokens", "output_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"].compactMap { usage[$0] as? Int }.filter { $0 >= 0 })
                guard current > 0 else { return }
                total = max(0, current - (resultCounters[sid] ?? 0))
                resultCounters[sid] = max(resultCounters[sid] ?? 0, current)
            } else { return }
            resultTimes[sid] = max(resultTimes[sid] ?? 0, timestamp)
            if today {
                resultEvents[key] = DailyEvent(session: sid, timestamp: timestamp,
                                               tokens: tokenSum([resultEvents[key]?.tokens ?? 0, total]))
            }
        }
    }

    private static func modelTokens(_ usage: [String: Any]) -> Int {
        tokenSum(["inputTokens", "outputTokens", "cacheCreationInputTokens", "cacheReadInputTokens"]
            .compactMap { usage[$0] as? Int }.filter { $0 >= 0 })
    }
}

final class DailyUsageMonitor {
    private let agent: Agent
    private let roots: [URL]
    private let clock: () -> Date
    private let calendar: Calendar
    private var day: Date?
    private var end: Date?
    private var scanned: Date?
    private var candidates: [URL] = []
    private var logs: [URL: DailyLog] = [:]
    private var hasSource = false
    private var scanFailed = false

    init(agent: Agent, roots: [URL]? = nil, calendar: Calendar = .autoupdatingCurrent,
         clock: @escaping () -> Date = Date.init) {
        self.agent = agent
        self.calendar = calendar
        self.clock = clock
        if let roots { self.roots = roots }
        else if agent == .codex {
            self.roots = ["sessions", "archived_sessions"].map { codexDirectory().appendingPathComponent($0) }
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let directory = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
                .map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".claude")
            self.roots = [directory.appendingPathComponent("projects")] + ["Claude", "Claude-3p"].map {
                home.appendingPathComponent("Library/Application Support/\($0)/local-agent-mode-sessions")
            }
        }
    }

    func refresh() -> DailyUsage {
        let now = clock()
        let start = calendar.startOfDay(for: now)
        if day != start {
            day = start
            end = calendar.date(byAdding: .day, value: 1, to: start)
            logs.removeAll()
            candidates.removeAll()
            scanned = nil
        }
        guard let end else { return DailyUsage(tokens: nil, since: start) }
        if scanned == nil || now.timeIntervalSince(scanned!) >= 15 {
            scan(since: start)
            scanned = now
        }
        var budget = 33_554_432
        var loading = false
        for url in candidates {
            guard let info = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = (info[.size] as? NSNumber)?.uint64Value,
                  let modified = info[.modificationDate] as? Date else { logs.removeValue(forKey: url); continue }
            let inode = (info[.systemFileNumber] as? NSNumber)?.uint64Value
            var log = logs[url] ?? DailyLog(agent: agent, session: url.deletingPathExtension().lastPathComponent)
            if log.inode != nil && (log.inode != inode || size < log.offset ||
                (size == log.offset && log.modified != modified)) {
                log = DailyLog(agent: agent, session: url.deletingPathExtension().lastPathComponent)
            }
            if log.offset < size && budget > 0 {
                budget -= log.read(url, size: size, fileID: inode, date: modified, budget: budget, since: start, until: end)
            }
            loading = loading || log.offset < size
            logs[url] = log
        }
        guard hasSource, !scanFailed, !logs.values.contains(where: \.failed) else {
            return DailyUsage(tokens: nil, since: start)
        }
        let total: Int
        if agent == .codex {
            // A rollout moved to archive or copied under a second name is still one session.
            var sessions: [String: Int] = [:]
            for log in logs.values { sessions[log.session] = max(sessions[log.session] ?? 0, log.codexToday) }
            total = tokenSum(Array(sessions.values))
        } else {
            var messages: [String: DailyEvent] = [:]
            var results: [String: DailyEvent] = [:]
            var boundaries: [String: TimeInterval] = [:]
            for log in logs.values {
                messages.merge(log.messageEvents) { $0.tokens >= $1.tokens ? $0 : $1 }
                results.merge(log.resultEvents) { $0.tokens >= $1.tokens ? $0 : $1 }
                boundaries.merge(log.resultTimes, uniquingKeysWith: max)
            }
            // Cowork result summaries cover earlier assistant messages in the same session.
            let uncovered = messages.values.filter { $0.timestamp > (boundaries[$0.session] ?? 0) }
            total = tokenSum(results.values.map(\.tokens) + uncovered.map(\.tokens))
        }
        return DailyUsage(tokens: total, isLoading: loading, since: start)
    }

    private func scan(since: Date) {
        let fm = FileManager.default
        hasSource = false
        scanFailed = false
        var paths = Set<URL>()
        for root in roots {
            var directory: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &directory), directory.boolValue else { continue }
            hasSource = true
            let canonical = root.resolvingSymlinksInPath()
            guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey], options: [.skipsHiddenFiles], errorHandler: { [weak self] _, _ in
                self?.scanFailed = true
                return true
            }) else { scanFailed = true; continue }
            for case let url as URL in enumerator {
                let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey])
                guard info?.isRegularFile == true, info?.isSymbolicLink != true, url.pathExtension == "jsonl",
                      (info?.contentModificationDate ?? .distantPast) >= since else { continue }
                if root.lastPathComponent == "local-agent-mode-sessions" && url.lastPathComponent != "audit.jsonl" { continue }
                let resolved = url.resolvingSymlinksInPath()
                guard resolved.path.hasPrefix(canonical.path + "/") else { continue }
                paths.insert(resolved)
            }
        }
        candidates = paths.sorted { $0.path < $1.path }
        logs = logs.filter { paths.contains($0.key) }
    }
}
