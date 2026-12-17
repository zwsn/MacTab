import AppKit
import MacTabCore

/// 两级 MRU:
/// - App 级用 pid 做 key,数据源是系统激活通知,不经过 AX,绝对可靠——保证 App 间顺序永远是最近使用优先。
/// - 窗口级通过切换器提交提升,并在同步快照时对齐当前前台 App 的主窗口(复用同一快照的 AX 引用,避免 CFEqual 不等)。
@MainActor
final class MRUTracker {
    private var appOrder = MRUOrder<pid_t>()
    private var windowOrder = MRUOrder<WindowIdentity>()
    private var lastKnownMainByPID: [pid_t: WindowIdentity] = [:]
    private var lastCommitTimeByPID: [pid_t: Date] = [:]

    init() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.appOrder.promote(app.processIdentifier)
            }
        }
        nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let pid = app.processIdentifier
                self?.appOrder.remove(pid)
                self?.lastKnownMainByPID.removeValue(forKey: pid)
                self?.lastCommitTimeByPID.removeValue(forKey: pid)
            }
        }
    }

    /// 切换器提交:同时提升 App 级与窗口级。
    func promote(_ window: SwitcherWindow) {
        let pid = window.app.processIdentifier
        appOrder.promote(pid)
        windowOrder.promote(window.identity)
        lastKnownMainByPID[pid] = window.identity
        lastCommitTimeByPID[pid] = Date()
    }

    /// 会话开始时把当前前台 App 提到队首,保证列表第 1 项是当前 App。
    func promoteFrontmost() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        appOrder.promote(app.processIdentifier)
    }

    /// 同步各 App 当前的焦点主窗口(若用户通过鼠标或 Cmd+` 在 App 内切窗,使其主窗口排在组内首位)。
    /// 若刚刚(0.5s 内)通过切换器提交过该 App,保留切换器选中的窗口(反最小化可能尚在进行中)。
    func syncMainWindows(from discovered: [SwitcherWindow]) {
        let now = Date()
        for window in discovered where window.isMain && !window.isMinimized {
            let pid = window.app.processIdentifier
            if let lastCommit = lastCommitTimeByPID[pid], now.timeIntervalSince(lastCommit) < 0.5 {
                continue
            }
            if lastKnownMainByPID[pid] != window.identity {
                lastKnownMainByPID[pid] = window.identity
                windowOrder.promote(window.identity)
            }
        }
    }

    func sorted(_ windows: [SwitcherWindow]) -> [SwitcherWindow] {
        mruTwoTierSorted(
            windows,
            appOrder: appOrder,
            itemOrder: windowOrder,
            appID: { $0.app.processIdentifier },
            itemID: \.identity
        )
    }
}
