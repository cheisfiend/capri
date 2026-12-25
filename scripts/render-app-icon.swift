#!/usr/bin/env swift
// Draws the PNGs in AppIcon.appiconset from AppIcon.icon, the layered Liquid Glass icon.
//
// Xcode 26 and later build the app icon from AppIcon.icon and ignore these PNGs. Xcode 16 can't
// read it, and uses the PNGs instead. Run this after changing AppIcon.icon:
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
