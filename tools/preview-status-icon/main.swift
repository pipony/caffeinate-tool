// 生成 README 用的「图标含义」配图：四种状态，浅色 / 深色菜单栏各一行。改了图标之后运行 ./build.sh docs 重新生成。
// 编译：swiftc -O Sources/StatusIcon.swift Shared/Geometry.swift tools/preview-status-icon/main.swift -o build/.tools/preview-status-icon
// 用法：preview-status-icon <输出 png>
import AppKit
import CoreText
import ImageIO

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write("usage: preview-status-icon <output.png>\n".data(using: .utf8)!)
    exit(2)
}
let output = URL(fileURLWithPath: arguments[1])

let samples: [(title: String, state: StatusIcon.State)] = [
    ("空闲", .idle),
    ("强制不进入睡眠", StatusIcon.State(preventSystemSleep: true, preventDisplaySleep: false)),
    ("强制不熄屏", StatusIcon.State(preventSystemSleep: false, preventDisplaySleep: true)),
    ("两个都开着", StatusIcon.State(preventSystemSleep: true, preventDisplaySleep: true)),
]

let scale: CGFloat = 4   // 图标放大倍数：18pt 画成 72px
let cellWidth: CGFloat = 190, cellHeight: CGFloat = 128
let width = Int(cellWidth) * samples.count, height = Int(cellHeight) * 2

func srgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
    CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, 1])!
}

// 顶行：浅色菜单栏；底行：深色菜单栏。着色是动态色，按绘制时外观解析。
let rows: [(background: CGColor, text: CGColor, plain: NSColor, appearance: NSAppearance)] = [
    (srgb(0.93, 0.93, 0.94), srgb(0.15, 0.15, 0.16), .black, NSAppearance(named: .aqua)!),
    (srgb(0.13, 0.13, 0.14), srgb(0.90, 0.90, 0.90), .white, NSAppearance(named: .darkAqua)!),
]

let context = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

for (rowIndex, row) in rows.enumerated() {
    let rowY = CGFloat(height) - CGFloat(rowIndex + 1) * cellHeight
    context.setFillColor(row.background)
    context.fill(CGRect(x: 0, y: rowY, width: CGFloat(width), height: cellHeight))

    row.appearance.performAsCurrentDrawingAppearance {
        for (columnIndex, sample) in samples.enumerated() {
            let originX = CGFloat(columnIndex) * cellWidth
            // 和真实菜单栏一样：有关着的开关就着色，否则用系统色
            let side = StatusIcon.side * scale
            StatusIcon.draw(
                state: sample.state,
                color: sample.state.isActive ? StatusIcon.activeTint : row.plain,
                in: CGRect(x: originX + (cellWidth - side) / 2, y: rowY + 44, width: side, height: side),
                context: context)

            // 说明文字：水平居中，基线离格子底边 18px
            let title = NSAttributedString(string: sample.title, attributes: [
                .font: NSFont.systemFont(ofSize: 15),
                .foregroundColor: NSColor(cgColor: row.text)!,
            ])
            let line = CTLineCreateWithAttributedString(title)
            context.saveGState()
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: originX + (cellWidth - CTLineGetTypographicBounds(line, nil, nil, nil)) / 2, y: rowY + 18)
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }
}

try? FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
let destination = CGImageDestinationCreateWithURL(output as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
guard CGImageDestinationFinalize(destination) else {
    FileHandle.standardError.write("failed to write \(output.path)\n".data(using: .utf8)!)
    exit(1)
}
