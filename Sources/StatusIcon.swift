import AppKit

/// 菜单栏图标：一只咖啡杯，用形状编码两个开关的状态。
///
/// - 杯身实心：正在强制不进入睡眠（ caffeinate -i -s ）
/// - 冒热气：正在强制不熄屏（ caffeinate -d ）
///
/// 两个开关都关闭时是一只空心杯（template image，深色 / 浅色菜单栏下由系统自动着色）；
/// 有开关打开时用琥珀色 `activeTint` 直接绘制，一眼能看出"这台 Mac 正在被强制保持清醒"。
enum StatusIcon {
    struct State: Equatable {
        var preventSystemSleep: Bool
        var preventDisplaySleep: Bool

        static let idle = State(preventSystemSleep: false, preventDisplaySleep: false)

        /// 是否有任意一个开关处于打开状态
        var isActive: Bool { preventSystemSleep || preventDisplaySleep }
    }

    /// 图标边长（pt），与系统菜单栏图标的常规尺寸一致
    static let side: CGFloat = 18
    private static let lineWidth: CGFloat = 1.5

    /// 有开关打开时的着色：浅色菜单栏里用深琥珀，深色菜单栏里用浅琥珀。
    /// 按"外观名里有没有 Dark"判断深浅，因为增强对比度外观（AccessibilityHighContrast*）
    /// 用 `bestMatch(from:)` 匹配不到 aqua / darkAqua，会得到 nil。
    static let activeTint: NSColor = NSColor(name: "CaffeinateToolActiveTint") { appearance in
        let isDark = appearance.name.rawValue.contains("Dark")
        return isDark
            ? NSColor(srgbRed: 0.97, green: 0.65, blue: 0.29, alpha: 1)
            : NSColor(srgbRed: 0.80, green: 0.43, blue: 0.08, alpha: 1)
    }

    /// 生成菜单栏图标。
    ///
    /// 空闲时是 template image。有开关打开时不能靠 `NSButton.contentTintColor` 着色——
    /// macOS 26 的状态栏按钮只要设了它，图标就会被画成黑色——所以改成在 `appearance`
    /// 下解析出具体的琥珀色，直接画进一张普通图像。
    static func image(for state: State, appearance: NSAppearance) -> NSImage {
        let color = state.isActive ? activeTint : .black
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            appearance.performAsCurrentDrawingAppearance {
                if let context = NSGraphicsContext.current?.cgContext {
                    draw(state: state, color: color, in: rect, context: context)
                }
            }
            return true
        }
        image.isTemplate = !state.isActive
        return image
    }

    /// 以左下角为原点绘制图标，图标占满 `rect` 的短边。
    /// 坐标系是边长 18 的设计稿，原点在左下角。
    static func draw(state: State, color: NSColor, in rect: CGRect, context cg: CGContext) {
        let scale = min(rect.width, rect.height) / side
        let tint = color.cgColor

        cg.saveGState()
        cg.translateBy(x: rect.minX, y: rect.minY)
        cg.scaleBy(x: scale, y: scale)
        cg.setLineJoin(.round)
        cg.setLineCap(.round)
        cg.setLineWidth(lineWidth)
        cg.setStrokeColor(tint)
        cg.setFillColor(tint)

        // 没有热气时把杯子上移，让图标在菜单栏里保持垂直居中
        let lift: CGFloat = state.preventDisplaySleep ? 0 : 2.8
        cg.translateBy(x: 0, y: lift)

        // 热气
        if state.preventDisplaySleep {
            let steam = CGMutablePath()
            for x in [4.9, 10.1] as [CGFloat] {
                steam.move(to: CGPoint(x: x - 0.9, y: 12.9))
                steam.addCurve(
                    to: CGPoint(x: x + 0.9, y: 16.4),
                    control1: CGPoint(x: x + 1.1, y: 13.9),
                    control2: CGPoint(x: x - 1.1, y: 15.4))
            }
            cg.addPath(steam)
            cg.strokePath()
        }

        // 杯身轮廓（空心 / 实心共用同一条路径，外形保持一致）
        let cup = CGMutablePath()
        cup.addRoundedPolygon([
            CGPoint(x: 2.0, y: 10.8),   // 左上
            CGPoint(x: 13.2, y: 10.8),  // 右上
            CGPoint(x: 12.1, y: 1.3),   // 右下
            CGPoint(x: 3.1, y: 1.3),    // 左下
        ], tangents: [0.6, 0.6, 1.5, 1.5])

        // 杯把：只画在杯身以外的部分，端点藏进杯身轮廓里
        cg.saveGState()
        let outsideCup = CGMutablePath()
        outsideCup.addRect(CGRect(x: -2, y: -2, width: side + 4, height: side + 4))
        outsideCup.addPath(cup)
        cg.addPath(outsideCup)
        cg.clip(using: .evenOdd)
        cg.addEllipse(in: CGRect(x: 13.0 - 2.9, y: 6.05 - 2.9, width: 5.8, height: 5.8))
        cg.strokePath()
        cg.restoreGState()

        if state.preventSystemSleep {
            cg.addPath(cup)
            cg.fillPath()
        }
        cg.addPath(cup)
        cg.strokePath()

        cg.restoreGState()
    }
}
