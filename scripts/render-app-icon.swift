#!/usr/bin/env swift
// Draws the PNGs in both apps' AppIcon.appiconset from AppIcon.icon, the layered Liquid Glass icon.
//
// Xcode 26 and later build the Mac icon from AppIcon.icon and ignore its PNGs. Xcode 16 can't
// read it, and uses the PNGs instead. The iPhone and iPad app always uses its PNG. Run this after changing AppIcon.icon:
//
//     swift scripts/render-app-icon.swift
//
// Needs Xcode 26 or later, for Icon Composer's command line tool.

import AppKit

func run(_ tool: String, _ arguments: [String]) throws -> String {
    let process = Process(), output = Pipe()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardOutput = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fatalError("\(tool) failed") }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("macOS/Resources")
let iconset = resources.appendingPathComponent("Assets.xcassets/AppIcon.appiconset")
let developer = URL(fileURLWithPath: try run("/usr/bin/xcode-select", ["-p"]))
let ictool = developer.deletingLastPathComponent()
    .appendingPathComponent("Applications/Icon Composer.app/Contents/Executables/ictool").path
let artwork = FileManager.default.temporaryDirectory.appendingPathComponent("CapriIcon-\(UUID().uuidString).png")
defer { try? FileManager.default.removeItem(at: artwork) }

for pixels in [16, 32, 64, 128, 256, 512, 1024] {
    // Icons before macOS 26 leave a margin around the shape, for the shadow.
    let size = CGFloat(pixels)
    let shape = (size * (pixels <= 32 ? 0.875 : 824.0 / 1024.0)).rounded()
    _ = try run(ictool, [
        resources.appendingPathComponent("AppIcon.icon").path, "--export-image", "--output-file", artwork.path,
        "--platform", "macOS", "--rendition", "Default",
        "--width", "\(Int(shape))", "--height", "\(Int(shape))", "--scale", "1",
    ])
    guard let image = NSImage(contentsOf: artwork)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fatalError("Can't draw") }
    context.setShadow(offset: CGSize(width: 0, height: -size * 0.01), blur: size * 0.024,
                      color: CGColor(gray: 0, alpha: 0.35))
    let margin = ((size - shape) / 2).rounded(.down)
    context.draw(image, in: CGRect(x: margin, y: margin, width: shape, height: shape))
    let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: iconset.appendingPathComponent("icon-\(pixels).png"))
}
print("Wrote \(iconset.path)")

// iOS wants a full square and rounds the corners itself, so fill the see-through ones with the
// color just inside the edge.
let side = 1024
let mobile = resources.deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("iOS/Assets.xcassets/AppIcon.appiconset/icon-1024.png")
_ = try run(ictool, [
    resources.appendingPathComponent("AppIcon.icon").path, "--export-image", "--output-file", artwork.path,
    "--platform", "iOS", "--rendition", "Default", "--width", "\(side)", "--height", "\(side)", "--scale", "1",
])
func canvas(_ alpha: CGImageAlphaInfo) -> CGContext {
    CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue)!
}
let square = CGRect(x: 0, y: 0, width: side, height: side)
let filled = canvas(.premultipliedLast), opaque = canvas(.noneSkipLast)
filled.draw(NSImage(contentsOf: artwork)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!, in: square)
let pixels = filled.data!.bindMemory(to: UInt32.self, capacity: side * side)
for y in 0..<side {
    let row = pixels + y * side
    let solid = (0..<side).filter { row[$0] >> 24 == 255 }
    guard let first = solid.first, let last = solid.last else { continue }
    for x in 0..<side where x < first || x > last { row[x] = row[x < first ? first + 24 : last - 24] }
}
opaque.draw(filled.makeImage()!, in: square)
try NSBitmapImageRep(cgImage: opaque.makeImage()!).representation(using: .png, properties: [:])!.write(to: mobile)
print("Wrote \(mobile.path)")
