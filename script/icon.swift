import AppKit

// Render the laptop and radio waves at each native icon resolution.
let folder = URL(fileURLWithPath: ".build/MacLink.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
func icon(pixels: Int) -> Data {
  let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
  let scale = CGFloat(pixels) / 1024
  NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)
  func color(_ rgb: Int) -> NSColor {
    NSColor(
      srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
      blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }
  func round(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
  }
  let tile = round(100, 100, 824, 824, 188)
  NSGraphicsContext.saveGraphicsState()
  let shadow = NSShadow()
  shadow.shadowColor = NSColor.black.withAlphaComponent(0.26)
  shadow.shadowOffset = NSSize(width: 0, height: -11 * scale)
  shadow.shadowBlurRadius = 18 * scale
  shadow.set()
  color(0x2058dc).setFill()
  tile.fill()
  NSGraphicsContext.restoreGraphicsState()
  NSGradient(colors: [color(0x47d6ff), color(0x1188fa), color(0x2342c9)])!.draw(
    in: tile, angle: -75)
  NSColor.white.withAlphaComponent(0.27).setStroke()
  tile.lineWidth = 4
  tile.stroke()
  let small = pixels <= 32
  let g = NSGraphicsContext.current!.cgContext
  func laptop(x: CGFloat, y: CGFloat, width: CGFloat, back: Bool) {
    g.saveGState()
    defer { g.restoreGState() }
    g.translateBy(x: x, y: y)
    g.scaleBy(x: width / 600, y: width / 600)
    let base = NSBezierPath()
    base.move(to: NSPoint(x: 68, y: 72))
    base.line(to: NSPoint(x: 532, y: 72))
    base.line(to: NSPoint(x: 600, y: 23))
    base.curve(
      to: NSPoint(x: 558, y: 0), controlPoint1: NSPoint(x: 598, y: 4),
      controlPoint2: NSPoint(x: 576, y: 0))
    base.line(to: NSPoint(x: 42, y: 0))
    base.curve(
      to: NSPoint(x: 0, y: 23), controlPoint1: NSPoint(x: 24, y: 0),
      controlPoint2: NSPoint(x: 2, y: 4))
    base.close()
    let frame = round(62, 47, 476, 342, 40)
    g.saveGState()
    g.setShadow(
      offset: CGSize(width: 0, height: -8 * scale), blur: scale * 18,
      color: color(0x0c3197).withAlphaComponent(0.65).cgColor)
    NSColor.white.setFill()
    frame.fill()
    base.fill()
    g.restoreGState()
    NSGradient(colors: [color(0xffffff), color(0xd2e6ff)])!.draw(in: frame, angle: -95)
    let border: CGFloat = small ? 46 : 29
    let screen = round(62 + border, 47 + border, 476 - border * 2, 342 - border * 2, 16)
    let palette = back ? [0x1548c5, 0x0ebdec, 0x83f8ff] : [0x191e80, 0x1541c9, 0x1286fa]
    NSGradient(colors: palette.map(color))!.draw(in: screen, angle: 60)
    NSGradient(colors: [color(0xffffff), color(0xd8edff), color(0x86a3d2)])!.draw(
      in: base, angle: -90)
    if !small {
      color(0x98b2d6).setFill()
      round(235, 24, 130, 18, 8).fill()
    }
    if back { return }
    NSColor.white.set()
    for radius in [CGFloat(85), 160] {
      let arc = NSBezierPath()
      arc.appendArc(
        withCenter: NSPoint(x: 300, y: 142), radius: radius, startAngle: 43, endAngle: 137)
      arc.lineWidth = small ? 44 : 36
      arc.lineCapStyle = .round
      arc.stroke()
    }
    NSBezierPath(ovalIn: NSRect(x: 272, y: 127, width: 56, height: 56)).fill()
  }
  laptop(x: 148, y: 421, width: 552, back: true)
  laptop(x: 317, y: 236, width: 566, back: false)
  return bitmap.representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] {
  for factor in 1...2 {
    let suffix = factor == 1 ? "" : "@2x"
    let file = "icon_\(size)x\(size)\(suffix).png"
    try icon(pixels: size * factor).write(to: folder.appendingPathComponent(file))
  }
}
