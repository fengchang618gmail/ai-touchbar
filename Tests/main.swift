import Foundation

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("touchbar-tests-\(UUID())")
try fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: root) }
var checks = 0
func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) {
    guard (try! condition()) else { fatalError("FAIL: \(message)") }
    checks += 1
    print("PASS: \(message)")
}
let binary = root.appendingPathComponent("O'Brien's Mac/Codex Touch Bar.app/Contents/MacOS/CodexTouchBar").path
let installer = HookInstaller(home: root, binary: binary, environment: [:])
let configDir = root.appendingPathComponent(".claude")
try fm.createDirectory(at: configDir, withIntermediateDirectories: true)
let settings = configDir.appendingPathComponent("settings.json")
let thirdParty: [String: Any] = ["type":"command", "command":"echo keep-me"]
let oldOwn: [String: Any] = ["type":"command", "command":"'/Users/old/Applications/Codex Touch Bar.app/Contents/MacOS/CodexTouchBar' --claude-hook"]
let original: [String: Any] = ["theme":"dark", "hooks":["PermissionRequest":[["matcher":"Bash", "hooks":[thirdParty, oldOwn]]]]]
try JSONSerialization.data(withJSONObject: original).write(to: settings)
expect(try installer.update(.claude), "install updates legacy mixed hook group")
func read(_ url: URL) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
}
let installed = try read(settings)
let groups = (installed["hooks"] as! [String: Any])["PermissionRequest"] as! [[String: Any]]
expect(installed["theme"] as? String == "dark", "unrelated user settings preserved")
expect(groups.count == 2 && (groups[0]["hooks"] as! [[String: Any]]).count == 1, "third-party handler preserved, old handler replaced")
expect(try !installer.update(.claude), "repeat install is idempotent")
expect(try installer.update(.claude, remove: true), "uninstall removes managed hooks")
let removed = try read(settings)
let remaining = (removed["hooks"] as! [String: Any])["PermissionRequest"] as! [[String: Any]]
expect(remaining.count == 1 && remaining[0]["matcher"] as? String == "Bash", "uninstall keeps unrelated matcher")
expect(try !installer.update(.claude, remove: true), "repeat uninstall is idempotent")
let malformed = Data("{broken json".utf8)
try malformed.write(to: settings)
do { _ = try installer.update(.claude); fatalError("invalid JSON accepted") } catch { checks += 1 }
expect(try Data(contentsOf: settings) == malformed, "malformed JSON is never overwritten")
try fm.removeItem(at: settings)
let target = root.appendingPathComponent("outside.json")
try Data("{}".utf8).write(to: target)
try fm.createSymbolicLink(at: settings, withDestinationURL: target)
do { _ = try installer.update(.claude); fatalError("symlink accepted") } catch { checks += 1 }
expect(try String(contentsOf: target, encoding: .utf8) == "{}", "symlink target untouched")
// Shell quoting must round-trip spaces and apostrophes without evaluation.
let shell = Process(); shell.executableURL = URL(fileURLWithPath: "/bin/sh")
shell.arguments = ["-c", "printf '%s' " + HookInstaller.quote(binary)]
let pipe = Pipe(); shell.standardOutput = pipe
try shell.run(); shell.waitUntilExit()
expect(String(data:pipe.fileHandleForReading.readDataToEndOfFile(),encoding:.utf8) == binary, "shell quoting round-trips apostrophes")
expect(try installer.update(.codex), "Codex hooks installed into clean profile")
let codex = try read(root.appendingPathComponent(".codex/hooks.json"))
expect((codex["hooks"] as! [String:Any])["PermissionRequest"] != nil, "Codex PermissionRequest registered")
let custom = root.appendingPathComponent("custom-codex")
expect(try HookInstaller(home: root,binary:binary,environment:["CODEX_HOME":custom.path]).update(.codex), "custom CODEX_HOME supported")
expect(fm.fileExists(atPath:custom.appendingPathComponent("hooks.json").path), "custom config written to requested location")
// Exercise incremental real event parser, rotation, missing logs, and quota expiry.
let day = DateFormatter();day.dateFormat = "yyyy/MM/dd"
let sessions = root.appendingPathComponent(".codex/sessions/" + day.string(from: Date()))
try fm.createDirectory(at:sessions,withIntermediateDirectories:true)
let rollout = sessions.appendingPathComponent("fixture.jsonl")
func record(_ payload: [String:Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject:["type":"event_msg","timestamp":ISO8601DateFormatter().string(from:Date()),"payload":payload]) + Data([10])
}
let monitor = UsageMonitor(directory:root.appendingPathComponent(".codex"))
expect(monitor.refresh().session == nil, "empty install has no fabricated token data")
let quota: [String:Any] = ["used_percent":42.0,"window_minutes":300,"resets_at":Date().timeIntervalSince1970 + 3600]
var events = try record(["type":"task_started"])
events += try record(["type":"token_count","info":["total_token_usage":["total_tokens":123456]],"rate_limits":["primary":quota]])
try events.write(to:rollout)
let snapshot = monitor.refresh()
expect(snapshot.session?.isWorking == true && snapshot.session?.total == 123456, "working session and token totals parsed")
expect(snapshot.quotas.first?.used == 42, "reported quota parsed")
let handle = try FileHandle(forWritingTo:rollout);try handle.seekToEnd();try handle.write(contentsOf:record(["type":"task_complete"]));try handle.close()
expect(monitor.refresh().session?.phase == .finished, "incremental task completion parsed")
try record(["type":"task_started"]).write(to:rollout)
expect(monitor.refresh().session?.isWorking == true, "truncated log resets parser")
let outside = root.appendingPathComponent("external.jsonl")
try events.write(to:outside)
try fm.removeItem(at:rollout);try fm.createSymbolicLink(at:rollout,withDestinationURL:outside)
expect(monitor.refresh().session == nil, "session symlink outside log root rejected")
let demo = ApprovalRequest.demo(for:.codex)!
expect(demo.isDemo && demo.response == nil, "demo never approves on creation")
demo.resolve(.deny);demo.resolve(.allow)
expect(demo.response == .deny, "first explicit decision wins")
expect(ApprovalRequest(event:["hook_event_name":"PermissionRequest"],agent:.codex) == nil, "malformed approval ignored")
let transcripts = root.appendingPathComponent("transcripts/projects/example")
try fm.createDirectory(at: transcripts, withIntermediateDirectories: true)
let transcript = transcripts.appendingPathComponent("session.jsonl")
func assistant(_ id: String, _ output: Int) throws -> Data {
    try JSONSerialization.data(withJSONObject:["type":"assistant", "message":["id":id,
        "usage":["input_tokens":10, "output_tokens":output, "cache_read_input_tokens":5]]]) + Data([10])
}
try (assistant("a", 1) + assistant("a", 3) + assistant("b", 2)).write(to: transcript)
let claudeMonitor = ClaudeUsageMonitor(directory: root.appendingPathComponent("transcripts"))
expect(claudeMonitor.refresh()?.tokens == 35, "Claude usage deduplicates streaming message updates and includes cache")
expect(claudeMonitor.refresh()?.partial == false, "full transcript accurately labelled")
let claudeHandle = try FileHandle(forWritingTo: transcript)
try claudeHandle.seekToEnd()
let extra = try assistant("c", 4)
try claudeHandle.write(contentsOf: extra.prefix(extra.count - 2))
expect(claudeMonitor.refresh()?.tokens == 35, "incomplete streaming line is deferred")
try claudeHandle.write(contentsOf: extra.suffix(2))
try claudeHandle.close()
expect(claudeMonitor.refresh()?.tokens == 54, "incremental Claude line completes without double counting")
try Data("{broken\n".utf8).write(to: transcript)
expect(claudeMonitor.refresh() == nil, "Claude malformed transcript has no fabricated count")
let future = Date().timeIntervalSince1970 + 3600
expect(snapshot.compactRemaining == "剩余 5h 58%", "reported 42 percent used is displayed as 58 percent remaining")
expect(UsageSnapshot(quotas: [Quota(minutes: 300, used: 61, resets: future), Quota(minutes: 10080, used: 58, resets: future)]).compactRemaining == "剩余 5h 39% / 7d 42%", "both quota windows show remaining percentages without used token count")
expect(Quota(minutes: 300, used: 0, resets: future).remainingPercent == 100, "unused quota has 100 percent remaining")
expect(Quota(minutes: 300, used: 100, resets: future).remainingPercent == 0, "exhausted quota has zero remaining")
expect(Quota(minutes: 300, used: 110, resets: future).remainingPercent == 0, "over-limit quota never has negative remaining")
expect(Quota(minutes: 300, used: -10, resets: future).remainingPercent == 100, "negative source value never exceeds 100 remaining")
expect(Quota(minutes: 300, used: .nan, resets: future).remainingPercent == nil, "invalid quota does not fabricate a remaining value")
expect(UsageSnapshot().compactRemaining == "余量暂无数据", "missing quotas do not fall back to used token count")
expect(UsageSnapshot(quotas: [Quota(minutes: 300, used: 20, resets: 0)]).compactRemaining == "余量暂无数据", "expired quota does not show stale remaining percentage")
print("\(checks) checks passed")
