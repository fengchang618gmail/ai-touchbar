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
let binary = root.appendingPathComponent("O'Brien's Mac/ai-touchbar.app/Contents/MacOS/CodexTouchBar").path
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
let migrated = groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.filter(HookInstaller.owns)
expect(migrated.count == 1 && migrated.first?["command"] as? String == HookInstaller.quote(binary) + " --claude-hook", "rename replaces old bundle path with exactly one new hook")
expect(!HookInstaller.owns(["command": "'/Applications/other.app/Contents/MacOS/CodexTouchBar' --claude-hook"]), "rename preserves other app handlers sharing the executable name")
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
expect(snapshot.compactRemaining == "剩余 5h58% / 7d—", "reported 42 percent used is displayed as 58 percent remaining")
expect(UsageSnapshot(quotas: [Quota(minutes: 300, used: 61, resets: future), Quota(minutes: 10080, used: 58, resets: future)]).compactRemaining == "剩余 5h39% / 7d42%", "both quota windows show remaining percentages without used token count")
expect(Quota(minutes: 300, used: 0, resets: future).remainingPercent == 100, "unused quota has 100 percent remaining")
expect(Quota(minutes: 300, used: 100, resets: future).remainingPercent == 0, "exhausted quota has zero remaining")
expect(Quota(minutes: 300, used: 110, resets: future).remainingPercent == 0, "over-limit quota never has negative remaining")
expect(Quota(minutes: 300, used: -10, resets: future).remainingPercent == 100, "negative source value never exceeds 100 remaining")
expect(Quota(minutes: 300, used: .nan, resets: future).remainingPercent == nil, "invalid quota does not fabricate a remaining value")
expect(UsageSnapshot().compactRemaining == "剩余 5h— / 7d—", "missing quotas do not fall back to used token count")
expect(UsageSnapshot(quotas: [Quota(minutes: 300, used: 20, resets: 0)]).compactRemaining == "剩余 5h待刷新 / 7d—", "expired quota does not show stale remaining percentage")

// Deterministic local-midnight statistics, independent of file names and creation dates.
var shanghai = Calendar(identifier: .gregorian)
shanghai.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
let dayStart = UsageMonitor.parseTimestamp("2026-12-01T00:00:00+08:00")!
var testNow = Date(timeIntervalSince1970: dayStart + 12 * 3600)
let codexDailyRoot = root.appendingPathComponent("daily-codex")
let claudeDailyRoot = root.appendingPathComponent("daily-claude")
try fm.createDirectory(at: codexDailyRoot, withIntermediateDirectories: true)
try fm.createDirectory(at: claudeDailyRoot, withIntermediateDirectories: true)
func jsonLine(_ object: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: object) + Data([10])
}
func codexCount(_ date: String, _ count: Int) throws -> Data {
    try jsonLine(["type":"event_msg", "timestamp":date, "payload":["type":"token_count", "info":["total_token_usage":["total_tokens":count]]]])
}
let codexDailyFile = codexDailyRoot.appendingPathComponent("started-last-week.jsonl")
var dailyRecords = try jsonLine(["type":"session_meta", "payload":["id":"same-session"]])
dailyRecords += try codexCount("2026-11-30T23:59:59+08:00", 1_000_000)
dailyRecords += try codexCount("2026-12-01T00:00:00+08:00", 1_100_000)
dailyRecords += try codexCount("2026-12-01T01:00:00+08:00", 1_300_000)
dailyRecords += try codexCount("2026-12-01T01:01:00+08:00", 1_300_000)
try dailyRecords.write(to: codexDailyFile)
try dailyRecords.write(to: codexDailyRoot.appendingPathComponent("archived-copy.jsonl"))
let codexDay = DailyUsageMonitor(agent: .codex, roots: [codexDailyRoot], calendar: shanghai, clock: { testNow })
expect(codexDay.refresh().tokens == 300_000, "Codex daily usage subtracts pre-midnight cumulative baseline and deduplicates rollout copies")
let todayHandle = try FileHandle(forWritingTo: codexDailyFile)
try todayHandle.seekToEnd()
let newCount = try codexCount("2026-12-01T02:00:00+08:00", 1_500_000)
try todayHandle.write(contentsOf: newCount.dropLast())
expect(codexDay.refresh().tokens == 300_000, "incomplete daily usage record is deferred")
try todayHandle.write(contentsOf: Data([10]));try todayHandle.close()
expect(codexDay.refresh().tokens == 500_000, "Codex daily reader adds appended increments without a full rescan")
expect(codexDay.refresh().compact == "今日 0.50M", "daily values always use millions, including below one million")
let another = try jsonLine(["type":"session_meta", "payload":["id":"different-session"]]) + codexCount("2026-12-01T03:00:00+08:00", 2_000_000)
try another.write(to: codexDailyRoot.appendingPathComponent("second.jsonl"))
testNow = testNow.addingTimeInterval(16)
expect(codexDay.refresh().tokens == 2_500_000, "daily totals aggregate new sessions across files")
expect(DailyUsage(tokens: 12_345_678, since: testNow).compact == "今日 12.35M", "million token labels round consistently")
expect(DailyUsage(tokens: nil, since: testNow).compact == "今日 —M", "unavailable daily logs are not represented as zero")
expect(DailyUsage(tokens: 0, isLoading: true, since: testNow).compact == "今日 …M", "initial scan does not present partial totals as complete")
func claudeCount(_ date: String, _ id: String, _ input: Int, _ output: Int, _ session: String = "code") throws -> Data {
    try jsonLine(["type":"assistant", "timestamp":date, "sessionId":session,
                  "message":["id":id,"usage":["input_tokens":input,"output_tokens":output,"cache_read_input_tokens":100]]])
}
let claudeFile = claudeDailyRoot.appendingPathComponent("conversation.jsonl")
var claudeEvents = try claudeCount("2026-11-30T23:59:59+08:00", "stream", 1000, 10)
claudeEvents += try claudeCount("2026-12-01T00:00:01+08:00", "stream", 1000, 30)
claudeEvents += try claudeCount("2026-12-01T01:00:00+08:00", "new", 1000, 50)
claudeEvents += try claudeCount("2026-12-01T01:00:01+08:00", "new", 1000, 50)
try claudeEvents.write(to: claudeFile)
try claudeEvents.write(to: claudeDailyRoot.appendingPathComponent("duplicate-subagent.jsonl"))
let claudeDay = DailyUsageMonitor(agent: .claude, roots: [claudeDailyRoot], calendar: shanghai, clock: { testNow })
expect(claudeDay.refresh().tokens == 1170, "Claude daily usage counts midnight streaming delta, includes cache and deduplicates message copies")
let coworkFile = claudeDailyRoot.appendingPathComponent("audit.jsonl")
let coworkMessage = try claudeCount("2026-12-01T02:00:00+08:00", "cowork-message", 2000, 100, "cowork")
let coworkResult: [String: Any] = ["type":"result","timestamp":"2026-12-01T02:00:01+08:00", "session_id":"cowork", "result_index":0,
    "model_usage_since_last_result":["model":["inputTokens":2000,"outputTokens":100,"cacheReadInputTokens":100]]]
try (coworkMessage + jsonLine(coworkResult) + jsonLine(coworkResult)).write(to: coworkFile)
testNow = testNow.addingTimeInterval(16)
expect(claudeDay.refresh().tokens == 3370, "Cowork result summary is counted once and does not duplicate covered assistant usage")
let afterResult = try FileHandle(forWritingTo: coworkFile);try afterResult.seekToEnd()
try afterResult.write(contentsOf: claudeCount("2026-12-01T02:01:00+08:00", "cowork-next", 500, 10, "cowork"));try afterResult.close()
expect(claudeDay.refresh().tokens == 3980, "new assistant usage after a result summary is included immediately")
testNow = Date(timeIntervalSince1970: dayStart + 86400 + 3600)
expect(codexDay.refresh().tokens == 0 && claudeDay.refresh().tokens == 0, "both daily totals roll over at local midnight")
let missingDay = DailyUsageMonitor(agent: .codex, roots: [root.appendingPathComponent("missing-daily")], calendar: shanghai, clock: { testNow })
expect(missingDay.refresh().tokens == nil, "missing sources remain unknown")
// A partial account report cannot remove the other window; stale windows remain visible.
let quotaRoot = root.appendingPathComponent("quota-merge")
let quotaPath = quotaRoot.appendingPathComponent("sessions/" + day.string(from: Date()))
try fm.createDirectory(at: quotaPath, withIntermediateDirectories: true)
let quotaFile = quotaPath.appendingPathComponent("quota.jsonl")
let weekly: [String: Any] = ["used_percent":75.0,"window_minutes":10080,"resets_at":future]
try (record(["type":"token_count","rate_limits":["primary":quota,"secondary":weekly]]) + record(["type":"token_count","rate_limits":["secondary":weekly]])).write(to: quotaFile)
let merged = UsageMonitor(directory: quotaRoot).refresh()
expect(merged.quotas.count == 2 && merged.compactRemaining.contains("5h58%"), "partial quota update preserves five-hour window")
expect(UsageSnapshot(quotas: [Quota(minutes:300,used:10,resets:0), Quota(minutes:10080,used:75,resets:future)]).compactRemaining == "剩余 5h待刷新 / 7d25%", "expired five-hour quota stays visible while waiting for refreshed data")
expect(UsageMonitor.parseTimestamp("2026-12-01T00:00:00+08:00") == dayStart, "ISO timestamps without fractional seconds support local midnight accounting")
// A large cross-midnight conversation still needs its pre-midnight baseline.
let largeRoot = root.appendingPathComponent("large-daily")
try fm.createDirectory(at: largeRoot, withIntermediateDirectories: true)
let largeFile = largeRoot.appendingPathComponent("long-running.jsonl")
let noise = try jsonLine(["type":"response_item", "payload":["text":String(repeating:"a",count:5_242_880)]])
try (codexCount("2026-11-30T23:59:59+08:00",1_000_000) + noise + codexCount("2026-12-01T00:00:01+08:00",1_300_000)).write(to:largeFile)
try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:dayStart+3600)],ofItemAtPath:largeFile.path)
let largeMonitor = DailyUsageMonitor(agent:.codex,roots:[largeRoot],calendar:shanghai,clock:{ Date(timeIntervalSince1970:dayStart+7200) })
expect(largeMonitor.refresh().tokens == 300_000, "daily scan keeps the midnight baseline beyond the old four-megabyte tail")
let resultRoot = root.appendingPathComponent("result-daily")
try fm.createDirectory(at: resultRoot, withIntermediateDirectories:true)
func sdkResult(_ date:String, _ index:Int, _ count:Int) throws -> Data {
    try jsonLine(["type":"result","timestamp":date,"session_id":"sdk-session","result_index":index,
                  "model_usage_since_last_result":["model":["inputTokens":count]]])
}
let resultFile = resultRoot.appendingPathComponent("audit.jsonl")
try (sdkResult("2026-11-30T23:59:59+08:00",0,100) + sdkResult("2026-12-01T00:00:01+08:00",0,100) + sdkResult("2026-12-01T00:01:00+08:00",0,150) + sdkResult("2026-12-01T00:02:00+08:00",1,50)).write(to:resultFile)
try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:dayStart+3600)],ofItemAtPath:resultFile.path)
let resultMonitor = DailyUsageMonitor(agent:.claude,roots:[resultRoot],calendar:shanghai,clock:{ Date(timeIntervalSince1970:dayStart+7200) })
expect(resultMonitor.refresh().tokens == 100, "SDK summaries repeated across midnight only add newly reported deltas")
let safeRoot = root.appendingPathComponent("safe-daily")
try fm.createDirectory(at:safeRoot,withIntermediateDirectories:true)
try fm.createSymbolicLink(at:safeRoot.appendingPathComponent("outside.jsonl"),withDestinationURL:largeFile)
let safeMonitor = DailyUsageMonitor(agent:.codex,roots:[safeRoot],calendar:shanghai,clock:{ Date(timeIntervalSince1970:dayStart+7200) })
expect(safeMonitor.refresh().tokens == 0, "daily scan rejects symlinks outside source roots")


// Model identity, safe name compaction, reverse log reads and deterministic marquee timing.
let gptIdentity = ModelIdentity(id: "gpt-6.1-sol", effort: "high")!
expect(gptIdentity.variants.contains("GPT6.1Sol H"), "model compaction preserves version, variant and reasoning effort")
expect(gptIdentity.fitted(to: 12, measure: { Double($0.count) }).count <= 12, "model title is simplified before requiring a marquee")
expect(ModelIdentity(id: "claude-3-5-sonnet-20241022")!.variants.contains("Sonnet3.5"), "legacy Claude naming keeps family and decimal version")
expect(ModelIdentity(id: "claude-sonnet-4-5-20250929")!.variants.contains("Sonnet4.5"), "new Claude naming removes only the trailing date")
expect(ModelIdentity(id: "gpt-4.1-mini")!.variants.contains("GPT4.1mini"), "model compaction retains mini tier")
expect(ModelIdentity(id: "<synthetic>") == nil && ModelIdentity(id: " ") == nil, "synthetic or missing identifiers are not presented as real models")
let customModel = ModelIdentity(id: "organization/custom-super-long-model")!
expect(customModel.fitted(to: 3, measure: { Double($0.count) }) == customModel.id, "unknown model names retain identity for scrolling instead of arbitrary abbreviation")
expect(ModelMarquee.offset(elapsed: 1, textWidth: 160, viewportWidth: 64) == 0, "marquee initially holds the start for reading")
expect(ModelMarquee.offset(elapsed: 3.5, textWidth: 160, viewportWidth: 64) == 24, "marquee uses elapsed time at a bounded text speed")
expect(ModelMarquee.offset(elapsed: 10, textWidth: 160, viewportWidth: 64) == 96, "marquee holds the far end before reversing")
expect(ModelMarquee.offset(elapsed: 12, textWidth: 160, viewportWidth: 64) == 84, "marquee reverses rather than jumping back")
expect(ModelMarquee.offset(elapsed: 100, textWidth: 40, viewportWidth: 64) == 0, "fitting names never scroll")
expect(ModelMarquee.offset(elapsed: .nan, textWidth: 160, viewportWidth: 64) == 0, "invalid animation time cannot produce invalid drawing coordinates")
let modelRoot = root.appendingPathComponent("model-logs")
try fm.createDirectory(at: modelRoot, withIntermediateDirectories: true)
let modelFile = modelRoot.appendingPathComponent("session.jsonl")
func modelContext(_ model: String) throws -> Data {
    try jsonLine(["type":"turn_context", "timestamp":"2026-12-01T00:00:00Z", "payload":["model":model,"effort":"high"]])
}
try (modelContext("gpt-old") + modelContext("gpt-6.1-sol") + Data("{unfinished".utf8)).write(to:modelFile)
expect(ModelLogReader.latest(in:modelFile,agent:.codex)?.identity == gptIdentity, "latest valid turn context wins over older model and partial trailing record")
try (modelContext("gpt-6.1-sol") + noise).write(to:modelFile)
expect(ModelLogReader.latest(in:modelFile,agent:.codex)?.identity == gptIdentity, "reverse model scan finds context outside the four-megabyte rollout tail")
let responseModel: [String:Any] = ["type":"assistant","timestamp":"2026-12-01T00:00:01Z", "message":["id":"model-message","model":"gpt-6.1-sol","usage":["input_tokens":1]]]
let billingModel: [String:Any] = ["type":"result","timestamp":"2026-12-01T00:00:02Z","modelUsage":["claude-sonnet-5":["inputTokens":1]]]
try (jsonLine(responseModel) + jsonLine(billingModel)).write(to:modelFile)
expect(ModelLogReader.latest(in:modelFile,agent:.claude)?.identity.id == "gpt-6.1-sol", "explicit Claude response model is not replaced by nominal billing model")
try jsonLine(billingModel).write(to:modelFile)
expect(ModelLogReader.latest(in:modelFile,agent:.claude)?.identity.id == "claude-sonnet-5", "single SDK model can be a fallback when no explicit response model exists")
try jsonLine(["type":"result","modelUsage":["model-a":[:],"model-b":[:]]]).write(to:modelFile)
expect(ModelLogReader.latest(in:modelFile,agent:.claude) == nil, "multi-model SDK summary does not guess a current model")
// Place a small model record across a reverse-reader chunk boundary.
let boundary = try modelContext("gpt-6.1-sol")
let padding = Data(repeating:32,count:1_048_576 - boundary.count / 2)
try (Data([10]) + boundary + padding).write(to:modelFile)
expect(ModelLogReader.latest(in:modelFile,agent:.codex)?.identity == gptIdentity, "model records spanning a reverse-read chunk boundary remain readable")
// Exercise the real usage monitor's incremental model switch and tail fallback.
try (modelContext("gpt-6.1-sol") + record(["type":"task_started"]) + noise).write(to:quotaFile)
let modelMonitor = UsageMonitor(directory:quotaRoot)
expect(modelMonitor.refresh().session?.model?.id == "gpt-6.1-sol", "usage snapshot retains model even when its context is outside the tail")
let modelHandle = try FileHandle(forWritingTo:quotaFile);try modelHandle.seekToEnd()
try modelHandle.write(contentsOf:modelContext("gpt-6.2-sol"));try modelHandle.close()
expect(modelMonitor.refresh().session?.model?.id == "gpt-6.2-sol", "a new turn changes the displayed model without restarting")
expect(ModelIdentity(id:"gpt-6.1-sol",effort:"  ")?.effort == nil, "empty reasoning effort does not add a meaningless suffix")
expect(ModelIdentity(id:"gpt-6.1-sol",effort:String(repeating:"x",count:1000))?.effort == nil, "oversized effort metadata does not expand the marquee label")


var desktopResponse = responseModel
desktopResponse["entrypoint"] = "claude-desktop-3p"
desktopResponse["effort"] = "high"
desktopResponse["perTurnEffort"] = NSNull()
let desktopIdentity = ModelLogReader.claude(desktopResponse)!
expect(desktopIdentity.identity.effort == "high", "Claude reads the actual logged high effort instead of silently dropping it")
expect(desktopIdentity.client == "Claude Desktop · Code", "Desktop Code entrypoint is not mistaken for terminal Claude Code")
expect(desktopIdentity.effortSource == "effort", "the effort label retains its explicit source field")
desktopResponse["perTurnEffort"] = "medium"
expect(ModelLogReader.claude(desktopResponse)?.identity.effort == "medium", "per-turn effort overrides default session effort")
var echoed = responseModel
echoed["effort"] = "low"
echoed["message"] = ["id":"echoed","model":"gpt-6.1-sol","reasoning_effort":"xhigh"]
expect(ModelLogReader.claude(echoed)?.identity.effort == "xhigh", "explicit response reasoning effort overrides a general session value")
let unreported = ModelLogReader.claude(responseModel)!
expect(unreported.identity.effort == "unknown" && unreported.identity.fullName.contains("未知"), "missing Claude effort is visibly unknown, never defaulted to high")
expect(unreported.identity.variants.contains(where: { $0.hasSuffix(" ?") }), "unknown effort has a compact explicit question-mark label")
expect(ModelLogReader.claudeClient(["entrypoint":"cli"]) == "Claude Code · 终端", "CLI entrypoint identifies terminal Code")
expect(ModelLogReader.claudeClient(["entrypoint":"claude-vscode"]) == "Claude Code · VS Code", "VS Code entrypoint remains distinct")
expect(ModelLogReader.claudeClient([:]).contains("未知"), "a projects folder alone does not prove terminal origin")
expect(ModelLogReader.claudeClient(["entrypoint":"cli"],url:URL(fileURLWithPath:"/tmp/local-agent-mode-sessions/session/audit.jsonl")) == "Claude Desktop · 本地 Agent", "a Desktop audit path identifies its host despite an internal CLI engine")
try jsonLine(desktopResponse).write(to:modelFile)
let observedDesktop = ModelLogReader.latest(in:modelFile,agent:.claude)!
expect(observedDesktop.identity.effort == "medium" && observedDesktop.client == "Claude Desktop · Code", "the reverse reader carries effort and provenance into the model monitor")
expect(UsageSnapshot(quotas:[Quota(minutes:300,used:15,resets:future),Quota(minutes:10080,used:75,resets:future)]).compactRemaining == "剩余 5h85% / 7d25%", "quota windows use a space-slash-space separator")
print("\(checks) total checks passed")
