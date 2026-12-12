import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Render at each target resolution to keep Finder and small icon views sharp.
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255,
        CGFloat(hex & 255) / 255, alpha
    ])!
}

func render(_ dimension: Int) throws -> Data {
    let ctx = CGContext(data: nil, width: dimension, height: dimension, bitsPerComponent: 8,
                        bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(dimension) / 1024
    ctx.scaleBy(x: scale, y: scale)
    ctx.translateBy(x: 0, y: 1024)
    ctx.scaleBy(x: 1, y: -1)

    func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    func paint(_ path: CGPath, _ colors: [UInt32], _ shadow: CGFloat = 0, _ edge: CGFloat = 0.3) {
        let box = path.boundingBoxOfPath
        if shadow > 0 {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -shadow * scale / 2),
                          blur: shadow * scale, color: rgb(0x020C24, 0.42))
            ctx.addPath(path)
            ctx.setFillColor(rgb(colors.last!))
            ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let gradient = CGGradient(colorsSpace: space, colors: colors.map { rgb($0) } as CFArray, locations: nil)!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: box.minX, y: box.minY),
                               end: CGPoint(x: box.maxX, y: box.maxY), options: [])
        ctx.addPath(path)
        ctx.setStrokeColor(rgb(0xFFFFFF, edge))
        ctx.setLineWidth(7)
        ctx.strokePath()
        ctx.restoreGState()
    }

    paint(rounded(CGRect(x: 96, y: 96, width: 832, height: 832), 188),
          [0x293764, 0x141C3D, 0x060922], 42, 0.19)
    let pane = CGMutablePath()
    pane.move(to: CGPoint(x: 287, y: 218))
    pane.addLine(to: CGPoint(x: 465, y: 218))
    pane.addArc(tangent1End: CGPoint(x: 538, y: 218), tangent2End: CGPoint(x: 538, y: 291), radius: 73)
    pane.addLine(to: CGPoint(x: 538, y: 635))
    pane.addLine(to: CGPoint(x: 367, y: 806))
    pane.addLine(to: CGPoint(x: 287, y: 806))
    pane.addArc(tangent1End: CGPoint(x: 214, y: 806), tangent2End: CGPoint(x: 214, y: 733), radius: 73)
    pane.addLine(to: CGPoint(x: 214, y: 291))
    pane.addArc(tangent1End: CGPoint(x: 214, y: 218), tangent2End: CGPoint(x: 287, y: 218), radius: 73)
    pane.closeSubpath()
    paint(pane, [0xCDE3FF, 0x5198FF, 0x2443EF], 22)
    let fold = CGMutablePath()
    fold.move(to: CGPoint(x: 367, y: 806))
    fold.addLine(to: CGPoint(x: 367, y: 708))
    fold.addArc(tangent1End: CGPoint(x: 367, y: 635), tangent2End: CGPoint(x: 440, y: 635), radius: 73)
    fold.addLine(to: CGPoint(x: 538, y: 635))
    fold.closeSubpath()
    paint(fold, [0xF8FAFF, 0xAFC9FF], 18)
    paint(rounded(CGRect(x: 580, y: 218, width: 230, height: 273), 64),
          [0xB6CFFF, 0x8481FF], 22)
    paint(rounded(CGRect(x: 580, y: 533, width: 230, height: 273), 64),
          [0x888BFF, 0x653DF0], 22)

    let data = NSMutableData()
    let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(output, ctx.makeImage()!, nil)
    guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
    return data as Data
}

func chunk(_ tag: String, _ body: Data) -> Data {
    var count = UInt32(body.count + 8).bigEndian
    return Data(tag.utf8) + withUnsafeBytes(of: &count) { Data($0) } + body
}

let variants = [("icp4", 16), ("icp5", 32), ("ic11", 32), ("ic12", 64),
                ("ic07", 128), ("ic08", 256), ("ic13", 256), ("ic09", 512),
                ("ic14", 512), ("ic10", 1024)]
var payload = Data()
for (tag, pixels) in variants {
    payload += chunk(tag, try render(pixels))
}
try chunk("icns", payload).write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
