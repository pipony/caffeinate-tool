import AppKit

/// 菜单弹出期间盯着真实鼠标的状态，记下"左键重新按下"的那一刻。
///
/// 菜单一旦弹出就进入跟踪循环，关闭它的那次点击会被整个吃掉，事件层面看不到。
/// 但跟踪期间主线程的事件循环照常运转，真实鼠标的状态也随时可读，
/// 所以用一个高频定时器轮询：看到左键从松开变成按下，就把那一刻的时间和位置记下来。
@MainActor
final class PressWatcher {
    /// 读取当前鼠标状态：左键是否按着、指针在屏幕上的位置。默认读真实硬件，测试时可以换成模拟的。
    var read: () -> (pressed: Bool, location: CGPoint) = {
        (NSEvent.pressedMouseButtons & 1 != 0, NSEvent.mouseLocation)
    }

    /// 左键在菜单弹出后重新按下的那一刻：系统运行时间（秒）和指针位置（屏幕坐标）
    private(set) var newPress: (time: TimeInterval, location: CGPoint)?
    private var timer: Timer?
    private var wasPressed = false

    func start() {
        timer?.invalidate()
        newPress = nil
        wasPressed = read().pressed   // 第一下此时通常还按着，不算"重新按下"
        let timer = Timer(timeInterval: 0.005, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        timer.tolerance = 0.002
        // 菜单的跟踪循环运行在 eventTracking 模式下，加到 common 模式才会在菜单开着时触发
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func sample() {
        let state = read()
        if state.pressed && !wasPressed {
            newPress = (ProcessInfo.processInfo.systemUptime, state.location)
        }
        wasPressed = state.pressed
    }

    /// 停止轮询，返回记下的结果
    func stop() -> (time: TimeInterval, location: CGPoint)? {
        timer?.invalidate()
        timer = nil
        return newPress
    }
}
