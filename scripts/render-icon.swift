// SPDX-License-Identifier: GPL-3.0-or-later
//
// Renders an SVG with AppKit, used by scripts/make-icons.sh.
//   swift scripts/render-icon.swift png <input.svg> <output.png> <pixels>
//   swift scripts/render-icon.swift pdf <input.svg> <output.pdf> <points>

import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 5, let size = Double(arguments[4]),
    let image = NSImage(contentsOf: URL(fileURLWithPath: arguments[2]))
else {
    FileHandle.standardError.write(Data("usage: render-icon.swift png|pdf <in.svg> <out> <size>\n".utf8))
    exit(1)
}
let output = URL(fileURLWithPath: arguments[3])
let rect = NSRect(x: 0, y: 0, width: size, height: size)

switch arguments[1] {
case "png":
    guard
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)
    else { exit(1) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    image.draw(in: rect)
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using: .png, properties: [:])?.write(to: output)
case "pdf":
    var box = rect
    guard let context = CGContext(output as CFURL, mediaBox: &box, nil) else { exit(1) }
    context.beginPDFPage(nil)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    image.draw(in: rect)
    NSGraphicsContext.restoreGraphicsState()
    context.endPDFPage()
    context.closePDF()
default:
    exit(1)
}
