// Documentation renderer: uses production controls without operating the running app.
import AppKit
import ImageIO
import UniformTypeIdentifiers

_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)
NSApp.appearance = NSAppearance(named: .darkAqua)
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let live = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))) as! [String: [String: Any]]
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

// Drop PNG metadata chunks while preserving the encoded pixels and their color profile.
func withoutPNGMetadata(_ data: Data) -> Data {
    var result = Data(data.prefix(8))
    var index = 8
    while index + 12 <= data.count {
        let length = data[index..<(index + 4)].reduce(0) { ($0 << 8) | Int($1) }
        let end = index + length + 12
        precondition(end <= data.count)
        let type = String(data: data[(index + 4)..<(index + 8)], encoding: .ascii) ?? ""
        if !["eXIf", "iTXt", "tEXt", "zTXt"].contains(type) { result.append(data[index..<end]) }
        index = end
    }
    return result
}
func bitmap(_ image: NSImage) -> Data {
    let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, rep.cgImage!, nil)
    precondition(CGImageDestinationFinalize(destination))
    return withoutPNGMetadata(data as Data)
}
func bar(_ cards: [AgentCard], expanded: Bool = false) -> Data {
    let image = NSImage(size: NSSize(width: 448, height: 35))
    image.lockFocus()
    NSColor.black.setFill()
    NSRect(x: 0, y: 0, width: 448, height: 35).fill()
    for (index, card) in cards.enumerated() {
        let x = 6 + CGFloat(index) * 224
        if expanded {
            let view = card.decisionControl
            view.appearance = NSAppearance(named: .darkAqua)
            view.frame = NSRect(x: 0, y: 0, width: 216, height: 27)
            view.layoutSubtreeIfNeeded()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                let capture = NSImage(size: view.bounds.size)
                capture.addRepresentation(rep)
                capture.draw(in: NSRect(x: x, y: 4, width: 216, height: 27))
            }
        } else {
            card.item.image?.draw(in: NSRect(x: x, y: 4, width: 214, height: 27))
        }
    }
    image.unlockFocus()
    return bitmap(image)
}
func card(_ agent: Agent, phase: CardPhase, detail: String, today: String, model: ModelIdentity?, caption: String? = nil) -> AgentCard {
    let card = AgentCard(agent: agent)
    card.configureDecisionControl()
    card.render(phase: phase, caption: caption ?? phase.label, detail: detail, today: today, model: model, now: 0)
    card.animate(at: 0, allowMotion: true)
    return card
}
let status = Agent.allCases.map { agent -> AgentCard in
    let row = live[agent.rawValue] ?? [:]
    let identity = (row["model"] as? String).flatMap { ModelIdentity(id: $0, effort: row["modelEffort"] as? String) }
    return card(agent, phase: (row["phase"] as? String).flatMap(CardPhase.init(rawValue:)) ?? .idle,
                detail: row["remaining"] as? String ?? "余量未知", today: row["today"] as? String ?? "今日 —M", model: identity)
}
try bar(status).write(to: output.appendingPathComponent("status-v1.0.6.png"))

let demoModels = [ModelIdentity(id: "gpt-6.1-sol", effort: "high"), ModelIdentity(id: "claude-sonnet-5", effort: "high")]
let approval = Agent.allCases.enumerated().map { index, agent in
    card(agent, phase: .approval, detail: "点按处理审批  ›", today: index == 0 ? "今日 12.34M" : "今日 1.23M", model: demoModels[index], caption: "审批演示")
}
try bar(approval).write(to: output.appendingPathComponent("approval-waiting-v1.0.6.png"))
for (agent, card) in zip(Agent.allCases, approval) { card.showDecision(for: ApprovalRequest.demo(for: agent)) }
try bar(approval, expanded: true).write(to: output.appendingPathComponent("approval-actions-v1.0.6.png"))

let scrolling = Agent.allCases.enumerated().map { index, agent in
    card(agent, phase: .working, detail: index == 0 ? "剩余 5h85% / 7d25%" : "余量未知", today: "今日 12.34M",
         model: ModelIdentity(id: "research-long-context-model-preview"))
}
let frames = output.appendingPathComponent("scroll-frames")
try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
let initial = bar(scrolling)
var frameCount = 0
for index in 0...600 {
    let elapsed = Double(index) / 10
    for item in scrolling { item.animate(at: elapsed, allowMotion: true) }
    let data = bar(scrolling)
    if index > 50 && data == initial { break }
    try data.write(to: frames.appendingPathComponent(String(format: "%04d.png", index)))
    frameCount += 1
}
print("Native documentation images written; scroll frames: \(frameCount)")

// Merge identical pause frames; keep the production marquee timing in a compact GIF.
var runs: [(data: Data, duration: Double)] = []
for index in 0..<frameCount {
    let data = try Data(contentsOf: frames.appendingPathComponent(String(format: "%04d.png", index)))
    if let last = runs.last, last.data == data { runs[runs.count - 1].duration += 0.1 }
    else { runs.append((data, 0.1)) }
}
let gif = output.appendingPathComponent("model-scroll-v1.0.6.gif")
let destination = CGImageDestinationCreateWithURL(gif as CFURL, UTType.gif.identifier as CFString, runs.count, nil)!
CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for run in runs {
    let source = CGImageSourceCreateWithData(run.data as CFData, nil)!
    let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
    CGImageDestinationAddImage(destination, image, [kCGImagePropertyGIFDictionary: [
        kCGImagePropertyGIFDelayTime: run.duration, kCGImagePropertyGIFUnclampedDelayTime: run.duration
    ]] as CFDictionary)
}
precondition(CGImageDestinationFinalize(destination))
print("Animated model preview exported; unique frames: \(runs.count)")
