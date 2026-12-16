import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Opaque sRGB: App Store Connect refuses an alpha channel.
func canvas(_ width: Int, _ height: Int) throws -> CGContext {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw PackError("not enough memory for a picture of \(width)×\(height)") }
    context.interpolationQuality = .high
    return context
}

/// The set side by side, about as the App Store shows it.
func row(of images: [CGImage]) throws -> CGImage {
    let height = 900
    let gap = 24
    let widths = images.map { $0.width * height / $0.height }
    let context = try canvas(widths.reduce(gap) { $0 + $1 + gap }, height + gap * 2)
    context.setFillColor(CGColor(gray: 0.93, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    var x = gap
    for (image, width) in zip(images, widths) {
        let frame = CGRect(x: x, y: gap, width: width, height: height)
        context.saveGState()
        context.addPath(CGPath(roundedRect: frame, cornerWidth: 34, cornerHeight: 34, transform: nil))
        context.clip()
        context.draw(image, in: frame)
        context.restoreGState()
        x += width + gap
    }
    guard let image = context.makeImage() else { throw PackError("the overview was not drawn") }
    return image
}

func write(_ image: CGImage, to file: URL) throws {
    guard
        let target = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw PackError("cannot write \(file.path)") }
    CGImageDestinationAddImage(target, image, nil)
    guard CGImageDestinationFinalize(target) else { throw PackError("cannot write \(file.path)") }
}

/// Pictures in rows of eight, in order.
func sheet(of images: [CGImage]) throws -> CGImage {
    guard let first = images.first else { throw PackError("there is nothing to show") }
    let (columns, gap, height) = (min(8, images.count), 12, first.height > first.width ? 560 : 200)
    let width = first.width * height / first.height
    let rows = (images.count + columns - 1) / columns
    let context = try canvas(columns * (width + gap) + gap, rows * (height + gap) + gap)
    context.setFillColor(CGColor(gray: 0.93, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    for (index, image) in images.enumerated() {
        let x = gap + index % columns * (width + gap)
        let y = context.height - (index / columns + 1) * (height + gap)
        context.draw(image, in: CGRect(x: x, y: y, width: width, height: height))
    }
    guard let image = context.makeImage() else { throw PackError("the overview was not drawn") }
    return image
}
