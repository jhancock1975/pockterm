// mac-shot-frame IN OUT: centres a window screenshot on a 2880x1800 backdrop,
// with a shadow and no alpha channel, as the Mac App Store wants it.
import AppKit

let args = CommandLine.arguments
guard let image = NSImage(contentsOfFile: args[1])?.cgImage(forProposedRect: nil, context: nil, hints: nil),
      let space = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(data: nil, width: 2880, height: 1800, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fatalError("can't read \(args[1])") }
let colors = [CGColor(srgbRed: 0.07, green: 0.16, blue: 0.27, alpha: 1),
              CGColor(srgbRed: 0.13, green: 0.42, blue: 0.47, alpha: 1)] as CFArray
ctx.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!,
                       start: CGPoint(x: 0, y: 1800), end: CGPoint(x: 2880, y: 0), options: [])
let scale = min(1, 2640 / CGFloat(image.width), 1640 / CGFloat(image.height))
let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
let rect = CGRect(x: (2880 - size.width) / 2, y: (1800 - size.height) / 2, width: size.width, height: size.height)
// The screenshot has the desktop behind the window's corners: clip them off.
let shape = CGPath(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerWidth: 52 * scale, cornerHeight: 52 * scale, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -24), blur: 70, color: CGColor(gray: 0, alpha: 0.6))
ctx.addPath(shape); ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fillPath()
ctx.restoreGState()
ctx.addPath(shape); ctx.clip()
ctx.interpolationQuality = .high
ctx.draw(image, in: rect)
try NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: args[2]))
