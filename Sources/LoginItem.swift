import Foundation
import ServiceManagement

/// 开机自启动：把本应用注册为系统"登录项"（macOS 13+ 的 SMAppService）。
/// 注册后会出现在"系统设置 → 通用 → 登录项与扩展"里，用户在那里也能开关。
enum LoginItem {
    enum Status: Equatable {
        case enabled
        /// 用户在系统设置里关掉了，需要去那里重新允许
        case needsApproval
        case disabled
    }

    // 查询状态和注册都是同步的 XPC 调用。这两个函数是 nonisolated async，
    // 在主线程之外执行，菜单弹出时不会被系统守护进程的响应速度卡住。
    static func currentStatus() async -> Status {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .needsApproval
        default: .disabled
        }
    }

    static func setEnabled(_ enabled: Bool) async throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try await SMAppService.mainApp.unregister()
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
