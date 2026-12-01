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
case "--snapshot":
    let snapshot = UsageMonitor(directory: codexDirectory()).refresh()
    print(snapshot.headline)
    print(snapshot.session?.total.map { "\($0) token" } ?? "Token —")
    for quota in snapshot.quotas {
        print("\(quota.label) \(quota.used)%")
    }
default:
    let app = NSApplication.shared
    let delegate = TouchBarApp()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    app.run()
}
