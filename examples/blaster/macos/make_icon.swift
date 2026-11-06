// アプリのアイコン（1024px の PNG）を描く: swift make_icon.swift out.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let rep = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let g = NSGraphicsContext.current!.cgContext

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
  CGColor(
    red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
    blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

// 角丸の下地（macOS のアイコンの大きさに合わせて余白をとる）
let inset: CGFloat = 100
let plate = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let platePath = CGPath(roundedRect: plate, cornerWidth: 185, cornerHeight: 185, transform: nil)
g.saveGState()
g.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: color(0x000000, 0.45))
g.addPath(platePath)
g.setFillColor(color(0x070914))
g.fillPath()
g.restoreGState()

g.saveGState()
g.addPath(platePath)
g.clip()
let space = CGColorSpaceCreateDeviceRGB()
let bg = CGGradient(colorsSpace: space, colors: [color(0x1a1446), color(0x070914)] as CFArray, locations: [0, 1])!
g.drawRadialGradient(
  bg, startCenter: CGPoint(x: 512, y: 640), startRadius: 0, endCenter: CGPoint(x: 512, y: 560), endRadius: 560,
  options: [.drawsAfterEndLocation])

// 星
var seed: UInt64 = 7
func rnd() -> CGFloat {
  seed = seed &* 6364136223846793005 &+ 1442695040888963407
  return CGFloat(seed >> 33) / CGFloat(1 << 31)
}
for _ in 0..<70 {
  let r = rnd() * 3.5 + 1
  g.setFillColor(color(0xe8ecff, rnd() * 0.6 + 0.2))
  g.fillEllipse(in: CGRect(x: inset + rnd() * plate.width, y: inset + rnd() * plate.height, width: r, height: r))
}

func glow(_ c: CGColor, _ blur: CGFloat) { g.setShadow(offset: .zero, blur: blur, color: c) }

// 3 方向の弾（FEVER）
let shots: [(CGFloat, UInt32)] = [(-0.32, 0xff3df2), (0, 0xffe14d), (0.32, 0xff3df2)]
for (angle, hex) in shots {
  g.saveGState()
  g.translateBy(x: 512, y: 470)
  g.rotate(by: -angle)
  glow(color(hex), 40)
  g.setFillColor(color(hex))
  for i in 0..<3 {
    let y = 170 + CGFloat(i) * 120
    let w: CGFloat = 30 - CGFloat(i) * 6
    let path = CGPath(
      roundedRect: CGRect(x: -w / 2, y: y, width: w, height: 80 - CGFloat(i) * 12), cornerWidth: w / 2,
      cornerHeight: w / 2, transform: nil)
    g.addPath(path)
    g.fillPath()
  }
  g.restoreGState()
}

// 砲台（AKey のキーをかたどった四角＋砲身）
g.saveGState()
glow(color(0x37f0ff), 50)
g.setFillColor(color(0x37f0ff))
let barrel = CGPath(roundedRect: CGRect(x: 486, y: 420, width: 52, height: 170), cornerWidth: 22, cornerHeight: 22, transform: nil)
g.addPath(barrel)
g.fillPath()
let body = CGPath(roundedRect: CGRect(x: 352, y: 250, width: 320, height: 210), cornerWidth: 60, cornerHeight: 60, transform: nil)
g.addPath(body)
g.fillPath()
g.restoreGState()
// キーの天面
g.setFillColor(color(0x0b1030))
g.addPath(CGPath(roundedRect: CGRect(x: 392, y: 290, width: 240, height: 130), cornerWidth: 38, cornerHeight: 38, transform: nil))
g.fillPath()
g.saveGState()
glow(color(0xffe14d), 30)
g.setFillColor(color(0xffe14d))
g.fillEllipse(in: CGRect(x: 487, y: 330, width: 50, height: 50))
g.restoreGState()

// 下の地面の線
g.setStrokeColor(color(0x37f0ff, 0.35))
g.setLineWidth(6)
g.setLineDash(phase: 0, lengths: [26, 22])
g.move(to: CGPoint(x: inset + 40, y: 205))
g.addLine(to: CGPoint(x: size - inset - 40, y: 205))
g.strokePath()
g.restoreGState()

// 縁
g.addPath(platePath)
g.setStrokeColor(color(0xffffff, 0.08))
g.setLineWidth(4)
g.strokePath()

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
