import AppKit
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.current = context
        let factor = CGFloat(pixels) / 1024
        context.cgContext.scaleBy(x: factor, y: factor)
        let shape = NSBezierPath(roundedRect: NSRect(x: 75,y: 75,width: 874,height: 874), xRadius: 210, yRadius: 210)
        NSGradient(starting: NSColor(srgbRed: 0.19,green: 0.22,blue: 0.23,alpha: 1),
                   ending: NSColor(srgbRed: 0.015,green: 0.02,blue: 0.04,alpha: 1))!.draw(in: shape, angle: -85)
        NSColor(white: 0.03, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 184,y: 404,width: 656,height: 222), xRadius: 111, yRadius: 111).fill()
        let mint = NSColor(srgbRed: 0.39, green: 0.98, blue: 0.79, alpha: 1)
        mint.setFill()
        for (n, h) in [46, 100, 146, 84, 42].enumerated() {
            NSBezierPath(roundedRect: NSRect(x: 277 + n * 48,y: 515 - h / 2,width: 26,height: h),
                         xRadius: 13,yRadius: 13).fill()
        }
        NSBezierPath(ovalIn: NSRect(x: 638,y: 460,width: 110,height: 110)).fill()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
    }
}
