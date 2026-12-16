// Dessine l'icône de Petrel : un pétrel en vol plané au-dessus d'une vague. Dessin original.
// Usage : swift scripts/icon.swift sortie.png
import AppKit

let size = 1024.0
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(
  data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: space,
  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(
    colorSpace: space,
    components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, alpha])!
}

func gradient(_ stops: [CGColor]) -> CGGradient {
  CGGradient(colorsSpace: space, colors: stops as CFArray, locations: nil)!
}

// Le carré arrondi des icônes macOS : 824 points au centre d'une toile de 1024.
let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
let squircle = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
context.addPath(squircle)
context.setFillColor(color(0x10213f))
context.fillPath()
context.restoreGState()

context.addPath(squircle)
context.clip()
// Ciel : du bleu nuit en haut à un bleu lagune à l'horizon.
context.drawLinearGradient(
  gradient([color(0x0f1b38), color(0x1d4f7c), color(0x3fa7b8)]),
  start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
// Soleil pâle derrière l'oiseau.
context.drawRadialGradient(
  gradient([color(0xfff1d6, 0.55), color(0xfff1d6, 0)]),
  startCenter: CGPoint(x: 640, y: 640), startRadius: 0, endCenter: CGPoint(x: 640, y: 640), endRadius: 330,
  options: [])

// Vagues (origine en bas à gauche).
func wave(_ base: CGFloat, _ height: CGFloat, _ fill: CGColor) {
  let path = CGMutablePath()
  path.move(to: CGPoint(x: 100, y: base))
  path.addCurve(
    to: CGPoint(x: 512, y: base), control1: CGPoint(x: 220, y: base + height),
    control2: CGPoint(x: 380, y: base + height))
  path.addCurve(
    to: CGPoint(x: 924, y: base), control1: CGPoint(x: 660, y: base - height),
    control2: CGPoint(x: 800, y: base - height))
  path.addLine(to: CGPoint(x: 924, y: 100))
  path.addLine(to: CGPoint(x: 100, y: 100))
  path.closeSubpath()
  context.addPath(path)
  context.setFillColor(fill)
  context.fillPath()
}
wave(312, 68, color(0x1b6f8c, 0.95))
wave(232, -54, color(0x12476b))

// Le pétrel : longues ailes arquées, corps fin, queue courte.
let bird = CGMutablePath()
bird.move(to: CGPoint(x: 158, y: 520))  // bout de l'aile gauche
bird.addCurve(to: CGPoint(x: 486, y: 626), control1: CGPoint(x: 262, y: 668), control2: CGPoint(x: 390, y: 700))
bird.addCurve(to: CGPoint(x: 578, y: 622), control1: CGPoint(x: 512, y: 604), control2: CGPoint(x: 548, y: 604))
bird.addCurve(to: CGPoint(x: 884, y: 768), control1: CGPoint(x: 668, y: 728), control2: CGPoint(x: 780, y: 790))
bird.addCurve(to: CGPoint(x: 646, y: 576), control1: CGPoint(x: 790, y: 712), control2: CGPoint(x: 720, y: 626))
bird.addCurve(to: CGPoint(x: 706, y: 530), control1: CGPoint(x: 678, y: 570), control2: CGPoint(x: 700, y: 554))
bird.addLine(to: CGPoint(x: 740, y: 514))  // bec
bird.addCurve(to: CGPoint(x: 664, y: 496), control1: CGPoint(x: 716, y: 498), control2: CGPoint(x: 690, y: 494))
bird.addCurve(to: CGPoint(x: 462, y: 472), control1: CGPoint(x: 604, y: 448), control2: CGPoint(x: 536, y: 448))
bird.addLine(to: CGPoint(x: 348, y: 428))  // queue
bird.addLine(to: CGPoint(x: 396, y: 512))
bird.addCurve(to: CGPoint(x: 158, y: 520), control1: CGPoint(x: 352, y: 590), control2: CGPoint(x: 252, y: 584))
bird.closeSubpath()

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -16), blur: 30, color: color(0x07142b, 0.45))
context.addPath(bird)
context.setFillColor(color(0xffffff))
context.fillPath()
context.restoreGState()
context.saveGState()
context.addPath(bird)
context.clip()
context.drawLinearGradient(
  gradient([color(0xffffff), color(0xd9eef4)]), start: CGPoint(x: 512, y: 780), end: CGPoint(x: 512, y: 430),
  options: [])
context.restoreGState()
context.setFillColor(color(0x10213f))
context.fillEllipse(in: CGRect(x: 660, y: 530, width: 20, height: 20))  // œil

let image = context.makeImage()!
let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
