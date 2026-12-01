import AppKit
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for size in [16, 32, 64, 128, 256, 512, 1024] {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    let n = CGFloat(size)
    NSColor(srgbRed: 0.08, green: 0.10, blue: 0.16, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: n*0.04, y:n*0.04, width:n*0.92, height:n*0.92), xRadius:n*0.21,yRadius:n*0.21).fill()
    for (x, color) in [(0.18, NSColor.systemBlue), (0.55, NSColor.systemOrange)] {
        color.setFill()
        NSBezierPath(roundedRect:NSRect(x:n*x,y:n*0.30,width:n*0.27,height:n*0.40),xRadius:n*0.07,yRadius:n*0.07).fill()
        NSColor.white.setFill()
        for eye in [0.065,0.175] {
            NSBezierPath(ovalIn:NSRect(x:n*(x+eye),y:n*0.49,width:n*0.035,height:n*0.05)).fill()
        }
    }
    image.unlockFocus()
    let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
    try bitmap.representation(using: .png, properties: [:])!.write(to:directory.appendingPathComponent("\(size).png"))
}
