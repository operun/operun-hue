import AppKit
import SwiftUI

let canvasSize: CGFloat = 1024
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyShape = RoundedRectangle(cornerRadius: 185.4, style: .continuous).path(in: body).cgPath
let gradient = CGGradient(
    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
    colors: [
        CGColor(srgbRed: 0.93, green: 0.40, blue: 0.09, alpha: 1),
        CGColor(srgbRed: 1.00, green: 0.77, blue: 0.29, alpha: 1),
    ] as CFArray,
    locations: [0, 1])!
let bulb = NSImage(systemSymbolName: "lightbulb.fill", accessibilityDescription: nil)!
    .withSymbolConfiguration(
        NSImage.SymbolConfiguration(pointSize: 400, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white])))!

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: swift make-icon.swift <output.iconset>\n".utf8))
    exit(1)
}
let iconset = URL(filePath: arguments[1])

func renderIcon(pixels: Int) -> Data {
    let scale = CGFloat(pixels) / canvasSize
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: scale, y: scale)

    context.saveGState()
    // Shadow offset and blur are in device pixels; the scale above does not apply to them.
    context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 20 * scale, color: CGColor(gray: 0, alpha: 0.3))
    context.addPath(bodyShape)
    context.setFillColor(CGColor(srgbRed: 0.93, green: 0.40, blue: 0.09, alpha: 1))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(bodyShape)
    context.clip()
    context.drawLinearGradient(
        gradient, start: CGPoint(x: 0, y: body.minY), end: CGPoint(x: 0, y: body.maxY), options: [])
    context.restoreGState()

    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    bulb.draw(in: CGRect(
        x: body.midX - bulb.size.width / 2, y: body.midY - bulb.size.height / 2,
        width: bulb.size.width, height: bulb.size.height))
    NSGraphicsContext.current = nil
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try renderIcon(pixels: size).write(to: iconset.appending(path: "icon_\(size)x\(size).png"))
    try renderIcon(pixels: size * 2).write(to: iconset.appending(path: "icon_\(size)x\(size)@2x.png"))
}
