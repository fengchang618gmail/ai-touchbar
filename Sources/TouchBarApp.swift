import AppKit
import OSLog
import ServiceManagement

final class TouchBarApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let tray = NSCustomTouchBarItem(identifier: NSTouchBarItem.Identifier("local.codex.touchbar.tray"))
    private let bar = NSTouchBar()
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let server = ApprovalServer()
    private let monitor = UsageMonitor(directory: codexDirectory())
    private let coworkMonitor = ClaudeDesktopMonitor()
    private let claudeUsageMonitor = ClaudeUsageMonitor()
    private var claudeUsage: ClaudeUsage?
    private let claudeModelMonitor = ClaudeModelMonitor()
    private var claudeModel: ModelObservation?
    private var marqueeTimer: DispatchSourceTimer?
    private var animationsPaused = false
    private let codexDailyMonitor = DailyUsageMonitor(agent: .codex)
    private let claudeDailyMonitor = DailyUsageMonitor(agent: .claude)
    private var daily: [Agent: DailyUsage] = [:]
    private let monitorQueue = DispatchQueue(label: "local.codex.touchbar.usage", qos: .utility)
    private let logger = Logger(subsystem: "local.codex.touchbar", category: "app")

    private let gptCard = AgentCard(agent: .codex)
    private let claudeCard = AgentCard(agent: .claude)
    private let menuStates: [Agent: NSMenuItem] = [.codex: NSMenuItem(), .claude: NSMenuItem()]
    private let claudeModelSourceItem = NSMenuItem()
    private let menuReviews: [Agent: NSMenuItem] = [.codex: NSMenuItem(), .claude: NSMenuItem()]
    private lazy var trayButton = button("GPT · Claude", #selector(showBar))

    private var snapshot = UsageSnapshot()
    private var coworkStatus: ClaudeDesktopStatus?
    private var timer: DispatchSourceTimer?
    private var automaticPresentation: DispatchWorkItem?
    private var requests: [ApprovalRequest] = []
    private var claudeSessions: [String: (phase: CardPhase, time: TimeInterval)] = [:]
    private var panelRequestID: UUID?
    private var inlineRequests: [Agent: UUID] = [:]
    private var workingPreview: [Agent: TimeInterval] = [:]
    private var decisionFeedback: [Agent: (text: String, expires: TimeInterval)] = [:]
    private var panelAgent: Agent?
    private var panel: NSPanel?
    private var panelMeta: NSTextField?
    private var panelDetails: NSTextView?
    private var panelButtons: NSStackView?
    private var inControlStrip = false
    private var approvalsAvailable = false
    private var loginItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // CLI helpers never enter this path. Configure once from the installed GUI app.
        if Bundle.main.bundleURL.path.hasPrefix("/Volumes/") || Bundle.main.bundleURL.path.contains("/AppTranslocation/") {
            let alert = NSAlert()
            alert.messageText = "请先安装到 Applications"
            alert.informativeText = "退出后将 ai-touchbar 拖入 Applications（应用程序），再从那里打开。"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        configureBar()
        configureMenu()
        inControlStrip = RegisterTouchBarItem(tray)
        approvalsAvailable = server.start(
            onRequest: { [weak self] in self?.enqueue($0) },
            onEnd: { [weak self] in self?.remove($0) },
            onActivity: { [weak self] in self?.receive($0) },
            onDemo: { [weak self] preview in preview ? self?.previewWork() : self?.demo() },
            diagnostics: { [weak self] in self?.bridgeStatus() ?? "{}" }
        )
        updateViews()

        let timer = DispatchSource.makeTimerSource(queue: monitorQueue)
        timer.schedule(deadline: .now(), repeating: .seconds(3), leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let snapshot = self.monitor.refresh()
            let cowork = self.coworkMonitor.refresh()
            let claudeUsage = self.claudeUsageMonitor.refresh()
            let claudeModel = self.claudeModelMonitor.refresh()
            let codexToday = self.codexDailyMonitor.refresh()
            let claudeToday = self.claudeDailyMonitor.refresh()
            DispatchQueue.main.async { [weak self] in
                self?.snapshot = snapshot
                self?.coworkStatus = cowork
                self?.claudeUsage = claudeUsage
                self?.claudeModel = claudeModel
                self?.daily = [.codex: codexToday, .claude: claudeToday]
                self?.updateViews()
            }
        }
        self.timer = timer
        timer.activate()
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(restoreBar(_:)), name: name, object: nil
            )
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(pauseMarquee(_:)), name: name, object: nil)
        }
        scheduleBarPresentation()
        DispatchQueue.main.async { [weak self] in self?.firstLaunchSetup() }
        logger.notice("Touch Bar registered=\(self.inControlStrip) approval bridge=\(self.approvalsAvailable)")
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.cancel()
        marqueeTimer?.cancel()
        automaticPresentation?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if inControlStrip {
            HideSystemTouchBar(bar)
            UnregisterTouchBarItem(tray)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showBar()
        return false
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        let control = NSButton(title: title, target: self, action: action)
        control.bezelStyle = .rounded
        return control
    }

    private func configureBar() {
        trayButton.setAccessibilityLabel("打开 GPT 和 Claude 触控栏")
        tray.view = trayButton
        tray.customizationLabel = "GPT · Claude"
        trayButton.font = .systemFont(ofSize: 12, weight: .semibold)

        gptCard.item.target = self
        gptCard.item.action = #selector(touchGPT)
        claudeCard.item.target = self
        claudeCard.item.action = #selector(touchClaude)
        for (agent, card) in [(Agent.codex, gptCard), (.claude, claudeCard)] {
            card.configureDecisionControl()
            card.onClose = { [weak self] in
                self?.inlineRequests.removeValue(forKey: agent)
                self?.updateViews()
            }
            card.onDecision = { [weak self] decision in
                self?.decide(decision, for: agent, requestID: self?.inlineRequests[agent])
            }
        }
        let groups = [gptCard.group, claudeCard.group]
        bar.templateItems = Set(groups)
        bar.defaultItemIdentifiers = groups.map(\.identifier)
    }

    private func configureMenu() {
        let menu = NSMenu()
        for agent in Agent.allCases {
            if let line = menuStates[agent] {
                line.isEnabled = false
                menu.addItem(line)
            }
            if let review = menuReviews[agent] {
                review.title = "查看 \(agent.name) 待审批操作"
                review.target = self
                review.action = agent == .codex ? #selector(openGPT) : #selector(openClaude)
                menu.addItem(review)
            }
            if agent == .claude {
                claudeModelSourceItem.isEnabled = false
                menu.addItem(claudeModelSourceItem)
            }
        }
        menu.addItem(.separator())
        let login = NSMenuItem(title: LoginStartup.description, action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        menu.addItem(login)
        loginItem = login
        let actions: [(String, Selector)] = [
            ("显示双卡触控栏", #selector(showBar)),
            ("GPT 用量详情", #selector(openGPT)),
            ("Claude 工作状态", #selector(openClaude)),
            ("安装检查与使用说明", #selector(showSetup)),
            ("重新配置审批连接", #selector(repairSetup)),
            ("移除配置并退出…", #selector(removeSetup)),
            ("工作状态预览", #selector(previewWork)),
            ("双端审批演示", #selector(demo)),
            ("退出 ai-touchbar", #selector(quit))
        ]
        for (title, action) in actions {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        status.menu = menu
        status.button?.setAccessibilityLabel("GPT 和 Claude 触控栏")
    }

    private func currentRequest(for agent: Agent) -> ApprovalRequest? {
        let matching = requests.filter { $0.agent == agent && $0.remaining > 0 }
        return matching.first(where: { !$0.isDemo }) ?? matching.first
    }

    private func receive(_ activity: ClaudeActivity) {
        let phase: CardPhase
        switch activity.event {
        case "UserPromptSubmit": phase = .working
        case "Stop": phase = .done
        case "StopFailure": phase = .failed
        case "SessionEnd":
            guard claudeSessions[activity.session]?.phase == .working else { return }
            phase = .idle
        default: phase = .idle
        }
        let now = Date().timeIntervalSince1970
        claudeSessions = claudeSessions.filter { now - $0.value.time < 3600 }
        claudeSessions[activity.session] = (phase, now)
        logger.notice("Claude hook event \(activity.event, privacy: .public)")
        updateViews()
    }

    private func phase(for agent: Agent) -> CardPhase {
        if currentRequest(for: agent) != nil { return .approval }
        if isPreviewingWork(agent) { return .working }
        switch agent {
        case .codex:
            if snapshot.session?.isWorking == true { return .working }
            switch snapshot.session?.phase {
            case .finished: return .done
            case .failed, .interrupted: return .failed
            default: return .idle
            }
        case .claude:
            return claudeActivity?.phase ?? .idle
        }
    }

    private var claudeActivity: (phase: CardPhase, source: String, time: TimeInterval)? {
        let entries = claudeSessions.values.map { (phase: $0.phase, source: "Code", time: $0.time) }
            + (coworkStatus.map { [(phase: $0.phase, source: "Cowork", time: $0.activity)] } ?? [])
        let ordered = entries.sorted { $0.time > $1.time }
        let now = Date().timeIntervalSince1970
        return ordered.first(where: { $0.phase == .working && now - $0.time < 1_200 })
            ?? ordered.first(where: { $0.phase != .working })
    }

    private func updateViews() {
        if let panelRequestID, !Agent.allCases.contains(where: { currentRequest(for: $0)?.id == panelRequestID }) {
            self.panelRequestID = nil
            panel?.orderOut(nil)
        }
        let usage = snapshot.compactRemaining
        for (agent, card) in [(Agent.codex, gptCard), (.claude, claudeCard)] {
            let state = phase(for: agent)
            let request = currentRequest(for: agent)
            let text = request?.isDemo == true ? "审批演示" : state.label
            let selected = request?.id == inlineRequests[agent] ? request : nil
            if selected == nil { inlineRequests.removeValue(forKey: agent) }
            let detail: String
            if request != nil {
                detail = "点按处理审批  ›"
            } else if let feedback = decisionFeedback[agent],
                      feedback.expires > ProcessInfo.processInfo.systemUptime {
                detail = feedback.text
            } else if isPreviewingWork(agent) {
                detail = "工作状态预览 · 点按试审批"
            } else if agent == .codex {
                detail = usage
            } else {
                detail = "余量未知"
            }
            let today = daily[agent]?.compact ?? "今日 …M"
            card.render(phase: state, caption: text, detail: detail, today: today, model: currentModel(agent))
            card.showDecision(for: selected)
            menuStates[agent]?.title = "\(agent.name) · \(text)    \(today) · \(agent == .codex ? usage : "余量未知")"
            menuReviews[agent]?.isHidden = request == nil
        }
        claudeModelSourceItem.title = "Claude 模型来源：\(claudeModel?.client ?? "未知")"
        loginItem?.title = LoginStartup.description
        loginItem?.state = LoginStartup.status == .enabled ? .on : .off
        let pending = Agent.allCases.filter { currentRequest(for: $0) != nil }.count
        status.button?.title = pending > 0 ? "GPT · Claude  !\(pending)" : "GPT · Claude"
        trayButton.title = pending > 0 ? "AI  !\(pending)" : "AI"
        refreshMarquee()
        if let agent = panelAgent, let request = currentRequest(for: agent), panelRequestID == request.id {
            panelMeta?.stringValue = "\(request.isDemo ? "演示 · " : "")\(request.tool) · \(request.remaining) 秒"
        } else if let agent = panelAgent, panel?.isVisible == true, panelRequestID == nil {
            fillUsagePanel(agent)
        }
    }

    private func currentModel(_ agent: Agent) -> ModelIdentity? {
        agent == .codex ? snapshot.session?.model : claudeModel?.identity
    }

    private func refreshMarquee() {
        let needed = inControlStrip && !animationsPaused && (gptCard.needsMarquee || claudeCard.needsMarquee)
        if !needed {
            marqueeTimer?.cancel()
            marqueeTimer = nil
            for card in [gptCard, claudeCard] { card.animate(at: ProcessInfo.processInfo.systemUptime, allowMotion: false) }
            return
        }
        guard marqueeTimer == nil else { return }
        let ticker = DispatchSource.makeTimerSource(queue: .main)
        ticker.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(25))
        ticker.setEventHandler { [weak self] in
            guard let self else { return }
            if self.animationsPaused || !(self.gptCard.needsMarquee || self.claudeCard.needsMarquee) {
                self.refreshMarquee()
                return
            }
            for card in [self.gptCard, self.claudeCard] { card.animate(at: ProcessInfo.processInfo.systemUptime) }
        }
        marqueeTimer = ticker
        ticker.activate()
    }

    @objc private func pauseMarquee(_ notification: Notification) {
        animationsPaused = true
        refreshMarquee()
    }

    private func bridgeStatus() -> String {
        let states = Dictionary(uniqueKeysWithValues: Agent.allCases.map { agent in
            (agent.rawValue, ["phase": phase(for: agent).rawValue,
                              "pending": currentRequest(for: agent) != nil,
                              "demo": currentRequest(for: agent)?.isDemo == true,
                              "inline": inlineRequests[agent] != nil,
                              "workingPreview": isPreviewingWork(agent),
                              "model": currentModel(agent)?.id ?? "",
                              "modelEffort": currentModel(agent)?.effort ?? "",
                              "modelClient": agent == .codex ? "Codex" : (claudeModel?.client ?? "未知"),
                              "modelEffortSource": agent == .codex ? "turn_context.effort" : (claudeModel?.effortSource ?? "记录未上报"),
                              "modelLabel": agent == .codex ? gptCard.modelLabel : claudeCard.modelLabel,
                              "modelOverflow": agent == .codex ? gptCard.modelOverflows : claudeCard.modelOverflows,
                              "modelAnimated": agent == .codex ? (gptCard.needsMarquee && inControlStrip && !animationsPaused) : (claudeCard.needsMarquee && inControlStrip && !animationsPaused),
                              "remaining": agent == .codex ? snapshot.compactRemaining : "余量未知",
                              "today": daily[agent]?.compact ?? "今日 …M",
                              "todayTokens": daily[agent]?.tokens.map { $0 as Any } ?? NSNull(),
                              "todayLoading": daily[agent]?.isLoading ?? true,
                              "todaySince": daily[agent].map { ISO8601DateFormatter().string(from: $0.since) } ?? "",
                              "display": (agent == .codex ? gptCard.item.customizationLabel : claudeCard.item.customizationLabel) ?? "",
                              "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                              "activitySource": agent == .claude ? (claudeActivity?.source ?? "") : "Codex"] as [String: Any])
        })
        guard let data = try? JSONSerialization.data(withJSONObject: states, options: .sortedKeys),
              let result = String(data: data, encoding: .utf8) else { return "{}" }
        return result
    }

    private func enqueue(_ request: ApprovalRequest, present: Bool = true) {
        requests.append(request)
        updateViews()
        if present {
            logger.notice("\(request.agent.rawValue, privacy: .public) approval appeared")
            showBar()
            open(request.agent)
        }
    }

    private func remove(_ id: UUID) {
        requests.removeAll { $0.id == id }
        if panelRequestID == id {
            panelRequestID = nil
            panel?.orderOut(nil)
        }
        updateViews()
    }

    @objc private func restoreBar(_ notification: Notification) {
        animationsPaused = false
        for card in [gptCard, claudeCard] { card.resetMarquee() }
        refreshMarquee()
        scheduleBarPresentation()
    }

    private func scheduleBarPresentation(attempts: Int = 3) {
        automaticPresentation?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if !self.inControlStrip { self.inControlStrip = RegisterTouchBarItem(self.tray) }
            if self.inControlStrip && ShowSystemTouchBar(self.bar, self.tray) {
                self.logger.notice("Automatic Touch Bar presentation requested")
            } else if attempts > 1 {
                self.scheduleBarPresentation(attempts: attempts - 1)
            } else {
                self.logger.error("Automatic Touch Bar presentation unavailable")
            }
        }
        automaticPresentation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    @objc private func showBar() {
        if !inControlStrip { inControlStrip = RegisterTouchBarItem(tray) }
        if !inControlStrip || !ShowSystemTouchBar(bar, tray) {
            let agent = Agent.allCases.first(where: { currentRequest(for: $0) != nil }) ?? .codex
            open(agent)
        }
    }

    @objc private func touchGPT() { openFromTouchBar(.codex) }
    @objc private func touchClaude() { openFromTouchBar(.claude) }

    private func openFromTouchBar(_ agent: Agent) {
        logger.notice("Card tapped: \(agent.rawValue, privacy: .public)")
        if currentRequest(for: agent) == nil, isPreviewingWork(agent) {
            workingPreview.removeValue(forKey: agent)
            enqueueDemo(for: agent)
        }
        guard let request = currentRequest(for: agent) else { return }
        inlineRequests[agent] = request.id
        updateViews()
    }

    @objc private func openGPT() { open(.codex) }
    @objc private func openClaude() { open(.claude) }

    private func open(_ agent: Agent) {
        let panel = makePanel()
        panelAgent = agent
        if let request = currentRequest(for: agent) {
            panel.title = request.isDemo ? "\(agent.name) 审批演示" : "\(agent.name) 操作审批"
            panelRequestID = request.id
            panelDetails?.string = "工作目录\n\(request.cwd)\n\n请求参数\n\(request.details)"
            panelDetails?.scrollToBeginningOfDocument(nil)
            panelButtons?.isHidden = false
        } else {
            panelRequestID = nil
            fillUsagePanel(agent)
        }
        updateViews()
        showPanel()
    }

    private func fillUsagePanel(_ agent: Agent) {
        panel?.title = "\(agent.name) · Touch Bar"
        panelMeta?.stringValue = phase(for: agent).label
        var lines: [String]
        if agent == .codex {
            let total = snapshot.session?.total?.formatted(.number) ?? "暂无记录"
            lines = ["账户剩余额度（客户端最近上报）"]
            lines += snapshot.quotas.map { value in
                let reset = Date(timeIntervalSince1970: value.resets).formatted(date: .abbreviated, time: .shortened)
                let remaining = value.remainingText()
                return "\(value.label)额度  剩余 \(remaining)  ·  \(reset) 重置"
            }
            if snapshot.quotas.isEmpty { lines.append("账户余量  暂无记录") }
            lines.append("客户端未提供剩余 token 的绝对数量；上方为窗口额度的剩余百分比。")
            lines.append("用量参考：本地会话累计已用 token  \(total)")
        } else {
            lines = ["余量未知：客户端没有提供可读取的剩余额度。",
                     "跟踪 Claude Desktop 的 Cowork 与本地 Code 会话。",
                     "用量参考：最近本地 Code 会话累计已用 \(claudeUsage?.compact ?? "暂无 token 记录")",
                     "包含输入、输出、缓存创建与缓存读取；按消息 ID 去重。",
                     "Claude 订阅额度未知；Cowork 的今日用量以 audit 结果上报为准。"]
        }
        let model = currentModel(agent)
        lines.insert("最近上报模型：\(model?.fullName ?? "未知")\n来源：\(agent == .codex ? "Codex turn_context" : (claudeModel?.source ?? "暂无记录"))\n客户端未产生新记录时，这里保留最近一次上报，不代表尚未使用的新选择。", at: 0)
        if agent == .claude {
            let effort = model?.effort.flatMap { $0 == "unknown" ? nil : $0 } ?? "未知（此记录未上报）"
            lines.insert("模型客户端：\(claudeModel?.client ?? "未知")\n思考等级：\(effort)\n思考等级来源：\(claudeModel?.effortSource ?? "没有明确等级，不从模型名称或 token 预算推断")\n今日用量为本机 Code 与 Desktop Agent 日志的合计，不代表只来自这个客户端。", at: 1)
        }
        if let today = daily[agent] {
            let since = today.since.formatted(date: .abbreviated, time: .shortened)
            let tokens = today.isLoading ? "统计中" : (today.tokens.map { $0.formatted(.number) } ?? "未知")
            lines.insert("\(today.compact)（\(tokens) token）\n从本地时间 \(since) 起，按日志上报时间统计；首次扫描时请稍候。", at: 0)
            lines.append(agent == .codex
                ? "今日统计覆盖本机 Codex 会话及归档日志，以累计 token 的增量去重；不是账户账单汇总。"
                : "今日统计覆盖本机 Claude Code（含子会话）与 Desktop Code / Cowork audit 日志；包含输入、输出与缓存 token，结果汇总与消息不重复计入。")
        }
        if !inControlStrip { lines.append("触控栏入口不可用，菜单栏仍可操作。") }
        if !approvalsAvailable { lines.append("审批连接未启动。") }
        panelDetails?.string = lines.joined(separator: "\n\n")
        panelButtons?.isHidden = true
    }

    private func makePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 346),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 450, height: 270)
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 16, weight: .semibold)

        let scroll = NSTextView.scrollableTextView()
        scroll.hasVerticalScroller = true
        guard let text = scroll.documentView as? NSTextView else { preconditionFailure("Missing text view") }
        text.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        text.isEditable = false
        text.isSelectable = true
        text.textContainerInset = NSSize(width: 10, height: 10)
        let controls = NSStackView(views: [
            button("回应用处理", #selector(deferApproval)),
            button("拒绝", #selector(deny)),
            button("同意", #selector(approve))
        ])
        controls.spacing = 8
        let layout = NSStackView(views: [label, scroll, controls])
        layout.orientation = .vertical
        layout.alignment = .leading
        layout.spacing = 14
        layout.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 18, right: 20)
        panel.contentView = layout
        scroll.widthAnchor.constraint(equalTo: layout.widthAnchor, constant: -40).isActive = true
        panel.initialFirstResponder = text
        panel.center()
        self.panel = panel
        panelMeta = label
        panelDetails = text
        panelButtons = controls
        return panel
    }

    private func showPanel() {
        panel?.orderFrontRegardless()
        panel?.makeKey()
    }

    func windowWillClose(_ notification: Notification) {
        panelRequestID = nil
        panelAgent = nil
        updateViews()
    }

    private func decide(_ decision: ApprovalDecision, for agent: Agent, requestID: UUID?) {
        guard let request = currentRequest(for: agent), requestID == request.id else { return }
        logger.notice("Approval selected: \(agent.rawValue, privacy: .public) \(decision.rawValue, privacy: .public)")
        request.resolve(decision)
        if decision != .deferToCodex {
            let text = decision == .allow ? "已同意" : "已拒绝"
            decisionFeedback[agent] = (request.isDemo ? "\(text) · 演示" : text,
                                       ProcessInfo.processInfo.systemUptime + 8)
        }
        remove(request.id)
        if decision == .deferToCodex && !request.isDemo {
            NSWorkspace.shared.runningApplications.first { $0.bundleURL?.lastPathComponent == "\(agent.appName).app" }?
                .activate(options: [])
        }
    }

    @objc private func approve() { if let agent = panelAgent { decide(.allow, for: agent, requestID: panelRequestID) } }
    @objc private func deny() { if let agent = panelAgent { decide(.deny, for: agent, requestID: panelRequestID) } }
    @objc private func deferApproval() { if let agent = panelAgent { decide(.deferToCodex, for: agent, requestID: panelRequestID) } }
    @objc private func quit() { NSApp.terminate(nil) }

    private func firstLaunchSetup() {
        guard !UserDefaults.standard.bool(forKey: "setupCompletedAiTouchbarV1") else { return }
        let upgrading = UserDefaults.standard.bool(forKey: "setupCompletedV1")
        let enableLogin = !upgrading || LoginStartup.status == .enabled || LoginStartup.status == .requiresApproval
        var lines = HookInstaller().apply()
        do {
            // The bundle ID is stable; rebind an enabled login item to the renamed bundle path.
            if upgrading && enableLogin { try LoginStartup.setEnabled(false) }
            if enableLogin { try LoginStartup.setEnabled(true) }
        } catch { lines.append("自启动配置失败：\(error.localizedDescription)") }
        lines.append(LoginStartup.description)
        UserDefaults.standard.set(true, forKey: "setupCompletedV1")
        UserDefaults.standard.set(true, forKey: "setupCompletedAiTouchbarV1")
        presentSetup(lines.joined(separator: "\n"))
    }

    private func presentSetup(_ result: String) {
        let alert = NSAlert()
        alert.messageText = "ai-touchbar 安装检查"
        alert.informativeText = result + "\n\n菜单栏可查看状态、用量和审批。Touch Bar 会自动显示双卡。\n\nCodex 审批还需在 ChatGPT 设置 → Hooks 中信任“等待 Touch Bar 审批”。Claude 请新建 Code 会话。\n\n无需 API Key；本应用不上传会话或审批数据。"
        alert.addButton(withTitle: "开始使用")
        alert.addButton(withTitle: "打开使用说明")
        if LoginStartup.status == .requiresApproval { alert.addButton(withTitle: "允许登录自启动") }
        let answer = alert.runModal()
        if answer == .alertSecondButtonReturn {
            if let url = Bundle.main.url(forResource: "使用说明", withExtension: "html") { NSWorkspace.shared.open(url) }
        } else if answer == .alertThirdButtonReturn { SMAppService.openSystemSettingsLoginItems() }
    }

    @objc private func showSetup() { presentSetup(LoginStartup.description) }
    @objc private func repairSetup() { presentSetup(HookInstaller().apply().joined(separator: "\n")) }
    @objc private func toggleLogin() {
        if LoginStartup.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return
        }
        do { try LoginStartup.setEnabled(LoginStartup.status != .enabled) }
        catch {
            let alert = NSAlert()
            alert.messageText = "无法更改登录启动项"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        updateViews()
    }

    @objc private func removeSetup() {
        let alert = NSAlert()
        alert.messageText = "移除本应用的配置？"
        alert.informativeText = "将关闭登录自启动并移除本应用的 GPT / Claude Hooks，保留其他配置和会话。随后可将 App 移到废纸篓。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "移除并退出")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        var errors = [String]()
        for agent in Agent.allCases {
            do { _ = try HookInstaller().update(agent, remove: true) }
            catch { errors.append(error.localizedDescription) }
        }
        do { try LoginStartup.setEnabled(false) } catch { errors.append(error.localizedDescription) }
        if !errors.isEmpty {
            alert.messageText = "部分配置未能移除"
            alert.informativeText = errors.joined(separator: "\n")
            alert.runModal()
            return
        }
        UserDefaults.standard.removeObject(forKey: "setupCompletedV1")
        UserDefaults.standard.removeObject(forKey: "setupCompletedAiTouchbarV1")
        NSApp.terminate(nil)
    }

    private func isPreviewingWork(_ agent: Agent) -> Bool {
        (workingPreview[agent] ?? 0) > ProcessInfo.processInfo.systemUptime
    }

    private func enqueueDemo(for agent: Agent) {
        guard currentRequest(for: agent) == nil, let request = ApprovalRequest.demo(for: agent) else { return }
        enqueue(request, present: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(request.remaining)) { [weak self] in
            self?.remove(request.id)
        }
    }

    @objc private func demo() {
        workingPreview.removeAll()
        for agent in Agent.allCases { enqueueDemo(for: agent) }
        showBar()
    }

    @objc private func previewWork() {
        requests.removeAll { $0.isDemo }
        decisionFeedback.removeAll()
        let until = ProcessInfo.processInfo.systemUptime + 180
        for agent in Agent.allCases where currentRequest(for: agent) == nil {
            workingPreview[agent] = until
        }
        updateViews()
        showBar()
    }
}
