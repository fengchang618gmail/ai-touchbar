import Darwin
import Foundation

private let maximumMessage = 262_144

private func socketPath() -> String? {
    var directory = [CChar](repeating: 0, count: Int(PATH_MAX))
    let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &directory, directory.count)
    guard length > 0, length <= directory.count else { return nil }
    return String(cString: directory) + "codex-touchbar.sock"
}

private func withAddress<T>(_ path: String,
                            _ operation: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
    var address = sockaddr_un()
    let bytes = path.utf8CString
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    guard bytes.count <= capacity else { return nil }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    let length = socklen_t(address.sun_len)
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in
        bytes.withUnsafeBytes { buffer.copyMemory(from: $0) }
    }
    return withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            operation($0, length)
        }
    }
}

private func configure(_ fd: Int32) {
    var enabled: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    let size = socklen_t(MemoryLayout<timeval>.size)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, size)
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, size)
}

private func sendAll(_ data: Data, to fd: Int32) -> Bool {
    data.withUnsafeBytes { buffer in
        guard let base = buffer.baseAddress else { return false }
        var written = 0
        while written < buffer.count {
            let count = send(fd, base + written, buffer.count - written, 0)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            written += count
        }
        return true
    }
}

private func receiveLine(_ fd: Int32) -> Data? {
    var result = Data()
    var bytes = [UInt8](repeating: 0, count: 4096)
    let deadline = ProcessInfo.processInfo.systemUptime + 3
    while result.count < maximumMessage, ProcessInfo.processInfo.systemUptime < deadline {
        let count = recv(fd, &bytes, bytes.count, 0)
        if count < 0, errno == EINTR { continue }
        guard count > 0 else { return nil }
        let slice = bytes.prefix(count)
        if let end = slice.firstIndex(of: 10), result.count + end <= maximumMessage {
            result.append(contentsOf: slice.prefix(upTo: end))
            return result
        }
        result.append(contentsOf: slice)
    }
    return nil
}

enum ApprovalDecision: String {
    case allow, deny, deferToCodex
}

enum Agent: String, CaseIterable {
    case codex, claude

    var name: String { self == .codex ? "GPT" : "Claude" }
    var appName: String { self == .codex ? "ChatGPT" : "Claude" }
}

struct ClaudeActivity {
    let session: String
    let event: String

    static let events: Set<String> = ["SessionStart", "UserPromptSubmit", "Stop", "StopFailure", "SessionEnd"]

    init?(_ payload: [String: Any]) {
        guard let session = payload["session_id"] as? String, !session.isEmpty,
              let event = payload["hook_event_name"] as? String, Self.events.contains(event) else { return nil }
        self.session = session
        self.event = event
    }
}

final class ApprovalRequest {
    let id = UUID()
    let agent: Agent
    let tool: String
    let cwd: String
    let details: String
    let summary: String
    let isDemo: Bool
    let expiration: TimeInterval
    private let lock = NSLock()
    private var decision: ApprovalDecision?

    init?(event: [String: Any], agent: Agent, isDemo: Bool = false) {
        guard event["hook_event_name"] as? String == "PermissionRequest",
              let tool = event["tool_name"] as? String, !tool.isEmpty,
              let input = event["tool_input"], !(input is NSNull),
              let pretty = try? JSONSerialization.data(withJSONObject: input, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]),
              let details = String(data: pretty, encoding: .utf8) else { return nil }
        self.tool = tool
        self.agent = agent
        self.cwd = event["cwd"] as? String ?? "未知"
        self.details = details
        let fields = input as? [String: Any]
        let target = ["command", "file_path", "path", "url", "description"]
            .compactMap { fields?[$0] as? String }.first(where: { !$0.isEmpty })
        summary = (target ?? tool).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        self.isDemo = isDemo
        expiration = ProcessInfo.processInfo.systemUptime + (isDemo ? 180 : 43)
    }

    var remaining: Int {
        max(0, Int(ceil(expiration - ProcessInfo.processInfo.systemUptime)))
    }

    func resolve(_ value: ApprovalDecision) {
        lock.lock()
        defer { lock.unlock() }
        if decision == nil, remaining > 0 { decision = value }
    }

    var response: ApprovalDecision? {
        lock.lock()
        defer { lock.unlock() }
        return decision
    }

    static func demo(for agent: Agent) -> ApprovalRequest? {
        let event: [String: Any] = [
            "hook_event_name": "PermissionRequest",
            "tool_name": "Bash",
            "cwd": "/tmp",
            "tool_input": ["command": "printf '%s\\n' '\(agent.name) Touch Bar OK'", "description": "模拟审批，不会执行命令"]
        ]
        return ApprovalRequest(event: event, agent: agent, isDemo: true)
    }
}

final class ApprovalServer {
    private var listener: Int32 = -1
    private var lockFile: Int32 = -1
    private var boundPath: String?

    func start(onRequest: @escaping (ApprovalRequest) -> Void, onEnd: @escaping (UUID) -> Void,
               onActivity: @escaping (ClaudeActivity) -> Void, onDemo: @escaping (Bool) -> Void,
               diagnostics: @escaping () -> String) -> Bool {
        guard let path = socketPath() else { return false }
        let lockFD = open(path + ".lock", O_CREAT | O_RDONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lockFD >= 0 else { return false }
        guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            close(lockFD)
            return false
        }
        lockFile = lockFD
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        listener = fd
        unlink(path)
        guard withAddress(path, { bind(fd, $0, $1) }) == 0 else { return false }
        boundPath = path
        guard chmod(path, 0o600) == 0, listen(fd, 8) == 0 else { return false }

        let clients = DispatchSemaphore(value: 8)
        DispatchQueue.global(qos: .utility).async {
            while true {
                let client = accept(fd, nil, nil)
                if client < 0, errno == EINTR { continue }
                guard client >= 0 else { break }
                guard clients.wait(timeout: .now()) == .success else {
                    close(client)
                    continue
                }
                DispatchQueue.global(qos: .utility).async {
                    Self.handle(client, onRequest: onRequest, onEnd: onEnd, onActivity: onActivity,
                                onDemo: onDemo, diagnostics: diagnostics)
                    clients.signal()
                }
            }
        }
        return true
    }

    private static func handle(_ fd: Int32, onRequest: @escaping (ApprovalRequest) -> Void,
                               onEnd: @escaping (UUID) -> Void,
                               onActivity: @escaping (ClaudeActivity) -> Void,
                               onDemo: @escaping (Bool) -> Void, diagnostics: @escaping () -> String) {
        defer { close(fd) }
        var uid = uid_t()
        var gid = gid_t()
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { return }
        configure(fd)
        guard let data = receiveLine(fd),
              let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        switch event["_touchbar_command"] as? String {
        case "demo", "preview":
            let preview = (event["_touchbar_command"] as? String) == "preview"
            DispatchQueue.main.async { onDemo(preview) }
            _ = sendAll(Data("started\n".utf8), to: fd)
            return
        case "status":
            let status = DispatchQueue.main.sync { diagnostics() }
            _ = sendAll(Data((status + "\n").utf8), to: fd)
            return
        case nil:
            break
        default:
            return
        }
        let agent = (event["_touchbar_agent"] as? String).flatMap(Agent.init(rawValue:)) ?? .codex
        if agent == .claude, let activity = ClaudeActivity(event) {
            DispatchQueue.main.async { onActivity(activity) }
            _ = sendAll(Data("received\n".utf8), to: fd)
            return
        }
        guard let request = ApprovalRequest(event: event, agent: agent) else { return }
        DispatchQueue.main.async { onRequest(request) }
        defer { DispatchQueue.main.async { onEnd(request.id) } }
        while request.remaining > 0 {
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let activity = poll(&descriptor, 1, 150)
            if activity > 0 || (activity < 0 && errno != EINTR) { return }
            if let response = request.response {
                _ = sendAll(Data((response.rawValue + "\n").utf8), to: fd)
                return
            }
        }
    }

    deinit {
        if listener >= 0 {
            shutdown(listener, SHUT_RDWR)
            close(listener)
        }
        if let boundPath { unlink(boundPath) }
        if lockFile >= 0 { close(lockFile) }
    }
}

private func exchange(_ message: [String: Any], timeout: Int32) -> String? {
    guard var bytes = try? JSONSerialization.data(withJSONObject: message),
          bytes.count <= maximumMessage, let path = socketPath() else { return nil }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    configure(fd)
    guard withAddress(path, { connect(fd, $0, $1) }) == 0 else { return nil }
    var uid = uid_t()
    var gid = gid_t()
    guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { return nil }
    bytes.append(10)
    guard sendAll(bytes, to: fd) else { return nil }
    var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    guard poll(&descriptor, 1, timeout) > 0, let line = receiveLine(fd) else { return nil }
    return String(data: line, encoding: .utf8)
}

func runAgentHook(_ agent: Agent) {
    var input = Data()
    while let data = try? FileHandle.standardInput.read(upToCount: 8192), !data.isEmpty {
        input.append(data)
        if input.count > maximumMessage { return }
    }
    guard let event = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
          let kind = event["hook_event_name"] as? String else { return }
    if agent == .claude, let activity = ClaudeActivity(event) {
        _ = exchange(["_touchbar_agent": agent.rawValue, "hook_event_name": activity.event,
                      "session_id": activity.session], timeout: 500)
        return
    }
    guard kind == "PermissionRequest", let tool = event["tool_name"], let arguments = event["tool_input"] else { return }
    let request: [String: Any] = ["_touchbar_agent": agent.rawValue, "hook_event_name": kind,
                                 "tool_name": tool, "tool_input": arguments, "cwd": event["cwd"] ?? ""]
    guard let text = exchange(request, timeout: 46_000),
          let decision = ApprovalDecision(rawValue: text), decision != .deferToCodex else { return }
    var answer = ["behavior": decision.rawValue]
    if decision == .deny { answer["message"] = "User declined this request on the Touch Bar." }
    let output = ["hookSpecificOutput": [
        "hookEventName": "PermissionRequest",
        "decision": answer
    ]] as [String: Any]
    if let data = try? JSONSerialization.data(withJSONObject: output) {
        FileHandle.standardOutput.write(data + Data([10]))
    }
}

func sendCompanionCommand(_ command: String) -> String? {
    exchange(["_touchbar_command": command], timeout: 1500)
}
