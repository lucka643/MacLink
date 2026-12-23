import AppKit

// Render the overlapping laptops and radio waves at each native icon resolution.
let folder = URL(fileURLWithPath: ".build/MacLink.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
func icon(pixels: Int) -> Data {
  let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
    bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
  let ctx = NSGraphicsContext.current!.cgContext
  let scale = CGFloat(pixels) / 1024
  ctx.scaleBy(x: scale, y: scale)
  func c(_ n: Int) -> NSColor {
    NSColor(
      srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255,
      blue: CGFloat(n & 255) / 255, alpha: 1)
  }
  func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
  }
  func ramp(_ p: NSBezierPath, _ colors: [Int], _ angle: CGFloat) {
    NSGradient(colors: colors.map(c))!.draw(in: p, angle: angle)
  }
  let tile = NSBezierPath()
  tile.move(to: NSPoint(x: 512, y: 100))
  for i in 0..<4 {
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
      var u = x - 512
      var v = y - 512
      for _ in 0..<i { (u, v) = (-v, u) }
      return NSPoint(x: u + 512, y: v + 512)
    }
    tile.line(to: point(637, 100))
    tile.curve(to: point(866, 158), controlPoint1: point(765, 100), controlPoint2: point(815, 107))
    tile.curve(to: point(924, 387), controlPoint1: point(917, 209), controlPoint2: point(924, 259))
    tile.line(to: point(924, 512))
  }
  tile.close()
  ctx.saveGState()
  ctx.setShadow(
    offset: CGSize(width: 0, height: -11 * scale), blur: 18 * scale,
    color: NSColor.black.withAlphaComponent(0.22).cgColor)
  NSColor.white.setFill()
  tile.fill()
  ctx.restoreGState()
  ramp(tile, [0xffffff, 0xf5f7fc, 0xe9edf6], -90)
  let small = pixels <= 32
  ctx.translateBy(x: 512, y: 512)
  let k: CGFloat = small ? 0.96 : 0.928
  ctx.scaleBy(x: k, y: k)
  ctx.translateBy(x: -523, y: -510)
  let cx: CGFloat = 598
  let rear = rect(223, 383, 442, 346, 59)
  let front = rect(376, 294, 444, 334, 57)
  let frontBase = rect(319, 291, 558, small ? 61 : 51, 25)
  let b = NSBezierPath()
  b.append(rear)
  b.append(rect(168, 383, 444, 51, 25))
  ramp(b, [0x00e2bc, 0x00b8ee], -66)
  let f = NSBezierPath()
  f.append(front)
  f.append(frontBase)
  ctx.saveGState()
  ctx.setBlendMode(.multiply)
  ramp(f, [0x218dff, 0x4256f9, 0x7133f3], -62)
  ctx.restoreGState()
  NSColor.white.set()
  let y: CGFloat = 390
  for radius: CGFloat in [76, 145] {
    let arc = NSBezierPath()
    arc.appendArc(withCenter: NSPoint(x: cx, y: y), radius: radius, startAngle: 42, endAngle: 138)
    arc.lineWidth = small ? 40 : 35
    arc.lineCapStyle = .round
    arc.stroke()
  }
  NSBezierPath(ovalIn: NSRect(x: cx - 24, y: y - 17, width: 48, height: 48)).fill()
  return bitmap.representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] {
  for factor in 1...2 {
    let suffix = factor == 1 ? "" : "@2x"
    let file = "icon_\(size)x\(size)\(suffix).png"
    try icon(pixels: size * factor).write(to: folder.appendingPathComponent(file))
  }
}
