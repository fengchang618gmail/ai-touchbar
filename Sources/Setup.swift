import AppKit
import ServiceManagement

/// Only our own hook handlers are changed; unrelated settings and handlers survive updates.
struct HookInstaller {
    let home: URL
    let binary: String
    let environment: [String: String]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         binary: String = Bundle.main.executablePath ?? "",
         environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.home = home
        self.binary = binary
        self.environment = environment
    }

    private func location(_ agent: Agent) -> URL {
        let variable = agent == .codex ? "CODEX_HOME" : "CLAUDE_CONFIG_DIR"
        let directory = environment[variable].flatMap { $0.isEmpty ? nil : $0 }
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(agent == .codex ? ".codex" : ".claude")
        return directory.appendingPathComponent(agent == .codex ? "hooks.json" : "settings.json")
    }

    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func owns(_ handler: [String: Any]) -> Bool {
        guard let command = handler["command"] as? String else { return false }
        return ["/ai-touchbar.app/Contents/MacOS/CodexTouchBar",
                "/Codex Touch Bar.app/Contents/MacOS/CodexTouchBar"].contains(where: command.contains)
            && (command.hasSuffix(" --permission-hook") || command.hasSuffix(" --claude-hook")
                || command.hasSuffix(" '--permission-hook'") || command.hasSuffix(" '--claude-hook'"))
    }

    func update(_ agent: Agent, remove: Bool = false) throws -> Bool {
        let fm = FileManager.default
        let url = location(agent)
        let properties = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        if properties?.isSymbolicLink == true || (properties != nil && properties?.isRegularFile != true) {
            throw NSError(domain: "TouchBarSetup", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "请检查配置文件（不修改符号链接）：\(url.path)"])
        }
        let exists = fm.fileExists(atPath: url.path)
        if remove && !exists { return false }
        let original = exists ? try Data(contentsOf: url) : nil
        let object = try original.map { try JSONSerialization.jsonObject(with: $0) } ?? [:]
        guard var config = object as? [String: Any],
              config["hooks"] == nil || config["hooks"] is [String: Any] else {
            throw NSError(domain: "TouchBarSetup", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "配置格式不正确，已保留原文件：\(url.path)"])
        }
        var hooks = config["hooks"] as? [String: Any] ?? [:]
        let events = agent == .codex ? ["PermissionRequest"]
            : ["PermissionRequest", "SessionStart", "UserPromptSubmit", "Stop", "StopFailure", "SessionEnd"]
        for event in events {
            guard hooks[event] == nil || hooks[event] is [[String: Any]] else {
                throw NSError(domain: "TouchBarSetup", code: 3,
                              userInfo: [NSLocalizedDescriptionKey: "Hook 格式不正确，已保留原文件：\(url.path)"])
            }
            var groups = [[String: Any]]()
            for var group in hooks[event] as? [[String: Any]] ?? [] {
                guard let handlers = group["hooks"] as? [[String: Any]] else {
                    groups.append(group)
                    continue
                }
                let others = handlers.filter { !Self.owns($0) }
                // Preserve empty or unusual third-party groups exactly as found.
                if others.count == handlers.count { groups.append(group) }
                else if !others.isEmpty { group["hooks"] = others; groups.append(group) }
            }
            if !remove {
                var handler: [String: Any] = ["type": "command",
                    "command": Self.quote(binary) + (agent == .codex ? " --permission-hook" : " --claude-hook"),
                    "timeout": event == "PermissionRequest" ? 50 : 2]
                if agent == .codex { handler["statusMessage"] = "等待 Touch Bar 审批" }
                var group: [String: Any] = ["hooks": [handler]]
                if event == "PermissionRequest" { group["matcher"] = agent == .codex ? "*" : "" }
                groups.append(group)
            }
            if groups.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = groups }
        }
        config["hooks"] = hooks
        let data = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys]) + Data([10])
        if let original,
           let old = try JSONSerialization.jsonObject(with: original) as? NSDictionary,
           old == (config as NSDictionary) { return false }
        if remove && !exists { return false }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        if let original {
            let backup = home.appendingPathComponent("Library/Application Support/Codex Touch Bar/Backups")
            try fm.createDirectory(at: backup, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let copy = backup.appendingPathComponent("\(agent.rawValue)-\(UUID().uuidString).json")
            try original.write(to: copy, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
        }
        try data.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return true
    }

    func apply(remove: Bool = false) -> [String] {
        Agent.allCases.map { agent in
            do {
                _ = try update(agent, remove: remove)
                return "\(agent.name) Hooks：\(remove ? "已移除" : "已配置")"
            } catch { return "\(agent.name) Hooks：\(error.localizedDescription)" }
        }
    }
}

enum LoginStartup {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var description: String {
        switch status {
        case .enabled: return "登录时自动启动：已开启"
        case .requiresApproval: return "登录时自动启动：需在系统设置中允许"
        case .notRegistered: return "登录时自动启动：已关闭"
        default: return "登录时自动启动：暂不可用"
        }
    }
    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            if status != .enabled && status != .requiresApproval { try SMAppService.mainApp.register() }
        } else if status != .notRegistered { try SMAppService.mainApp.unregister() }
    }
}
