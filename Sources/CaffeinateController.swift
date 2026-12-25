import Foundation

/// 每个"强制"开关对应一个 `caffeinate` 子进程，由它持有电源断言。
/// 开关的状态就是"对应的子进程是否还活着"，所以图标反映的是真实状态，
/// 而不是一个记下来的布尔值——caffeinate 被别处杀掉，图标也会跟着变。
@MainActor
final class CaffeinateController {
    enum Toggle: CaseIterable {
        /// `caffeinate -i -s`：阻止系统空闲睡眠；接着电源时进一步阻止一切睡眠（-s 只在接通电源时生效）
        case preventSystemSleep
        /// `caffeinate -d`：阻止显示器熄屏
        case preventDisplaySleep

        fileprivate var arguments: [String] {
            switch self {
            case .preventSystemSleep: ["-i", "-s"]
            case .preventDisplaySleep: ["-d"]
            }
        }
    }

    /// 开关的开启方式
    enum Option: Equatable {
        case off
        /// 常开：直到手动关闭
        case always
        /// 定时：到了时长自动取消
        case timed(TimeInterval)
    }

    /// 状态变化时在主线程回调。
    var onChange: (() -> Void)?

    private static let caffeinate = URL(fileURLWithPath: "/usr/bin/caffeinate")

    private var processes: [Toggle: Process] = [:]
    private var startedAt: [Toggle: Date] = [:]
    /// 定时开启时选定的时长；常开或关闭时为 nil
    private var durations: [Toggle: TimeInterval] = [:]
    /// 应用这边的到点计时（caffeinate 自己的 -t 是另一道保险）
    private var expiryTasks: [Toggle: Task<Void, Never>] = [:]
    /// 已经发出终止信号、还在等退出的进程（保证这期间 Process 对象不被释放）
    private var retiring: [Int32: Process] = [:]

    func isEnabled(_ toggle: Toggle) -> Bool {
        processes[toggle] != nil
    }

    func option(of toggle: Toggle) -> Option {
        guard processes[toggle] != nil else { return .off }
        return durations[toggle].map { .timed($0) } ?? .always
    }

    /// 该开关这次打开的时间；没打开时为 nil。
    func startDate(of toggle: Toggle) -> Date? {
        startedAt[toggle]
    }

    /// 定时开启时的截止时刻；常开或关闭时为 nil。
    func deadline(of toggle: Toggle) -> Date? {
        guard let duration = durations[toggle], let start = startedAt[toggle] else { return nil }
        return start + duration
    }

    func set(_ toggle: Toggle, to option: Option) throws {
        switch option {
        case .off: try setEnabled(toggle, false)
        case .always: try setEnabled(toggle, true)
        case .timed(let seconds): try setEnabled(toggle, true, for: seconds)
        }
    }

    /// `duration` 为 nil 表示常开；给了时长就是定时，到点自动取消。
    func setEnabled(_ toggle: Toggle, _ enabled: Bool, for duration: TimeInterval? = nil) throws {
        if enabled {
            // 同一种开启方式不必重来；换了方式（常开 ↔ 定时，或换一个时长）就重启子进程
            if processes[toggle] != nil {
                guard durations[toggle] != duration else { return }
                try setEnabled(toggle, false)
            }

            let process = Process()
            process.executableURL = Self.caffeinate
            // -t <秒>：到时间释放断言并退出。应用这边也会到点结束它，两边谁先到都一样。
            let timeout = duration.map { ["-t", String(Int($0.rounded()))] } ?? []
            // -w <本应用 pid>：本应用一旦消失（崩溃、被强杀），caffeinate 随之退出并释放断言，
            // 不会留下一个没人管的"永不睡眠"。
            process.arguments = toggle.arguments + timeout + ["-w", String(ProcessInfo.processInfo.processIdentifier)]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { [weak self] finished in
                let pid = finished.processIdentifier
                Task { @MainActor in self?.processDidExit(pid: pid) }
            }
            try process.run()
            processes[toggle] = process
            startedAt[toggle] = Date()
            durations[toggle] = duration

            if let duration {
                expiryTasks[toggle] = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(duration))
                    guard !Task.isCancelled else { return }
                    self?.expire(toggle)
                }
            }
        } else {
            guard let process = processes.removeValue(forKey: toggle) else { return }
            startedAt[toggle] = nil
            durations[toggle] = nil
            expiryTasks[toggle]?.cancel()
            expiryTasks[toggle] = nil

            let pid = process.processIdentifier
            retiring[pid] = process
            process.terminate()
            // caffeinate 收到 SIGTERM 就会退出；万一没有，1 秒后强杀，保证"关"是真的关了
            Task {
                try? await Task.sleep(for: .seconds(1))
                guard let process = retiring[pid], process.isRunning else { return }
                kill(pid, SIGKILL)
            }
        }
        onChange?()
    }

    /// 退出应用前调用：立即释放所有断言（不等 -w 轮询）。
    func stopAll() {
        for toggle in Toggle.allCases {
            try? setEnabled(toggle, false)
        }
    }

    /// 定时到了：取消这个开关。
    private func expire(_ toggle: Toggle) {
        guard processes[toggle] != nil else { return }
        try? setEnabled(toggle, false)
    }

    private func processDidExit(pid: Int32) {
        retiring[pid] = nil
        guard let toggle = Toggle.allCases.first(where: { processes[$0]?.processIdentifier == pid }) else { return }
        processes[toggle] = nil
        startedAt[toggle] = nil
        durations[toggle] = nil
        expiryTasks[toggle]?.cancel()
        expiryTasks[toggle] = nil
        onChange?()
    }
}

struct DisplaySleepError: LocalizedError {
    let status: Int32

    var errorDescription: String? {
        "pmset displaysleepnow 执行失败（退出码 \(status)）"
    }
}

enum DisplaySleep {
    /// 立即熄屏。caffeinate 没有"关显示器"的功能，这一项用同属电源管理的 pmset 实现；
    /// 它只关显示器，不碰任何睡眠断言。
    static func now() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let status: Int32 = await withCheckedContinuation { continuation in
            process.terminationHandler = { finished in
                continuation.resume(returning: finished.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: -1)
            }
        }
        guard status == 0 else { throw DisplaySleepError(status: status) }
    }
}
