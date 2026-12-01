// Export the restored state artwork without redrawing or changing its pixels.
// See Artwork/README.md for provenance and third-party artwork notices.
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: swift scripts/sprites.swift OUTPUT_DIRECTORY\n", stderr)
    exit(64)
}
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let source = root.appendingPathComponent("Artwork/mascots")
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for agent in ["codex", "claude"] {
    for state in ["idle", "working", "approval", "done"] {
        let name = "\(agent)-\(state).png"
        let data = try Data(contentsOf: source.appendingPathComponent(name))
        try data.write(to: output.appendingPathComponent(name), options: .atomic)
    }
}
print("Exported 8 restored state sprites.")
