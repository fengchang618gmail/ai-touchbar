import Foundation

struct ClaudeUsage {
    let tokens: Int
    let partial: Bool
    var compact: String {
        let number = tokens >= 1_000_000 ? String(format: "%.2fM", Double(tokens) / 1_000_000)
            : tokens >= 1000 ? String(format: "%.1fk", Double(tokens) / 1000) : String(tokens)
        return "\(number) token\(partial ? "（片段）" : "")"
    }
}

/// Local Claude Code transcripts only. No credentials, account endpoints, or conversation text retained.
final class ClaudeUsageMonitor {
    private let projects: URL
    private var lastScan = Date.distantPast
    private var candidate: URL?
    private var signature: String?
    private var cached: ClaudeUsage?
    private var activePath: String?
    private var inode: UInt64?
    private var offset: UInt64 = 0
    private var remaining = Data()
    private var messages: [String: Int] = [:]
    private var partial = false

    init(directory: URL? = nil) {
        let config = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        let base = directory ?? config.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        projects = base.appendingPathComponent("projects")
    }

    func refresh() -> ClaudeUsage? {
        let fm = FileManager.default
        if Date().timeIntervalSince(lastScan) >= 30 {
            lastScan = Date()
            let directories = (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            let files = directories.flatMap {
                (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            }.filter { $0.pathExtension == "jsonl" }
            candidate = files.max {
                ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
                    < ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            }
        }
        guard let url = candidate,
              let info = try? fm.attributesOfItem(atPath: url.path),
              let size = (info[.size] as? NSNumber)?.uint64Value,
              let modified = info[.modificationDate] as? Date else { cached = nil; signature = nil; return nil }
        let next = "\(url.path):\(size):\(modified.timeIntervalSince1970)"
        if next == signature { return cached }
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        let limit: UInt64 = 8_388_608
        let fileID = (info[.systemFileNumber] as? NSNumber)?.uint64Value
        let reset = activePath != url.path || inode != fileID || size < offset
            || (size == offset && next != signature) || size - min(size, offset) > limit
        do {
            var skipFirst = false
            if reset {
                messages.removeAll()
                remaining.removeAll()
                offset = size > limit ? size - limit : 0
                partial = offset > 0
                skipFirst = partial
                activePath = url.path
                inode = fileID
            }
            try file.seek(toOffset: offset)
            let data = try file.read(upToCount: Int(min(size - offset, limit))) ?? Data()
            offset += UInt64(data.count)
            remaining.append(data)
            var start = remaining.startIndex
            while let newline = remaining[start...].firstIndex(of: 10) {
                let line = remaining[start..<newline]
                if !skipFirst,
                   let item = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                   item["type"] as? String == "assistant",
                   let message = item["message"] as? [String: Any],
                   let id = message["id"] as? String,
                   let usage = message["usage"] as? [String: Any] {
                    let value = ["input_tokens", "output_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
                        .compactMap { usage[$0] as? Int }.filter { $0 >= 0 }.reduce(0, +)
                    messages[id] = value
                }
                skipFirst = false
                start = remaining.index(after: newline)
            }
            remaining = Data(remaining[start...])
            if remaining.count > Int(limit) { remaining.removeAll(); partial = true }

            cached = messages.isEmpty ? nil : ClaudeUsage(tokens: messages.values.reduce(0, +), partial: partial)
            signature = next
            return cached
        } catch { return nil }
    }
}
