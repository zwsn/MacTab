import AppKit
import MacTabCore

/// 两级 MRU:
/// - App 级用 pid 做 key,数据源是系统激活通知,不经过 AX,绝对可靠——保证 App 间顺序永远是最近使用优先。
/// - 窗口级只在通过本切换器提交时更新:提交目标的 AX 引用来自快照列表,跨快照身份稳定
///   (kAXFocusedWindow 读出的元素与列表元素可能 CFEqual 不等,实测访达即如此,故不用激活通知更新窗口级)。
@MainActor
final class MRUTracker {
    private var appOrder = MRUOrder<pid_t>()
    private var windowOrder = MRUOrder<WindowIdentity>()

    init() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.appOrder.promote(app.processIdentifier)
            }
        }
    }

    /// 切换器提交:同时提升 App 级与窗口级。
    func promote(_ window: SwitcherWindow) {
        appOrder.promote(window.app.processIdentifier)
        windowOrder.promote(window.identity)
    }

    /// 会话开始时把当前前台 App 提到队首,保证列表第 1 项是当前 App。
    func promoteFrontmost() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        appOrder.promote(app.processIdentifier)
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
