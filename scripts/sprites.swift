// Original project artwork. No assets extracted from proprietary app bundles.
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for agent in ["codex", "claude"] {
    for state in ["idle", "working", "approval", "done"] {
        let image = NSImage(size: NSSize(width:64,height:64))
        image.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .none
        let blue = NSColor(srgbRed:0.22,green:0.52,blue:1,alpha:1)
        let orange = NSColor(srgbRed:1,green:0.48,blue:0.30,alpha:1)
        let body = agent == "codex" ? blue : orange
        func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ color:NSColor) {
            color.setFill(); NSBezierPath(rect:NSRect(x:x,y:y,width:w,height:h)).fill()
        }
        let working = state == "working"
        if agent == "codex" {
            body.setFill()
            NSBezierPath(roundedRect:NSRect(x:13,y:27,width:38,height:29),xRadius:7,yRadius:7).fill()
            box(29,56,6,5,body);box(24,61,16,3,body)
            box(20,13,24,12,body);box(19,3,9,8,body);box(36,3,9,8,body)
            box(9,working ? 24:15,8,12,body);box(47,working ? 28:15,8,12,body)
            box(19,34,26,15,NSColor(srgbRed:0.05,green:0.14,blue:0.31,alpha:1))
            box(25,39,4,state == "done" ? 2:5,.white);box(36,39,4,state == "done" ? 2:5,.white)
            box(27,18,10,3,.white)
        } else {
            box(14,24,36,24,body);box(18,48,28,5,body)
            for x:CGFloat in [16,26,36,46] { box(x,12,4,13,body) }
            box(6,working ? 36:28,9,9,body);box(2,working ? 43:35,5,10,body)
            box(49,working ? 39:28,9,9,body);box(57,working ? 46:35,5,10,body)
            box(21,43,5,7,.black);box(39,43,5,7,.black)
            box(21,48,2,2,.white);box(39,48,2,2,.white)
            if state == "done" { box(27,31,10,3,.black) }
        }
        if state == "approval" {
            box(53,50,4,10,.systemYellow);box(53,44,4,3,.systemYellow)
        } else if state == "done" {
            box(53,51,3,6,.systemGreen);box(56,55,3,6,.systemGreen)
        }
        image.unlockFocus()
        let bitmap = NSBitmapImageRep(data:image.tiffRepresentation!)!
        try bitmap.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent("\(agent)-\(state).png"))
    }
}
