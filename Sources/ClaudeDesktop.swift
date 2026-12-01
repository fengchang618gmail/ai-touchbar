import Foundation

struct ClaudeDesktopStatus {
    let phase: CardPhase
    let activity: TimeInterval

    var isWorking: Bool {
        phase == .working && Date().timeIntervalSince1970 - activity < 1_200
    }
}

final class ClaudeDesktopMonitor {
    private struct FileState {
        let modified: Date
        let size: UInt64
        let status: ClaudeDesktopStatus?
    }

    private let locations: [URL]
    private var lastScan: TimeInterval = 0
    private var journals: [URL] = []
    private var cached: [URL: FileState] = [:]
    private let manager = FileManager.default

    init(locations: [URL]? = nil) {
        let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        self.locations = locations ?? ["Claude-3p", "Claude"].map {
            support.appendingPathComponent($0).appendingPathComponent("local-agent-mode-sessions")
        }
    }

    func refresh() -> ClaudeDesktopStatus? {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastScan >= 9 || lastScan == 0 {
            lastScan = now
            journals = locations.flatMap { root in
                directories(in: root).filter(\.isSessionFolder).flatMap { profile in
                    directories(in: profile).filter(\.isSessionFolder).flatMap { workspace in
                        directories(in: workspace).filter(\.isSessionFolder).map { $0.appendingPathComponent("audit.jsonl") }
                    }
                }
            }
            let present = Set(journals)
            cached = cached.filter { present.contains($0.key) }
        }

        for journal in journals {
            guard let attrs = try? manager.attributesOfItem(atPath: journal.path),
                  let date = attrs[.modificationDate] as? Date,
                  let size = (attrs[.size] as? NSNumber)?.uint64Value, size > 0 else {
                cached.removeValue(forKey: journal)
                continue
            }
            // Old Cowork sessions are retained on disk after they are closed.
            guard date.timeIntervalSinceNow > -3_600 else {
                cached.removeValue(forKey: journal)
                continue
            }
            if let state = cached[journal], state.modified == date, state.size == size { continue }
            let state = readStatus(journal, size: size, modified: date)
            cached[journal] = FileState(modified: date, size: size, status: state)
        }
        let recent = cached.values.compactMap(\.status).sorted { $0.activity > $1.activity }
        return recent.first(where: \.isWorking) ?? recent.first(where: { $0.phase != .working })
    }

    private func directories(in folder: URL) -> [URL] {
        let urls = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                     options: [.skipsHiddenFiles])) ?? []
        return urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    private func readStatus(_ journal: URL, size: UInt64, modified: Date) -> ClaudeDesktopStatus? {
        guard let file = try? FileHandle(forReadingFrom: journal) else { return nil }
        defer { try? file.close() }
        let start = size > 524_288 ? size - 524_288 : 0
        guard (try? file.seek(toOffset: start)) != nil,
              let data = try? file.read(upToCount: Int(size - start)) else { return nil }
        let lines = data.split(separator: 10)
        var phase: CardPhase?
        for (index, line) in lines.enumerated() where index > 0 || start == 0 {
            let containsSignal = line.range(of: Data("\"system\"".utf8)) != nil ||
                line.range(of: Data("\"result\"".utf8)) != nil ||
                line.range(of: Data("\"command_lifecycle\"".utf8)) != nil
            guard containsSignal,
                  let record = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let type = record["type"] as? String else { continue }

            // Only lifecycle fields are kept. Message content and tool arguments are discarded.
            switch type {
            case "system":
                guard let subtype = record["subtype"] as? String else { continue }
                if subtype == "status" {
                    switch record["status"] as? String {
                    case "requesting", "compacting", "running":
                        phase = .working
                    case "interrupted":
                        phase = .failed
                    default:
                        break
                    }
                } else if subtype == "task_started" {
                    phase = .working
                }
            case "command_lifecycle":
                switch record["state"] as? String {
                case "started":
                    phase = .working
                case "completed":
                    if phase != .failed { phase = .done }
                case "cancelled", "interrupted":
                    phase = .failed
                default:
                    break
                }
            case "result":
                phase = (record["is_error"] as? Bool) == true ? .failed : .done
            default:
                break
            }
        }
        return phase.map { ClaudeDesktopStatus(phase: $0, activity: modified.timeIntervalSince1970) }
    }
}

private extension URL {
    var isSessionFolder: Bool {
        let name = lastPathComponent
        return (name.count == 8 || name.count == 36) && name.allSatisfy { $0.isHexDigit || $0 == "-" }
    }
}
