import Foundation

struct ModelIdentity: Equatable {
    let id: String
    let effort: String?

    init?(id: String, effort: String? = nil) {
        let clean = id.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 512,
              !["unknown", "default", "synthetic", "<synthetic>", "<unknown>"].contains(clean.lowercased()) else { return nil }
        self.id = clean
        let level = effort?.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.effort = level.flatMap { !$0.isEmpty && $0.count <= 24 ? $0 : nil }
    }

    var fullName: String { id + (effort.map { $0 == "unknown" ? " · 思考等级未知" : " · " + $0 } ?? "") }

    var variants: [String] {
        var base = id.replacingOccurrences(of: "^(?:openai|anthropic)/", with: "", options: [.regularExpression, .caseInsensitive])
        base = base.replacingOccurrences(of: "-(?:[0-9]{8}|[0-9]{4}-[0-9]{2}-[0-9]{2})$", with: "", options: .regularExpression)
        base = base.replacingOccurrences(of: "-latest$", with: "", options: [.regularExpression, .caseInsensitive])
        if base.lowercased().hasPrefix("claude-") {
            base = String(base.dropFirst(7))
            // Both claude-3-5-sonnet and claude-sonnet-4-5 keep their family and version.
            let parts = base.split(separator: "-").map(String.init)
            if let family = parts.firstIndex(where: { ["sonnet", "opus", "haiku"].contains($0.lowercased()) }) {
                let name = parts[family].capitalized
                let numbers = parts.filter { !$0.isEmpty && $0.allSatisfy { $0.isNumber || $0 == "." } }
                let rest = parts.enumerated().filter { $0.offset != family && !numbers.contains($0.element) }.map(\.element)
                base = name + (numbers.isEmpty ? "" : " " + numbers.joined(separator: "."))
                    + (rest.isEmpty ? "" : " " + rest.joined(separator: " "))
            } else { base = base.replacingOccurrences(of: "-", with: " ") }
        } else if base.lowercased().hasPrefix("gpt-") {
            base = "GPT-" + base.dropFirst(4).replacingOccurrences(of: "-", with: " ")
            for word in ["sol", "astra", "terra", "codex"] {
                base = base.replacingOccurrences(of: " " + word, with: " " + word.capitalized)
            }
        }
        let humanEffort = effort.map { $0 == "unknown" ? " 思考未知" : " " + $0.capitalized } ?? ""
        let shortEffort = effort.map {
            " " + (["minimal":"Min", "low":"L", "medium":"M", "high":"H", "xhigh":"XH", "max":"Max", "ultra":"U", "unknown":"?", "none":"Off"][$0] ?? $0)
        } ?? ""
        let short = base.replacingOccurrences(of: "GPT-", with: "GPT")
            .replacingOccurrences(of: " Sonnet", with: "Sonnet")
        let candidates = [base + humanEffort, short + shortEffort, short.replacingOccurrences(of: " ", with: "") + shortEffort]
        var seen = Set<String>()
        return candidates.filter { seen.insert($0).inserted }
    }

    func fitted(to width: Double, measure: (String) -> Double) -> String {
        variants.first(where: { measure($0) <= width }) ?? variants.min(by: { measure($0) < measure($1) }) ?? id
    }
}

enum ModelMarquee {
    static func offset(elapsed: TimeInterval, textWidth: Double, viewportWidth: Double) -> Double {
        let distance = max(0, textWidth - viewportWidth)
        guard distance > 0, elapsed.isFinite, textWidth.isFinite, viewportWidth.isFinite else { return 0 }
        let pause = 1.5
        let travel = distance / 12 // points per second, independent of timer cadence
        let cycle = 2 * (pause + travel)
        let time = max(0, elapsed).truncatingRemainder(dividingBy: cycle)
        if time < pause { return 0 }
        if time < pause + travel { return (time - pause) * 12 }
        if time < 2 * pause + travel { return distance }
        return max(0, distance - (time - 2 * pause - travel) * 12)
    }
}

struct ModelObservation {
    let identity: ModelIdentity
    let timestamp: TimeInterval
    let source: String
    var client: String? = nil
    var effortSource: String? = nil
}

enum ModelLogReader {
    static func codex(_ record: [String: Any]) -> ModelObservation? {
        guard record["type"] as? String == "turn_context", let payload = record["payload"] as? [String: Any],
              let name = payload["model"] as? String,
              let identity = ModelIdentity(id: name, effort: payload["effort"] as? String ?? payload["reasoning_effort"] as? String) else { return nil }
        return ModelObservation(identity: identity, timestamp: UsageMonitor.parseTimestamp(record["timestamp"] as? String) ?? 0, source: "Codex turn_context")
    }

    static func claude(_ record: [String: Any]) -> ModelObservation? {
        let type = record["type"] as? String
        let name: String?
        if type == "assistant", let message = record["message"] as? [String: Any] { name = message["model"] as? String }
        else if type == "system" { name = record["model"] as? String }
        else { return nil }
        let level = claudeEffort(record)
        guard let name, let identity = ModelIdentity(id: name, effort: level?.value ?? "unknown") else { return nil }
        return ModelObservation(identity: identity, timestamp: UsageMonitor.parseTimestamp(record["timestamp"] as? String) ?? 0,
                                source: type == "assistant" ? "Claude assistant.model" : "Claude session model",
                                client: claudeClient(record), effortSource: level?.source)
    }

    static func claudeEffort(_ record: [String: Any]) -> (value: String, source: String)? {
        let message = record["message"] as? [String: Any] ?? [:]
        let reasoning = message["reasoning"] as? [String: Any] ?? [:]
        let candidates: [(String, Any?)] = [
            ("perTurnEffort", record["perTurnEffort"]),
            ("message.reasoning_effort", message["reasoning_effort"]),
            ("message.reasoning.effort", reasoning["effort"]),
            ("message.effort", message["effort"]),
            ("reasoning_effort", record["reasoning_effort"]),
            ("effort", record["effort"])
        ]
        for (source, raw) in candidates {
            guard let value = raw as? String,
                  let normalized = ModelIdentity(id: "model", effort: value)?.effort else { continue }
            return (normalized, source)
        }
        return nil
    }

    static func claudeClient(_ record: [String: Any], url: URL? = nil) -> String {
        if url?.pathComponents.contains("local-agent-mode-sessions") == true { return "Claude Desktop · 本地 Agent" }
        let entry = (record["entrypoint"] as? String ?? "").lowercased()
        if entry.contains("cowork") { return "Claude Desktop · Cowork" }
        if entry.contains("desktop") { return "Claude Desktop · Code" }
        if entry.contains("vscode") || entry.contains("vs-code") { return "Claude Code · VS Code" }
        if entry == "cli" || entry.contains("terminal") || entry.contains("claude-cli") { return "Claude Code · 终端" }
        if entry.contains("sdk") { return "Claude Code SDK" }
        return "Claude Code · 入口未知"
    }

    /// Scan backwards in bounded chunks. Preserve lines crossing a chunk boundary.
    static func latest(in url: URL, agent: Agent) -> ModelObservation? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd() else { return nil }
        var offset = size
        var suffix = Data()
        var bytesRead: UInt64 = 0
        var fallback: ModelObservation?
        while offset > 0, bytesRead < 67_108_864 {
            let length = min(offset, 1_048_576)
            offset -= length
            guard (try? file.seek(toOffset: offset)) != nil,
                  let chunk = try? file.read(upToCount: Int(length)) else { break }
            bytesRead += UInt64(chunk.count)
            var data = chunk
            data.append(suffix)
            let lines = data.split(separator: 10, omittingEmptySubsequences: false)
            suffix = offset > 0 ? Data(lines.first ?? Data.SubSequence()) : Data()
            let complete = offset > 0 ? Array(lines.dropFirst()) : lines
            for line in complete.reversed() {
                let key = agent == .codex ? "\"turn_context\"" : "\"model"
                guard line.range(of: Data(key.utf8)) != nil,
                      let record = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
                if var model = agent == .codex ? codex(record) : claude(record) {
                    if agent == .claude { model.client = claudeClient(record, url: url) }
                    return model
                }
                // A billing model is only a fallback; never replace an explicit response model with it.
                if agent == .claude, fallback == nil, record["type"] as? String == "result",
                   let models = record["modelUsage"] as? [String: Any], models.count == 1,
                   let name = models.keys.first, let identity = ModelIdentity(id: name, effort: claudeEffort(record)?.value ?? "unknown") {
                    fallback = ModelObservation(identity: identity,
                        timestamp: UsageMonitor.parseTimestamp(record["timestamp"] as? String) ?? 0,
                        source: "Claude result model (fallback)", client: claudeClient(record, url: url), effortSource: claudeEffort(record)?.source)
                }
            }
            if suffix.count > 8_388_608 { break }
        }
        return fallback
    }
}

final class ClaudeModelMonitor {
    private let roots: [URL]
    private var candidates: [URL] = []
    private var scanned: Date?
    private var cache: [URL: (signature: String, model: ModelObservation?)] = [:]

    init(roots: [URL]? = nil) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let config = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
            .map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".claude")
        self.roots = roots ?? [config.appendingPathComponent("projects")] + ["Claude", "Claude-3p"].map {
            home.appendingPathComponent("Library/Application Support/\($0)/local-agent-mode-sessions")
        }
    }

    func refresh() -> ModelObservation? {
        let fm = FileManager.default
        let now = Date()
        if scanned == nil || now.timeIntervalSince(scanned!) >= 15 {
            scanned = now
            var files: [(URL, Date)] = []
            for root in roots {
                let canonical = root.resolvingSymlinksInPath()
                guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) else { continue }
                for case let url as URL in enumerator {
                    guard url.pathExtension == "jsonl",
                          let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                          info.isRegularFile == true, info.isSymbolicLink != true else { continue }
                    if root.lastPathComponent == "local-agent-mode-sessions" && url.lastPathComponent != "audit.jsonl" { continue }
                    let resolved = url.resolvingSymlinksInPath()
                    guard resolved.path.hasPrefix(canonical.path + "/") else { continue }
                    files.append((resolved, info.contentModificationDate ?? .distantPast))
                }
            }
            candidates = files.sorted { $0.1 > $1.1 }.prefix(8).map(\.0)
            cache = cache.filter { candidates.contains($0.key) }
        }
        for url in candidates {
            guard let info = try? fm.attributesOfItem(atPath: url.path) else { continue }
            let signature = "\(info[.size] ?? ""): \(info[.modificationDate] ?? ""): \(info[.systemFileNumber] ?? "")"
            if cache[url]?.signature != signature { cache[url] = (signature, ModelLogReader.latest(in: url, agent: .claude)) }
            if let model = cache[url]?.model { return model }
        }
        return nil
    }
}
