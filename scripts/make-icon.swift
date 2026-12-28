// Uygulama simgesini çizer: koyu zeminde disk halkası ve ondan ayrılan, açılacak yeri gösteren mavi dilim.
// Kullanım: swift scripts/make-icon.swift <çıktı.iconset>, sonra: iconutil -c icns -o Resources/Makilin.icns <çıktı.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw(_ c: CGContext, small: Bool) {  // 1024 x 1024 tuval
    let shape = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: rgb(0x000000, 0.30))
    c.addPath(shape); c.setFillColor(rgb(0x1B1D21)); c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(shape); c.clip()
    let tone = CGGradient(colorsSpace: space, colors: [rgb(0x3E424A), rgb(0x23262B)] as CFArray, locations: nil)!
    c.drawLinearGradient(tone, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    c.addPath(shape); c.setStrokeColor(rgb(0xFFFFFF, 0.20)); c.setLineWidth(6); c.strokePath()

    // Halka ayrı katmanda çizilir, aralıklar sonradan silinir: kenarları birbirine paralel olsun.
    let center = CGPoint(x: 512, y: 512), radius: CGFloat = 212, width: CGFloat = small ? 112 : 96
    func ring(_ from: CGFloat, _ to: CGFloat, _ color: CGColor) {
        c.addArc(center: center, radius: radius, startAngle: from * .pi / 180, endAngle: to * .pi / 180, clockwise: true)
        c.setStrokeColor(color); c.setLineWidth(width); c.strokePath()
    }
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    ring(90, -180, rgb(0xFFFFFF))
    ring(180, 90, rgb(0x3D7BFF))
    c.setBlendMode(.clear); c.setLineWidth(small ? 44 : 30)
    for end in [CGPoint(x: 512, y: 900), CGPoint(x: 124, y: 512)] {
        c.move(to: center); c.addLine(to: end); c.strokePath()
    }
    c.endTransparencyLayer()
    c.restoreGState()
}

for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let pixels = points * scale
    let c = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    draw(c, small: pixels <= 32)
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: out.appendingPathComponent(name))
}
