import Darwin
import Foundation
import SQLite3

func codexDirectory() -> URL {
    if let path = ProcessInfo.processInfo.environment["CODEX_HOME"], !path.isEmpty {
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
}


struct Quota {
    let minutes: Int
    let used: Double
    let resets: Double
    let observedAt: Double

    init(minutes: Int, used: Double, resets: Double, observedAt: Double = 0) {
        self.minutes = minutes
        self.used = used
        self.resets = resets
        self.observedAt = observedAt
    }

    func remainingText(at now: TimeInterval = Date().timeIntervalSince1970) -> String {
        guard resets > now else { return "待刷新" }
        return remainingPercent.map { "\(Int($0.rounded()))%" } ?? "未知"
    }

    var remainingPercent: Double? {
        guard used.isFinite else { return nil }
        return min(100, max(0, 100 - used))
    }

    var shortWindow: String {
        if minutes % 1440 == 0 { return "\(minutes / 1440)d" }
        if minutes % 60 == 0 { return "\(minutes / 60)h" }
        return "\(minutes)m"
    }

    var label: String {
        if minutes % 1440 == 0 { return "\(minutes / 1440)天" }
        if minutes % 60 == 0 { return "\(minutes / 60)小时" }
        return "\(minutes)分钟"
    }
}

struct SessionState {
    enum Phase {
        case unknown, working, finished, interrupted, failed
    }

    var phase = Phase.unknown
    var activity = 0.0
    var total: Int?
    var model: ModelIdentity?
    var allowance: [Quota] = []
    var allowanceTime = 0.0

    var isWorking: Bool {
        phase == .working && Date().timeIntervalSince1970 - activity < 1200
    }
}

private let eventMarker = Data("\"event_msg\"".utf8)

private final class Rollout {
    var offset: UInt64 = 0
    var observedSize: UInt64 = 0
    var inode: UInt64?
    var remaining = Data()
    var skippingPartialLine = false
    var state = SessionState()
    private var searchedModel = false

    func update(_ url: URL, size: UInt64, fileID: UInt64?, timestamp: Double) {
        guard inode != fileID || observedSize != size || offset < size else { return }
        guard let file = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? file.close() }

        if offset == 0 || inode != fileID || size < offset {
            inode = fileID
            offset = size > 4_194_304 ? size - 4_194_304 : 0
            remaining = Data()
            skippingPartialLine = offset > 0
            state = SessionState()
            searchedModel = false
        }

        do {
            try file.seek(toOffset: offset)
            let count = min(Int(size - offset), 4_194_304)
            guard count > 0, let data = try file.read(upToCount: count) else { return }
            offset += UInt64(data.count)
            observedSize = size
            state.activity = timestamp
            remaining.append(data)
            var start = remaining.startIndex
            while let newline = remaining[start...].firstIndex(of: 10) {
                let line = remaining[start..<newline]
                if !skippingPartialLine && (line.range(of: eventMarker) != nil || line.range(of: Data("\"turn_context\"".utf8)) != nil) {
                    consume(line, timestamp: timestamp)
                }
                skippingPartialLine = false
                start = remaining.index(after: newline)
            }
            remaining = Data(remaining[start...])
            if state.model == nil && !searchedModel {
                state.model = ModelLogReader.latest(in: url, agent: .codex)?.identity
                searchedModel = true
            }
            if remaining.count > 4_194_304 {
                remaining = Data()
                skippingPartialLine = true
            }
        } catch {}
    }

    private func consume(_ line: Data, timestamp: Double) {
        guard let record = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
        if let model = ModelLogReader.codex(record) { state.model = model.identity; return }
        guard record["type"] as? String == "event_msg",
              let payload = record["payload"] as? [String: Any],
              let kind = payload["type"] as? String else { return }

        switch kind {
        case "task_started":
            state.phase = .working
        case "task_complete":
            state.phase = .finished
        case "turn_aborted":
            state.phase = .interrupted
        case "error":
            if state.phase == .working, payload["codex_error_info"] != nil {
                state.phase = .failed
            }
        case "token_count":
            let info = payload["info"] as? [String: Any]
            let totals = info?["total_token_usage"] as? [String: Any]
            if let count = totals?["total_tokens"] as? Int {
                state.total = count
            }
            if let limits = payload["rate_limits"] as? [String: Any],
               limits["limit_id"] as? String == "codex" || limits["limit_id"] is NSNull || limits["limit_id"] == nil {
                let quotas: [Quota] = ["primary", "secondary"].compactMap { key in
                    guard let bucket = limits[key] as? [String: Any],
                          let percent = bucket["used_percent"] as? Double,
                          let minutes = bucket["window_minutes"] as? Int,
                          let reset = bucket["resets_at"] as? Double else { return nil }
                    return Quota(minutes: minutes, used: percent, resets: reset, observedAt: UsageMonitor.parseTimestamp(record["timestamp"] as? String) ?? timestamp)
                }
                if !quotas.isEmpty {
                    var windows = Dictionary(uniqueKeysWithValues: state.allowance.map { ($0.minutes, $0) })
                    for quota in quotas { windows[quota.minutes] = quota }
                    state.allowance = windows.values.sorted { $0.minutes < $1.minutes }
                    state.allowanceTime = UsageMonitor.parseTimestamp(record["timestamp"] as? String) ?? timestamp
                }
            }
        default:
            break
        }
    }
}

struct UsageSnapshot {
    var session: SessionState?
    var quotas: [Quota] = []

    var headline: String {
        guard let session else { return "等待 Codex" }
        if session.isWorking { return "正在工作" }
        switch session.phase {
        case .finished:
            return "已完成"
        case .interrupted:
            return "已停止"
        case .failed:
            return "运行出错"
        default:
            return "待命"
        }
    }

    var compactRemaining: String {
        let windows = Dictionary(quotas.map { ($0.minutes, $0) }, uniquingKeysWith: { $1 })
        let minutes = Set([300, 10080] + quotas.map(\.minutes)).sorted()
        return "剩余 " + minutes.map { window in
            guard let quota = windows[window] else { return window == 300 ? "5h—" : "7d—" }
            return "\(quota.shortWindow)\(quota.remainingText())"
        }.joined(separator: " / ")
    }
}

final class UsageMonitor {
    private let directory: URL
    private var rollouts: [URL: Rollout] = [:]
    private static let timestampFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plainTimestampFormatter = ISO8601DateFormatter()

    init(directory: URL) {
        self.directory = directory
    }

    static func parseTimestamp(_ value: String?) -> Double? {
        guard let value else { return nil }
        if let date = timestampFormatter.date(from: value) { return date.timeIntervalSince1970 }
        return plainTimestampFormatter.date(from: value)?.timeIntervalSince1970
    }

    func refresh() -> UsageSnapshot {
        guard let sessionsPath = canonicalPath(directory.appendingPathComponent("sessions").path) else {
            return UsageSnapshot()
        }
        let paths = Set((indexedPaths() + recentPaths()).compactMap { url -> URL? in
            guard url.pathExtension == "jsonl", let path = canonicalPath(url.path),
                  path.hasPrefix(sessionsPath + "/") else { return nil }
            return URL(fileURLWithPath: path)
        })
        rollouts = rollouts.filter { paths.contains($0.key) }
        for url in paths {
            guard let info = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let length = (info[.size] as? NSNumber)?.uint64Value,
                  let timestamp = (info[.modificationDate] as? Date)?.timeIntervalSince1970 else { continue }
            let rollout = rollouts[url] ?? Rollout()
            rollout.update(url, size: length, fileID: (info[.systemFileNumber] as? NSNumber)?.uint64Value,
                           timestamp: timestamp)
            rollouts[url] = rollout
        }

        let ordered = rollouts.values.map(\.state).sorted { $0.activity > $1.activity }
        let session = ordered.first(where: \.isWorking) ?? ordered.first
        var windows: [Int: Quota] = [:]
        for quota in ordered.flatMap(\.allowance) {
            if windows[quota.minutes] == nil || quota.observedAt > windows[quota.minutes]!.observedAt {
                windows[quota.minutes] = quota
            }
        }
        return UsageSnapshot(session: session, quotas: windows.values.sorted { $0.minutes < $1.minutes })
    }

    private func canonicalPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private func indexedPaths() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let databases = files.compactMap { name -> (Int, String)? in
            guard name.hasPrefix("state_"), name.hasSuffix(".sqlite"),
                  let version = Int(name.dropFirst(6).dropLast(7)) else { return nil }
            return (version, name)
        }
        guard let name = databases.max(by: { $0.0 < $1.0 })?.1 else { return [] }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(directory.appendingPathComponent(name).path, &db, SQLITE_OPEN_READONLY, nil)
              == SQLITE_OK else { return [] }
        let sql = """
            SELECT rollout_path FROM
                (SELECT rollout_path, archived, source FROM threads ORDER BY updated_at DESC LIMIT 32)
            WHERE archived = 0 AND source NOT LIKE '%subagent%'
            LIMIT 8
            """
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return [] }
        var paths: [URL] = []
        while sqlite3_step(query) == SQLITE_ROW, let path = sqlite3_column_text(query, 0) {
            paths.append(URL(fileURLWithPath: String(cString: path)))
        }
        return paths
    }

    private func recentPaths() -> [URL] {
        let calendar = Calendar.current
        let root = directory.appendingPathComponent("sessions")
        let now = Date()
        let urls = (0...1).flatMap { ago -> [URL] in
            guard let date = calendar.date(byAdding: .day, value: -ago, to: now) else { return [] }
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let relative = String(format: "%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            return (try? FileManager.default.contentsOfDirectory(
                at: root.appendingPathComponent(relative), includingPropertiesForKeys: [.contentModificationDateKey]
            )) ?? []
        }
        return urls.filter { $0.pathExtension == "jsonl" }.map { url in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            return (url, values?.contentModificationDate ?? .distantPast)
        }.sorted { $0.1 > $1.1 }.prefix(4).map(\.0)
    }
}
