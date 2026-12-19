import AppKit

// Generate a native multi-resolution icon using Core Graphics.
func drawIcon(_ size: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let mask = CGPath(roundedRect: rect, cornerWidth: 188, cornerHeight: 188, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: .init(width: 0, height: -12), blur: 29, color: CGColor(gray: 0, alpha: 0.28))
    ctx.addPath(mask)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(mask)
    ctx.clip()
    let rgb = CGColorSpaceCreateDeviceRGB()
    let top = CGColor(red: 0.09, green: 0.27, blue: 0.64, alpha: 1)
    let bottom = CGColor(red: 0.018, green: 0.045, blue: 0.15, alpha: 1)
    ctx.drawLinearGradient(CGGradient(colorsSpace: rgb, colors: [top, bottom] as CFArray, locations: nil)!,
                           start: .init(x: 350, y: 930), end: .init(x: 640, y: 100),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.addPath(mask)
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.24))
    ctx.setLineWidth(10)
    ctx.strokePath()
    if size >= 64 {
        for x in stride(from: 212, through: 812, by: 100) {
            ctx.move(to: .init(x: x, y: 100))
            ctx.addLine(to: .init(x: x, y: 924))
            ctx.move(to: .init(x: 100, y: x))
            ctx.addLine(to: .init(x: 924, y: x))
        }
        ctx.setLineWidth(2)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.09))
        ctx.strokePath()
    }
    let wave = CGMutablePath()
    wave.addLines(between: [CGPoint(x: 201, y: 493), CGPoint(x: 338, y: 493),
                            CGPoint(x: 432, y: 760), CGPoint(x: 553, y: 270),
                            CGPoint(x: 650, y: 601), CGPoint(x: 702, y: 493), CGPoint(x: 823, y: 493)])
    let stroke = wave.copy(strokingWithWidth: size <= 32 ? 80 : 64, lineCap: .round, lineJoin: .round, miterLimit: 1)
    let cyan = CGColor(red: 0.17, green: 0.93, blue: 1, alpha: 1)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 50, color: cyan.copy(alpha: 0.55))
    ctx.setFillColor(cyan)
    ctx.addPath(stroke)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(stroke)
    ctx.clip()
    ctx.drawLinearGradient(CGGradient(colorsSpace: rgb, colors: [cyan, CGColor(gray: 1, alpha: 1)] as CFArray, locations: nil)!,
                           start: .init(x: 500, y: 300), end: .init(x: 500, y: 690),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    return bitmap.representation(using: .png, properties: [:])!
}

for dimension in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        try drawIcon(dimension * scale).write(to: URL(fileURLWithPath:
            ".build/Pulse.iconset/icon_\(dimension)x\(dimension)\(suffix).png"))
    }
}
