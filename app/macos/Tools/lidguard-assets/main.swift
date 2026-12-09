import Foundation
import LidguardKit

// lidguard-assets OUT_DIR: the app icon's asset-catalogue sizes (16 and 32 px hand-hinted) and every glyph frame as SVG,
// drawn from the same geometry the app draws with, so the build never ships a stale picture.
let args = CommandLine.arguments
guard args.count == 2 else {
    FileHandle.standardError.write(Data("usage: lidguard-assets OUT_DIR\n".utf8))
    exit(64)
}
let out = URL(fileURLWithPath: args[1])
let iconset = out.appendingPathComponent("AppIcon.appiconset")
let glyphs = out.appendingPathComponent("glyphs")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: glyphs, withIntermediateDirectories: true)

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = points * scale
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        guard let png = AppIconDrawing.png(pixels: px, options: AppIconDrawing.Options(hinted: px <= 32)) else { exit(1) }
        try png.write(to: iconset.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: iconset.appendingPathComponent("Contents.json"))

for kind in GlyphKind.allCases {
    for frame in 0..<Glyph.frameCount(kind) {
        let spec = GlyphSpec(kind: kind, fill: kind == .timer ? 7.0 / 8 : 1, frame: frame)
        let name = frame == 0 ? kind.rawValue : "\(kind.rawValue).\(frame + 1)"
        try Glyph.svg(spec).write(to: glyphs.appendingPathComponent("\(name).svg"), atomically: true, encoding: .utf8)
    }
}
print("assets written to \(out.path)")
