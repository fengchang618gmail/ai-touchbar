import AppKit

enum CardPhase: String {
    case idle, working, approval, done, failed

    var label: String {
        switch self {
        case .idle: return "待命"
        case .working: return "工作中"
        case .approval: return "等你审批"
        case .done: return "已完成"
        case .failed: return "已停止"
        }
    }

    var color: NSColor {
        switch self {
        case .working, .done: return NSColor(srgbRed: 0.54, green: 0.89, blue: 0.71, alpha: 1)
        case .approval: return NSColor(srgbRed: 1, green: 0.76, blue: 0.42, alpha: 1)
        case .failed: return NSColor(srgbRed: 1, green: 0.56, blue: 0.55, alpha: 1)
        case .idle: return NSColor(srgbRed: 0.69, green: 0.72, blue: 0.77, alpha: 1)
        }
    }
}

final class AgentCard {
    private struct Display: Equatable {
        let phase: CardPhase
        let caption: String
        let detail: String
        let today: String?
        let model: ModelIdentity?
    }

    private let agent: Agent
    private let tint: NSColor
    private let sprites: [String: NSImage]
    private var previous: Display?
    private var previousSummary: String?
    private var modelEpoch: TimeInterval?
    private var lastModel: ModelIdentity?
    private var modelViewport: CGFloat = 0
    private var lastOffset: CGFloat = -1
    private var lastMotion = false
    private var decisionVisible = false
    private(set) var modelLabel = "模型未知"
    private(set) var modelOverflows = false
    var needsMarquee: Bool {
        modelOverflows && !decisionVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    let item: NSButtonTouchBarItem
    private(set) lazy var decisionControl = NSSegmentedControl(
        labels: ["", "同意", "拒绝"], trackingMode: .selectOne, target: self, action: #selector(choose(_:))
    )
    private lazy var decisionItem = NSCustomTouchBarItem(identifier: .init("local.codex.touchbar.\(agent.rawValue).decision"))
    private(set) lazy var group = NSGroupTouchBarItem(identifier: .init("local.codex.touchbar.\(agent.rawValue).group"), items: [item])
    var onDecision: ((ApprovalDecision) -> Void)?
    var onClose: (() -> Void)?

    init(agent: Agent) {
        self.agent = agent
        if agent == .codex {
            tint = NSColor(srgbRed: 0.65, green: 0.75, blue: 1, alpha: 1)
        } else {
            tint = NSColor(srgbRed: 1, green: 0.74, blue: 0.63, alpha: 1)
        }
        sprites = Dictionary(uniqueKeysWithValues: ["idle", "working", "approval", "done"].compactMap { key in
            guard let path = Bundle.main.url(forResource: "\(agent.rawValue)-\(key)", withExtension: "png"),
                  let image = NSImage(contentsOf: path) else { return nil }
            return (key, image)
        })
        let identifier = NSTouchBarItem.Identifier("local.codex.touchbar.\(agent.rawValue)")
        item = NSButtonTouchBarItem(identifier: identifier, image: NSImage(size: NSSize(width: 214, height: 27)),
                                   target: nil, action: nil)
        item.customizationLabel = "查看 \(agent.name)"
    }

    func configureDecisionControl() {
        decisionControl.controlSize = .small
        decisionControl.setWidth(140, forSegment: 0)
        decisionControl.setWidth(38, forSegment: 1)
        decisionControl.setWidth(38, forSegment: 2)
        decisionControl.setImageScaling(.scaleNone, forSegment: 0)
        decisionControl.allowedTouchTypes = [.direct]
        decisionControl.setAccessibilityLabel("\(agent.name) 审批")
        decisionItem.view = decisionControl
        group.groupTouchBar.templateItems = [item, decisionItem]
        group.customizationLabel = agent.name
    }

    func showDecision(for request: ApprovalRequest?) {
        if decisionVisible != (request != nil) { modelEpoch = ProcessInfo.processInfo.systemUptime }
        decisionVisible = request != nil
        let identifiers = [request == nil ? item.identifier : decisionItem.identifier]
        if group.groupTouchBar.defaultItemIdentifiers != identifiers {
            group.groupTouchBar.defaultItemIdentifiers = identifiers
        }
        guard let request else { return }
        let key = "\(request.id) \(request.remaining)"
        guard key != previousSummary else { return }
        previousSummary = key
        let subtitle = "\(request.isDemo ? "演示" : request.tool) · \(request.remaining)s"
        let name = attributed(agent.name, color: tint, size: 10, weight: .bold)
        let status = attributed(subtitle, color: CardPhase.approval.color, size: 9, weight: .medium)
        let detail = attributed(request.summary, color: NSColor(white: 0.87, alpha: 1), size: 9, weight: .medium)
        let image = NSImage(size: NSSize(width: 116, height: 25), flipped: false) { [sprite = sprites["approval"]] rect in
            if let sprite {
                let scale = min(21 / sprite.size.width, 19 / sprite.size.height)
                let width = sprite.size.width * scale
                let height = sprite.size.height * scale
                sprite.draw(in: NSRect(x: (22 - width) / 2, y: (25 - height) / 2, width: width, height: height))
            }
            name.draw(at: NSPoint(x: 26, y: 13))
            status.draw(at: NSPoint(x: 26 + ceil(name.size().width) + 5, y: 13))
            detail.draw(with: NSRect(x: 26, y: 0, width: rect.width - 26, height: 12),
                        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            return true
        }
        image.isTemplate = false
        decisionControl.setImage(image, forSegment: 0)
    }

    @objc private func choose(_ control: NSSegmentedControl) {
        let selection = control.selectedSegment
        control.selectedSegment = -1
        switch selection {
        case 0: onClose?()
        case 1: onDecision?(.allow)
        case 2: onDecision?(.deny)
        default: break
        }
    }

    func render(phase: CardPhase, caption: String, detail: String, today: String? = nil,
                model: ModelIdentity? = nil, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let display = Display(phase: phase, caption: caption, detail: detail, today: today, model: model)
        guard display != previous else { return }
        if modelEpoch == nil || lastModel != model { modelEpoch = now; lastModel = model }
        previous = display
        item.bezelColor = phase == .approval
            ? NSColor(srgbRed: 0.23, green: 0.15, blue: 0.07, alpha: 1)
            : tint.blended(withFraction: 0.87, of: .black)
        item.customizationLabel = "\(agent.name) · \(caption)。\(detail)" + (today.map { "。" + $0 } ?? "")
            + "。模型 " + (model?.fullName ?? "未知")
        draw(display, at: now, force: true)
    }

    func resetMarquee() { modelEpoch = ProcessInfo.processInfo.systemUptime }

    func animate(at now: TimeInterval, allowMotion: Bool? = nil) {
        guard let previous else { return }
        draw(previous, at: now, force: false, allowMotion: allowMotion)
    }

    private func draw(_ display: Display, at now: TimeInterval, force: Bool, allowMotion: Bool? = nil) {
        let phase = display.phase
        let sprite = sprites[phase.rawValue] ?? sprites["idle"]
        let name = attributed(agent.name, color: tint, size: 11, weight: .bold)
        let heading = attributed(display.caption, color: phase.color, size: 9, weight: .semibold)
        let todayText = display.today.map { attributed($0, color: NSColor(white: 0.92, alpha: 1), size: 8.5, weight: .semibold) }
        let detailColor = phase == .approval ? tint : NSColor(white: 0.81, alpha: 1)
        let regularText = attributed(display.detail, color: detailColor, size: 9, weight: .medium)
        let text = regularText.size().width > 117
            ? attributed(display.detail, color: detailColor, size: 8.5, weight: .medium) : regularText
        let width: CGFloat = 214
        let columnWidth = min(76, max(48, width - 37 - min(117, ceil(text.size().width)) - 6))
        if abs(columnWidth - modelViewport) > 4 { modelEpoch = now }
        modelViewport = columnWidth
        let measure: (String) -> Double = { Double(self.attributed($0, color: .white, size: 8.5, weight: .medium).size().width) }
        modelLabel = display.model?.fitted(to: Double(columnWidth), measure: measure) ?? "模型未知"
        let modelText = attributed(modelLabel, color: NSColor(white: 0.77, alpha: 1), size: 8.5, weight: .medium)
        modelOverflows = ceil(modelText.size().width) > columnWidth
        let motion = (allowMotion ?? !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) && !decisionVisible
        let offset = motion ? CGFloat(ModelMarquee.offset(elapsed: now - (modelEpoch ?? now),
            textWidth: Double(ceil(modelText.size().width)), viewportWidth: Double(columnWidth))) : 0
        guard force || abs(offset - lastOffset) > 0.1 || lastMotion != motion else { return }
        lastOffset = offset
        lastMotion = motion
        let overflows = modelOverflows
        let image = NSImage(size: NSSize(width: width, height: 27), flipped: false) { rect in
            if let sprite, sprite.size.width > 0, sprite.size.height > 0 {
                let scale = min(28 / sprite.size.width, 24 / sprite.size.height)
                let size = NSSize(width: sprite.size.width * scale, height: sprite.size.height * scale)
                sprite.draw(in: NSRect(x: 16 - size.width / 2, y: (rect.height - size.height) / 2,
                                      width: size.width, height: size.height))
            }
            name.draw(at: NSPoint(x: 37, y: 13))
            let dotX = 37 + ceil(name.size().width) + 7
            phase.color.setFill()
            NSBezierPath(ovalIn: NSRect(x: dotX, y: 18, width: 4, height: 4)).fill()
            let todayX = todayText.map { rect.width - ceil($0.size().width) - 1 } ?? rect.width
            heading.draw(with: NSRect(x: dotX + 8, y: 13, width: max(0, todayX - dotX - 12), height: 14),
                         options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin])
            todayText?.draw(at: NSPoint(x: todayX, y: 14))
            let modelRect = NSRect(x: rect.width - columnWidth, y: 0, width: columnWidth, height: 12)
            text.draw(with: NSRect(x: 37, y: 0, width: modelRect.minX - 43, height: 13),
                      options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin])
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: modelRect).addClip()
            if overflows {
                if motion { modelText.draw(at: NSPoint(x: modelRect.minX - offset, y: 0)) }
                else { modelText.draw(with: modelRect, options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin]) }
            } else {
                modelText.draw(at: NSPoint(x: modelRect.maxX - ceil(modelText.size().width), y: 0))
            }
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        image.isTemplate = false
        item.image = image
    }

    private func attributed(_ value: String, color: NSColor, size: CGFloat, weight: NSFont.Weight) -> NSAttributedString {
        NSAttributedString(string: value, attributes: [
            .foregroundColor: color, .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        ])
    }
}
