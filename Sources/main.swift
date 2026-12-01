import AppKit


switch CommandLine.arguments.dropFirst().first {
case "--install-hooks", "--remove-hooks":
    let remove = CommandLine.arguments[1] == "--remove-hooks"
    var failed = false
    for agent in Agent.allCases {
        do { _ = try HookInstaller().update(agent, remove: remove); print("\(agent.name): OK") }
        catch { fputs(error.localizedDescription + "\n", stderr); failed = true }
    }
    if failed { exit(1) }
case "--enable-login", "--disable-login":
    do { try LoginStartup.setEnabled(CommandLine.arguments[1] == "--enable-login"); print(LoginStartup.description) }
    catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
case "--login-status":
    print(LoginStartup.description)
case "--permission-hook":
    runAgentHook(.codex)
case "--claude-hook":
    runAgentHook(.claude)
case "--demo-both":
    guard let reply = sendCompanionCommand("demo") else { exit(1) }
    print(reply)
case "--preview-work":
    guard let reply = sendCompanionCommand("preview") else { exit(1) }
    print(reply)
case "--bridge-status":
    guard let status = sendCompanionCommand("status") else { exit(1) }
    print(status)
case "--cowork-status":
    if let status = ClaudeDesktopMonitor().refresh() {
        print(status.phase.rawValue)
    } else {
        print("idle")
    }
case "--model-status":
    let model = UsageMonitor(directory: codexDirectory()).refresh().session?.model
    print("GPT: \(model?.fullName ?? "模型未知")")
    print("Claude: \(ClaudeModelMonitor().refresh()?.identity.fullName ?? "模型未知")")
case "--render-preview":
    guard CommandLine.arguments.count >= 3 else { exit(64) }
    _ = NSApplication.shared
    let snapshot = UsageMonitor(directory: codexDirectory()).refresh()
    let claudeModel = ClaudeModelMonitor().refresh()?.identity
    let demo = CommandLine.arguments.contains("--long-model-demo")
    let elapsed = CommandLine.arguments.firstIndex(of: "--elapsed").flatMap { index -> Double? in
        guard index + 1 < CommandLine.arguments.count else { return nil }
        return Double(CommandLine.arguments[index + 1])
    } ?? 0
    let cards = Agent.allCases.map { agent -> AgentCard in
        let card = AgentCard(agent: agent)
        let today = DailyUsageMonitor(agent: agent).refresh()
        let model = demo ? ModelIdentity(id: "custom-research-agent-ultra-long-context-special-model-preview")
            : (agent == .codex ? snapshot.session?.model : claudeModel)
        card.render(phase: .working, caption: "工作中",
                    detail: demo ? (agent == .codex ? "剩余 5h85% / 7d23%" : "余量未知") : (agent == .codex ? snapshot.compactRemaining : "余量未知"),
                    today: demo ? "今日 12.34M" : today.compact, model: model, now: 0)
        card.animate(at: elapsed, allowMotion: true)
        print("\(agent.name): label=\(card.modelLabel) overflow=\(card.modelOverflows)")
        return card
    }
    let preview = NSImage(size: NSSize(width: 448, height: 35))
    preview.lockFocus()
    NSColor.black.setFill()
    NSRect(x: 0, y: 0, width: 448, height: 35).fill()
    for (index, card) in cards.enumerated() {
        card.item.image?.draw(in: NSRect(x: 6 + CGFloat(index) * 224, y: 4, width: 214, height: 27))
    }
    preview.unlockFocus()
    guard let tiff = preview.tiffRepresentation,
          let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { exit(1) }
    do { try png.write(to: URL(fileURLWithPath: CommandLine.arguments[2])) }
    catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
case "--daily-usage":
    for agent in Agent.allCases {
        let today = DailyUsageMonitor(agent: agent).refresh()
        print("\(agent.name) \(today.compact) \(today.tokens.map(String.init) ?? "unknown") token")
    }
case "--snapshot":
    let snapshot = UsageMonitor(directory: codexDirectory()).refresh()
    print(snapshot.headline)
    print(snapshot.compactRemaining)
default:
    let app = NSApplication.shared
    let delegate = TouchBarApp()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    app.run()
}
