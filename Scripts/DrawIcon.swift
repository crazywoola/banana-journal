// Rebuild the two asset sets from the repository root with swift Scripts/DrawIcon.swift.
import Foundation
import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

private let space = CGColorSpace(name: CGColorSpace.sRGB)!

private func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat((rgb >> 16) & 255) / 255, CGFloat((rgb >> 8) & 255) / 255,
        CGFloat(rgb & 255) / 255, alpha
    ])!
}

private func makePath(_ x: CGFloat, _ y: CGFloat) -> CGMutablePath {
    let shape = CGMutablePath()
    shape.move(to: CGPoint(x: x, y: y))
    return shape
}

private extension CGMutablePath {
    func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
    }
}

private extension CGContext {
    func fill(_ path: CGPath, _ paint: CGColor) {
        addPath(path)
        setFillColor(paint)
        fillPath()
    }

    func stroke(_ path: CGPath, _ paint: CGColor, width: CGFloat) {
        addPath(path)
        setStrokeColor(paint)
        setLineCap(.round)
        setLineJoin(.round)
        setLineWidth(width)
        strokePath()
    }

    func gradient(_ path: CGPath, colors: [Int], from: CGPoint, to: CGPoint) {
        let blend = CGGradient(colorsSpace: space, colors: colors.map { color($0) } as CFArray, locations: nil)!
        saveGState()
        addPath(path)
        clip()
        drawLinearGradient(blend, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        restoreGState()
    }

    func dot(_ x: CGFloat, _ y: CGFloat, rx: CGFloat, ry: CGFloat, _ paint: CGColor) {
        setFillColor(paint)
        fillEllipse(in: CGRect(x: x - rx, y: y - ry, width: 2 * rx, height: 2 * ry))
    }

    func sparkle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ paint: CGColor) {
        saveGState()
        translateBy(x: x, y: y)
        scaleBy(x: radius * 0.86, y: radius)
        let star = makePath(0, -1)
        star.curve(0.15, -1, 0, -0.19, 0.93, -0.07)
        star.curve(1.02, -0.05, 1.02, 0.05, 0.93, 0.07)
        star.curve(0, 0.19, 0.15, 1, 0, 1)
        star.curve(-0.15, 1, 0, 0.19, -0.93, 0.07)
        star.curve(-1.02, 0.05, -1.02, -0.05, -0.93, -0.07)
        star.curve(0, -0.19, -0.15, -1, 0, -1)
        fill(star, paint)
        restoreGState()
    }

    func banana(mark: Bool, tiny: Bool) {
        let ink = color(0x392714)
        let peel = makePath(127, 618)
        peel.curve(102, 582, 122, 540, 166, 546)
        peel.curve(239, 556, 321, 561, 417, 518)
        peel.curve(535, 464, 560, 365, 613, 308)
        peel.curve(652, 265, 655, 243, 632, 199)
        peel.curve(617, 173, 629, 152, 663, 140)
        peel.curve(718, 120, 735, 136, 747, 182)
        peel.curve(765, 249, 827, 237, 864, 362)
        peel.curve(943, 639, 724, 872, 463, 850)
        peel.curve(321, 838, 208, 738, 127, 618)
        peel.closeSubpath()

        if !mark {
            saveGState()
            setShadow(offset: CGSize(width: 0, height: -16), blur: 22, color: color(0x05251C, 0.38))
            fill(peel, color(0xFDBE32))
            restoreGState()
        }
        gradient(peel, colors: [0xFFF6A5, 0xFFE362, 0xFFC437], from: CGPoint(x: 414, y: 372), to: CGPoint(x: 608, y: 777))
        saveGState()
        addPath(peel)
        clip()

        let ridge = makePath(127, 618)
        ridge.curve(346, 882, 857, 714, 804, 290)
        ridge.addLine(to: CGPoint(x: 1000, y: 300))
        ridge.addLine(to: CGPoint(x: 1000, y: 920))
        ridge.addLine(to: CGPoint(x: 120, y: 920))
        gradient(ridge, colors: [0xFFD036, 0xF5941A], from: CGPoint(x: 800, y: 254), to: CGPoint(x: 831, y: 830))

        let collar = makePath(589, 165)
        collar.curve(646, 255, 700, 298, 759, 352)
        collar.curve(754, 312, 755, 257, 835, 322)
        collar.addLine(to: CGPoint(x: 826, y: 101))
        collar.addLine(to: CGPoint(x: 612, y: 101))
        gradient(collar, colors: [0x92BD50, 0xFFE865], from: CGPoint(x: 663, y: 159), to: CGPoint(x: 662, y: 343))

        let stem = makePath(614, 204)
        stem.curve(660, 177, 700, 163, 752, 161)
        stem.addLine(to: CGPoint(x: 736, y: 104))
        stem.addLine(to: CGPoint(x: 611, y: 125))
        fill(stem, color(0x57361C))

        let tip = makePath(98, 526)
        tip.addLine(to: CGPoint(x: 178, y: 535))
        tip.curve(185, 574, 164, 619, 112, 621)
        fill(tip, color(0x694122))

        if !tiny {
            let glint = makePath(249, 592)
            glint.curve(307, 610, 385, 594, 439, 563)
            glint.curve(467, 547, 481, 564, 451, 584)
            glint.curve(394, 622, 282, 628, 249, 592)
            fill(glint, color(0xFFFBD4, 0.85))
        }
        restoreGState()
        if mark { stroke(peel, color(0x583916), width: 20) }

        // The face follows the upward tilt of the crescent.
        saveGState()
        translateBy(x: 586, y: 566)
        rotate(by: -.pi / 6)
        for side: CGFloat in [-1, 1] {
            dot(106 * side, 43, rx: 34, ry: 21, color(0xFF9160))
            dot(82 * side, -9, rx: tiny ? 23 : 18, ry: tiny ? 31 : 27, ink)
        }
        let smile = makePath(-32, 19)
        smile.curve(-24, 53, 24, 53, 32, 19)
        stroke(smile, ink, width: tiny ? 22 : 15)
        restoreGState()
        sparkle(337, 308, 131, color(mark ? 0xF9B41B : 0xFFF1A5))
        sparkle(492, 199, 59, color(mark ? 0x62A876 : 0xACDBA5))
    }
}

private enum Variant {
    case mac, ios, mark
}

private func render(_ variant: Variant, size: Int, url: URL) throws {
    let alpha: CGImageAlphaInfo = variant == .ios ? .noneSkipLast : .premultipliedLast
    // Draw at 16 bits to keep noisy dithering out of the large, smooth areas of the PNG.
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 16, bytesPerRow: size * 8,
                        space: space, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: CGFloat(size) / 1024, y: -CGFloat(size) / 1024)
    if variant == .mac {
        ctx.translateBy(x: 100, y: 100)
        ctx.scaleBy(x: 824 / 1024, y: 824 / 1024)
    }
    if variant == .mark {
        ctx.translateBy(x: -111, y: -92)
        ctx.scaleBy(x: 1.24, y: 1.24)
    } else {
        let tile = RoundedRectangle(cornerRadius: variant == .mac ? 229 : 0, style: .continuous)
            .path(in: CGRect(x: 0, y: 0, width: 1024, height: 1024)).cgPath
        if variant == .mac {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 33, color: color(0x000000, 0.29))
            ctx.fill(tile, color(0x184F3D))
            ctx.restoreGState()
        }
        ctx.gradient(tile, colors: [0x2F7860, 0x184F3D, 0x0E4032], from: .zero, to: CGPoint(x: 454, y: 1110))
    }
    ctx.banana(mark: variant == .mark, tiny: variant == .mark || size <= 64)
    let output = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                           space: space, bitmapInfo: alpha.rawValue)!
    let samples = ctx.data!.assumingMemoryBound(to: UInt16.self)
    let bytes = output.data!.assumingMemoryBound(to: UInt8.self)
    for i in 0..<(size * size * 4) {
        bytes[i] = UInt8(samples[i] >> 8)
    }
    let png = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(png, output.makeImage()!, nil)
    if !CGImageDestinationFinalize(png) { throw CocoaError(.fileWriteUnknown) }
}

private let assets = URL(fileURLWithPath: "App/Assets.xcassets", isDirectory: true)
for name in ["AppIcon.appiconset", "BananaMark.imageset"] {
    let folder = assets.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var images = [[String: String]]()
    if name.hasSuffix(".appiconset") {
        try render(.ios, size: 1024, url: folder.appendingPathComponent("iOS.png"))
        images.append(["filename": "iOS.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"])
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let filename = "Mac-\(base)@\(scale)x.png"
                try render(.mac, size: base * scale, url: folder.appendingPathComponent(filename))
                images.append(["filename": filename, "idiom": "mac", "size": "\(base)x\(base)", "scale": "\(scale)x"])
            }
        }
    } else {
        for scale in 1...3 {
            let filename = "Mark@\(scale)x.png"
            try render(.mark, size: 38 * scale, url: folder.appendingPathComponent(filename))
            images.append(["filename": filename, "idiom": "universal", "scale": "\(scale)x"])
        }
    }
    let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
    let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    try (json + Data([10])).write(to: folder.appendingPathComponent("Contents.json"))
}
