import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let caffeinate = CaffeinateController()

    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    /// 盖在状态栏按钮上的透明视图，负责接管鼠标：单击弹菜单，双击立即熄屏
    private let statusItemGestureView = StatusItemGestureView()

    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let preventSystemSleepItem = NSMenuItem(title: "强制不进入睡眠", action: nil, keyEquivalent: "")
    private let preventDisplaySleepItem = NSMenuItem(title: "强制不熄屏", action: nil, keyEquivalent: "")
    private let sleepDisplayItem = NSMenuItem(title: "立即熄屏（不改变睡眠状态）", action: #selector(sleepDisplayNow), keyEquivalent: "")
    private let loginItemItem = NSMenuItem(title: "开机自动启动", action: #selector(toggleLoginItem), keyEquivalent: "")
    private let quitItem = NSMenuItem(title: "退出 caffeinate-tool", action: #selector(quit), keyEquivalent: "q")

    /// 两个开关在主菜单里各占一项，点开是它们的开启方式
    private lazy var toggleItems: [CaffeinateController.Toggle: NSMenuItem] = [
        .preventSystemSleep: preventSystemSleepItem,
        .preventDisplaySleep: preventDisplaySleepItem,
    ]
    /// 每个开关的子菜单里的选项，顺序与 `options` 一致
    private var choiceItems: [CaffeinateController.Toggle: [NSMenuItem]] = [:]
    /// 子菜单项 → 它对应的开关和开启方式
    private var choiceByItem: [ObjectIdentifier: (toggle: CaffeinateController.Toggle, option: CaffeinateController.Option)] = [:]

    /// 每个开关可以选的开启方式：关闭、常开，或者定时（到点自动取消）
    private static let options: [(title: String, option: CaffeinateController.Option, endsGroup: Bool)] = [
        ("关闭", .off, true),
        ("常开（直到手动关闭）", .always, false),
        ("15 分钟", .timed(15 * 60), false),
        ("30 分钟", .timed(30 * 60), false),
        ("1 小时", .timed(60 * 60), false),
        ("2 小时", .timed(2 * 60 * 60), false),
    ]

    private var loginItemStatus: LoginItem.Status = .disabled

    /// 用户在菜单里对"开机自动启动"的最后选择；首次启动没有值时默认打开。
    private static let loginItemWantedKey = "loginItemWanted"

    // MARK: - 生命周期

    /// 状态栏按钮所在菜单栏的深浅色变了（切换深色模式等）时，重新生成着色图标
    private var appearanceObserver: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()
        setUpMenu()
        caffeinate.onChange = { [weak self] in self?.stateChanged() }
        refreshStatusItem()
        refreshMenu()
        restoreLoginItem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        caffeinate.stopAll()
    }

    private func stateChanged() {
        refreshStatusItem()
        refreshMenu()
    }

    // MARK: - 菜单栏图标

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "caffeinate-tool"   // 记住位置，下次启动还在原处
        // 菜单也挂在状态栏项上：辅助功能（VoiceOver 等）走这条路径打开它
        statusItem.menu = menu

        guard let button = statusItem.button else { return }
        // 鼠标交给盖在按钮上的透明视图（见 StatusItemGestureView）
        statusItemGestureView.frame = button.bounds
        statusItemGestureView.autoresizingMask = [.width, .height]
        button.addSubview(statusItemGestureView)
        statusItemGestureView.onPress = { [weak self] event in self?.showMenu(after: event) }
        statusItemGestureView.onDoubleClick = { [weak self] in self?.sleepDisplayNow() }

        appearanceObserver = button.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in self?.refreshStatusItem() }
        }
    }

    private var currentState: StatusIcon.State {
        StatusIcon.State(
            preventSystemSleep: caffeinate.isEnabled(.preventSystemSleep),
            preventDisplaySleep: caffeinate.isEnabled(.preventDisplaySleep))
    }

    private func refreshStatusItem() {
        let state = currentState
        guard let button = statusItem.button else { return }
        // 有关着的开关时着色，一眼能看出"这台 Mac 正在被强制保持清醒"
        button.image = StatusIcon.image(for: state, appearance: button.effectiveAppearance)
        // 图标尺寸变了，盖在上面的视图要跟着变；悬停提示也要给它一份，否则鼠标下面这层没有提示
        if statusItemGestureView.frame != button.bounds {
            statusItemGestureView.frame = button.bounds
        }
        let toolTip = """
            caffeinate-tool
            强制不进入睡眠：\(Self.detail(of: .preventSystemSleep, in: caffeinate))
            强制不熄屏：\(Self.detail(of: .preventDisplaySleep, in: caffeinate))
            双击图标：立即熄屏
            """
        button.toolTip = toolTip
        statusItemGestureView.toolTip = toolTip
    }

    // MARK: - 点击图标

    /// 菜单开着的时候盯着鼠标，用来认出被菜单吃掉的"双击第二下"
    private let pressWatcher = PressWatcher()

    /// 在图标下方弹出菜单，和系统自带的状态栏菜单一样，菜单收起之前这个调用一直阻塞。
    private func showMenu(after press: NSEvent) {
        guard let button = statusItem.button, let window = button.window, let bar = window.contentView else { return }
        let itemFrame = window.convertToScreen(button.convert(button.bounds, to: nil))
        button.highlight(true)
        defer { button.highlight(false) }

        // 菜单左上角贴着菜单栏下沿。状态栏项的窗口比按钮高（macOS 26 上是 30pt 对 22pt），
        // 所以以窗口内容视图的底边为准，而不是按钮自己的底边。
        let corner = statusItemGestureView.convert(CGPoint(x: 0, y: bar.bounds.minY), from: bar)
        pressWatcher.start()
        let selectedItem = menu.popUp(positioning: nil, at: corner, in: statusItemGestureView)
        let pressedAgain = pressWatcher.stop()

        // 走到这里菜单已经收起。如果没选中菜单项，但菜单开着的时候左键在图标上重新按下过，
        // 并且离第一下按下不超过系统的双击间隔，那它就是双击的第二下：它把菜单关掉了，
        // 自己被菜单吃掉，事件里看不到，只有鼠标状态记得（见 PressWatcher）。
        guard !selectedItem, let again = pressedAgain else { return }
        let withinDoubleClickInterval = again.time - press.timestamp <= NSEvent.doubleClickInterval + 0.1
        let onItem = itemFrame.insetBy(dx: -4, dy: -4).contains(again.location)
        if withinDoubleClickInterval && onItem {
            statusItemGestureView.doubleClickDetected()
        }
    }

    // MARK: - 菜单

    private func setUpMenu() {
        menu.autoenablesItems = false   // 勾选状态由我们自己维护，才能如实反映 caffeinate 进程的状态
        menu.delegate = self

        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        for toggle in CaffeinateController.Toggle.allCases {
            guard let item = toggleItems[toggle] else { continue }
            item.submenu = makeOptionsMenu(for: toggle)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        sleepDisplayItem.target = self
        menu.addItem(sleepDisplayItem)
        menu.addItem(.separator())
        loginItemItem.target = self
        menu.addItem(loginItemItem)
        menu.addItem(.separator())
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func makeOptionsMenu(for toggle: CaffeinateController.Toggle) -> NSMenu {
        let submenu = NSMenu(title: "")
        submenu.autoenablesItems = false
        choiceItems[toggle] = []
        for choice in Self.options {
            let item = NSMenuItem(title: choice.title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            choiceByItem[ObjectIdentifier(item)] = (toggle, choice.option)
            choiceItems[toggle]?.append(item)
            submenu.addItem(item)
            if choice.endsGroup { submenu.addItem(.separator()) }
        }
        return submenu
    }

    /// 每次菜单弹出前刷新，菜单里显示的同样是此刻的真实状态。
    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshStatusItem()   // 顺手校准图标（例如菜单栏深浅色变了而 KVO 没触发）
        refreshMenu()
        startTickerIfNeeded()

        Task { await refreshLoginItemStatus() }
    }

    func menuDidClose(_ menu: NSMenu) {
        ticker?.invalidate()
        ticker = nil
    }

    /// 菜单开着的时候每秒刷新一次剩余时间
    private var ticker: Timer?

    private func startTickerIfNeeded() {
        guard ticker == nil,
              CaffeinateController.Toggle.allCases.contains(where: { caffeinate.deadline(of: $0) != nil })
        else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshMenu() }
        }
        // 菜单的跟踪循环运行在 eventTracking 模式下，加到 common 模式定时器才会在菜单开着时触发
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    /// 刷新菜单里的文字和勾选：弹出前、开关变化时、菜单开着时每秒
    private func refreshMenu() {
        let now = Date()
        var parts: [String] = []
        for toggle in CaffeinateController.Toggle.allCases {
            let option = caffeinate.option(of: toggle)
            let name = Self.name(of: toggle)

            if let item = toggleItems[toggle] {
                item.state = option == .off ? .off : .on
                var title = "强制\(name)"
                if let deadline = caffeinate.deadline(of: toggle) {
                    title += " · 剩 \(Self.minutesLeft(until: deadline, now: now))"
                }
                item.title = title
                for (item, choice) in zip(choiceItems[toggle] ?? [], Self.options) {
                    item.state = choice.option == option ? .on : .off
                }
            }

            switch option {
            case .off:
                break
            case .always:
                if let since = caffeinate.startDate(of: toggle) {
                    parts.append("\(name) · 常开 · 已持续 \(Self.elapsed(since: since, to: now))")
                }
            case .timed:
                if let deadline = caffeinate.deadline(of: toggle) {
                    parts.append("\(name) · 剩余 \(Self.clock(until: deadline, now: now))")
                }
            }
        }
        statusLine.title = parts.isEmpty ? "未开启强制，按系统设置休眠" : parts.joined(separator: "　　")
        applyLoginItemStatus()
    }

    private static func name(of toggle: CaffeinateController.Toggle) -> String {
        switch toggle {
        case .preventSystemSleep: "不进入睡眠"
        case .preventDisplaySleep: "不熄屏"
        }
    }

    /// 悬停提示里一个开关的现状
    private static func detail(of toggle: CaffeinateController.Toggle, in caffeinate: CaffeinateController) -> String {
        guard caffeinate.isEnabled(toggle) else { return "关" }
        guard let deadline = caffeinate.deadline(of: toggle) else { return "开（常开）" }
        return "开（剩 \(minutesLeft(until: deadline, now: Date()))）"
    }

    private static func elapsed(since start: Date, to now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(start) / 60))
        if minutes < 1 { return "不到 1 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分"
    }

    /// 不足一分钟向上取整，免得还剩几秒的时候显示"剩 0 分钟"
    private static func minutesLeft(until deadline: Date, now: Date) -> String {
        let minutes = max(0, Int((deadline.timeIntervalSince(now) / 60).rounded(.up)))
        if minutes < 1 { return "不到 1 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分"
    }

    /// 27:12 这样的倒计时
    private static func clock(until deadline: Date, now: Date) -> String {
        let seconds = max(0, Int((deadline.timeIntervalSince(now)).rounded(.up)))
        let hours = seconds / 3600, minutes = seconds % 3600 / 60, rest = seconds % 60
        if hours > 0 { return "\(hours):\(String(format: "%02d", minutes)):\(String(format: "%02d", rest))" }
        return String(format: "%02d:%02d", minutes, rest)
    }

    // MARK: - 动作

    @objc private func choose(_ sender: NSMenuItem) {
        guard let choice = choiceByItem[ObjectIdentifier(sender)] else { return }
        do {
            try caffeinate.set(choice.toggle, to: choice.option)
        } catch {
            showAlert("无法启动 caffeinate：\(error.localizedDescription)")
        }
    }

    @objc private func sleepDisplayNow() {
        Task {
            do {
                try await DisplaySleep.now()
            } catch {
                showAlert(error.localizedDescription)
            }
        }
    }

    @objc private func toggleLoginItem() {
        if loginItemStatus == .needsApproval {
            LoginItem.openSystemSettings()
            return
        }
        let wanted = loginItemStatus != .enabled
        Task {
            do {
                try await LoginItem.setEnabled(wanted)
                UserDefaults.standard.set(wanted, forKey: Self.loginItemWantedKey)
            } catch {
                showAlert("设置开机自动启动失败：\(error.localizedDescription)")
            }
            await refreshLoginItemStatus()
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - 登录项

    /// 首次启动默认打开开机自启动；之后尊重用户在菜单里的选择，
    /// 并在注册丢失时（例如重新安装、重新签名后）自动补注册。
    private func restoreLoginItem() {
        let wanted = UserDefaults.standard.object(forKey: Self.loginItemWantedKey) as? Bool ?? true
        guard wanted else { return }

        Task {
            if await LoginItem.currentStatus() == .disabled {
                try? await LoginItem.setEnabled(true)
            }
            await refreshLoginItemStatus()
        }
    }

    private func refreshLoginItemStatus() async {
        let status = await LoginItem.currentStatus()
        guard status != loginItemStatus else { return }
        loginItemStatus = status
        applyLoginItemStatus()
    }

    private func applyLoginItemStatus() {
        loginItemItem.state = loginItemStatus == .enabled ? .on : .off
        loginItemItem.title = loginItemStatus == .needsApproval
            ? "开机自动启动（需在系统设置中允许）"
            : "开机自动启动"
    }

    // MARK: - 提示

    private func showAlert(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "caffeinate-tool"
        alert.informativeText = message
        alert.runModal()
    }
}
