import AppKit

// 同一时间只保留一个实例：登录项启动之后如果又被手动打开一次，不要再多出一个图标和一组 caffeinate
let bundleIdentifier = Bundle.main.bundleIdentifier ?? ""
if !bundleIdentifier.isEmpty {
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    if !others.isEmpty { exit(0) }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // 菜单栏应用：不占 Dock、不抢前台
let delegate = AppDelegate()
app.delegate = delegate
app.run()
