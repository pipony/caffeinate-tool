import AppKit

/// 盖在状态栏按钮上的一层透明视图，用来接管鼠标：按下就弹菜单，双击触发另一个动作。
///
/// 为什么不能直接用按钮的 target/action：macOS 26 的状态栏按钮不通过 `sendAction` 派发动作。
///
/// 双击怎么识别：第一下按下时菜单已经弹出，而菜单一弹出就进入跟踪状态，会吃掉后面的鼠标事件。
/// 第二下的按下只是把菜单关掉，它到不了这里。所以有两条路：
/// - 第二下直接送到这里的情况（菜单早就开着，双击的第一下把它关掉了）：`mouseDown` 里能看到 `clickCount == 2`；
/// - 从零开始的双击：第二下被菜单吃掉，由 AppDelegate 在菜单收起后根据鼠标状态认出它，
///   再调用 `doubleClickDetected()`（见 PressWatcher）。
@MainActor
final class StatusItemGestureView: NSView {
    /// 鼠标按下时调用（单击和双击的第一下都从这里开始）
    var onPress: ((_ event: NSEvent) -> Void)?
    /// 双击图标时调用
    var onDoubleClick: (() -> Void)?

    private var lastDoubleClick = Date.distantPast

    override var isOpaque: Bool { false }

    override func mouseDown(with event: NSEvent) {
        // 第二下直接送到这里的情况：菜单早就开着，双击的第一下把它关掉了，第二下才轮到这里
        if event.clickCount >= 2 {
            doubleClick()
            return
        }
        onPress?(event)
    }

    override func rightMouseDown(with event: NSEvent) {
        onPress?(event)
    }

    override func mouseUp(with event: NSEvent) {
        guard event.clickCount >= 2 else { return }
        doubleClick()
    }

    /// 菜单被双击的第二下按下关掉时调用
    func doubleClickDetected() {
        doubleClick()
    }

    private func doubleClick() {
        let now = Date()
        guard now.timeIntervalSince(lastDoubleClick) > 1 else { return }   // 连点三下之类只算一次
        lastDoubleClick = now
        onDoubleClick?()
    }
}
