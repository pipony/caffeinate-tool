// 生成 App 图标（咖啡杯）：输出 macOS 需要的 .iconset 目录，再用 iconutil 转成 .icns。
// 图标完全由代码绘制，没有二进制素材文件。
//
// 编译：swiftc -O -parse-as-library tools/generate-app-icon.swift Shared/Geometry.swift -o build/.tools/generate-app-icon
// 用法：generate-app-icon <输出目录.iconset>
import CoreGraphics
import Foundation
import ImageIO

@main
struct GenerateAppIcon {
    static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 2 else {
            FileHandle.standardError.write("usage: generate-app-icon <output.iconset>\n".data(using: .utf8)!)
            exit(2)
        }
        let outputDirectory = URL(fileURLWithPath: arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        for (points, factor) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
            let pixels = points * factor
            let cg = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            cg.interpolationQuality = .high
            drawIcon(in: cg, pixels: pixels, simplified: pixels <= 64)

            let url = outputDirectory.appendingPathComponent("icon_\(points)x\(points)\(factor == 2 ? "@2x" : "").png")
            let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, cg.makeImage()!, nil)
            guard CGImageDestinationFinalize(destination) else {
                FileHandle.standardError.write("failed to write \(url.path)\n".data(using: .utf8)!)
                exit(1)
            }
        }
    }
}

private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

private func hex(_ value: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: sRGB,
        components: [
            CGFloat((value >> 16) & 0xFF) / 255,
            CGFloat((value >> 8) & 0xFF) / 255,
            CGFloat(value & 0xFF) / 255,
            alpha,
        ])!
}

/// 画布 1024，圆角方块 824 居中（macOS 图标网格）。
private let canvas: CGFloat = 1024
private let tile = CGRect(x: 100, y: 100, width: 824, height: 824)

/// n=5 的超椭圆，接近系统图标的连续曲率圆角。
private func squircle(_ rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let a = rect.width / 2, b = rect.height / 2
    let power: CGFloat = 5
    for step in 0...720 {
        let t = CGFloat(step) / 720 * 2 * .pi
        let c = cos(t), s = sin(t)
        let point = CGPoint(
            x: center.x + a * copysign(pow(abs(c), 2 / power), c),
            y: center.y + b * copysign(pow(abs(s), 2 / power), s))
        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    path.closeSubpath()
    return path
}

/// `simplified` 用于 64px 以下的小图：去掉碟子、加粗热气，缩小后仍然认得出。
private func drawIcon(in cg: CGContext, pixels: Int, simplified: Bool) {
    let scale = CGFloat(pixels) / canvas
    cg.saveGState()
    // 位图上下文本身就是左下角原点，坐标都按 1024 的设计稿来写
    cg.scaleBy(x: scale, y: scale)
    cg.translateBy(x: 14, y: 0)   // 杯把在右侧，整体略右移让视觉重心居中
    cg.setLineCap(.round)

    // 阴影的偏移和模糊按设备像素计算，所以乘上缩放
    let shadow: (CGContext) -> Void = { cg in
        cg.setShadow(offset: CGSize(width: 0, height: -20 * scale), blur: 38 * scale, color: hex(0x000000, alpha: 0.38))
    }

    // 底板：浓缩咖啡色渐变 + 顶部柔光 + 顶缘高光
    cg.saveGState()
    cg.addPath(squircle(tile))
    cg.clip()
    let base = CGGradient(colorsSpace: sRGB, colors: [hex(0x70482D), hex(0x2C1810)] as CFArray, locations: [0, 1])!
    cg.drawLinearGradient(
        base, start: CGPoint(x: 300, y: 924), end: CGPoint(x: 720, y: 100),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let glow = CGGradient(
        colorsSpace: sRGB, colors: [hex(0xFFE3B8, alpha: 0.24), hex(0xFFE3B8, alpha: 0)] as CFArray, locations: [0, 1])!
    cg.drawRadialGradient(
        glow, startCenter: CGPoint(x: 512, y: 1010), startRadius: 0,
        endCenter: CGPoint(x: 512, y: 1010), endRadius: 640, options: [])
    let rim = CGGradient(
        colorsSpace: sRGB, colors: [hex(0xFFFFFF, alpha: 0.30), hex(0xFFFFFF, alpha: 0.02)] as CFArray, locations: [0, 1])!
    cg.addPath(squircle(tile))
    cg.setLineWidth(6)
    cg.replacePathWithStrokedPath()
    cg.clip()
    cg.drawLinearGradient(rim, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    cg.restoreGState()

    let mugTop: CGFloat = 556, mugBottom: CGFloat = 236
    let body = CGMutablePath()
    body.addRoundedPolygon([
        CGPoint(x: 300, y: mugTop),
        CGPoint(x: 628, y: mugTop),
        CGPoint(x: 590, y: mugBottom),
        CGPoint(x: 338, y: mugBottom),
    ], tangents: [26, 26, 50, 50])

    // 杯把：只保留杯身以外的部分，再被杯身盖住一截
    shadow(cg)
    cg.saveGState()
    let outside = CGMutablePath()
    outside.addRect(CGRect(x: -40, y: -40, width: canvas + 80, height: canvas + 80))
    outside.addPath(body)
    cg.addPath(outside)
    cg.clip(using: .evenOdd)
    cg.addEllipse(in: CGRect(x: 636 - 86, y: 392 - 104, width: 172, height: 208))
    cg.setLineWidth(56)
    cg.setStrokeColor(hex(0xF7EEDF))
    cg.strokePath()
    cg.restoreGState()

    // 碟子
    if !simplified {
        shadow(cg)
        cg.addPath(CGPath(
            roundedRect: CGRect(x: 250, y: 176, width: 428, height: 40), cornerWidth: 20, cornerHeight: 20, transform: nil))
        cg.setFillColor(hex(0xEBDCC3))
        cg.fillPath()
    }

    // 杯身
    let mug = CGGradient(colorsSpace: sRGB, colors: [hex(0xFFFCF4), hex(0xEEE0C9)] as CFArray, locations: [0, 1])!
    shadow(cg)
    cg.saveGState()
    cg.addPath(body)
    cg.clip()
    cg.drawLinearGradient(mug, start: CGPoint(x: 0, y: mugTop), end: CGPoint(x: 0, y: mugBottom), options: [])
    cg.restoreGState()
    cg.setShadow(offset: .zero, blur: 0, color: nil)

    // 热气：靠近杯口浓，往上渐淡
    let steam = CGMutablePath()
    let swing: CGFloat = simplified ? 50 : 42
    for x in [402, 526] as [CGFloat] {
        steam.move(to: CGPoint(x: x - swing, y: 630))
        steam.addCurve(
            to: CGPoint(x: x + swing, y: 850),
            control1: CGPoint(x: x + swing * 1.34, y: 694),
            control2: CGPoint(x: x - swing * 1.34, y: 786))
    }
    let steamColor = CGGradient(
        colorsSpace: sRGB, colors: [hex(0xFFC66B), hex(0xF9A93F, alpha: 0.8)] as CFArray, locations: [0, 1])!
    cg.addPath(steam)
    cg.setLineWidth(simplified ? 76 : 50)
    cg.replacePathWithStrokedPath()
    cg.clip()
    cg.drawLinearGradient(steamColor, start: CGPoint(x: 0, y: 630), end: CGPoint(x: 0, y: 850), options: [])

    cg.restoreGState()
}
