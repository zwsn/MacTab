<p align="center">
  <img src="MacTab/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="110" height="110" alt="MacTab App Icon" />
</p>

<h1 align="center">MacTab</h1>

<p align="center">
  <strong>轻量、零延迟的 macOS 原生窗口级切换器。</strong><br/>
  基于纯原生 Swift、AppKit、AXObserver 与 WindowServer 构建 — 无第三方依赖，直接替代系统 ⌘+Tab。
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-000000?style=flat-square&logo=apple" alt="macOS 14.0+" />
  <img src="https://img.shields.io/badge/Swift-Native-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift Native" />
  <img src="https://img.shields.io/badge/Dependencies-Zero-2EA44F?style=flat-square" alt="Zero Dependencies" />
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-GPL--3.0-blue?style=flat-square" alt="GPL-3.0 License" />
  </a>
</p>

---

## 核心特性

- **窗口级切换与两级 MRU 排序**
  - 按窗口而非仅按 App 切换，同一 App 的多个窗口聚集在一起；App 间按最近激活排序，组内按最近使用窗口排序。
  - 结合 `isMain` 主窗口状态对齐，即使通过鼠标点击或 `⌘+\`` 在同 App 内切换窗口，排序依然保持准确。
- **事件驱动持久注册表（0 ms 呼出读取）**
  - `WindowRegistry` 在专用后台线程通过 `AXObserver` 持续监听窗口创建、销毁、最小化、反最小化、标题与焦点变化，并结合 `NSWorkspace` 通知维护内存快照。
  - 按下快捷键时 `0 ms` 直接读取内存快照，消除临时全量扫描带来的延迟；极快轻敲 `⌘+Tab` 并松开时直接完成切换，不闪烁面板。
- **独立高优先级热键线程**
  - `CGEventTap` 运行在独立的 `.userInteractive` 后台线程，通过 `OSAllocatedUnfairLock` 在微秒级裁决事件，不受主线程 UI 渲染阻塞或触发超时禁用。
  - 严格匹配主修饰键，不会误劫持 `⌘+⌥+Tab`、`⌘+⌃+Tab` 等组合键；`tapDisabled` 异常恢复时自动校验修饰键状态防止卡住。
- **纯 AppKit 原生零闪烁面板**
  - 使用 `NSVisualEffectView`（`.hudWindow`）与 `NSView` / `CALayer` 控件池同步布局，选区高亮与滚动 `O(1)` 更新，多行超出屏幕高度 `80%` 时平滑垂直滚动。
  - 底部状态栏显示当前选中项的完整 **`App 名称 · 窗口标题`**，图标角标提示 **已最小化 / 已隐藏 / 其他桌面** 状态。
  - 鼠标需移动 $\ge 3\text{pt}$ 后才响应悬停选中（避免屏幕中央静止指针误抢焦点），点击面板外区域自动取消。
- **跨桌面追踪与稳健最小化唤醒**
  - 借助 `SkyLight` / `HIServices` 获取 `CGWindowID` 与 Space 归属，保留其他桌面及全屏窗口的真实 `AXUIElement` 句柄与标题，自动剔除不隶属于任何 Space 的系统幽灵窗（如 `AutoFill`、`500×500` 离屏容器等）。
  - 支持对隐藏态 App（`⌘+H`）先解隐等待、最小化窗口轮询确认并二次 `AXRaise` 置前，以及无在屏窗口时通过 LaunchServices `openApplication` 发送 `reopen` 兜底唤醒（包括无标题标准窗口如 `系统设置`、`网易云音乐` 等）。
- **菜单栏常驻与可定制外观**
  - `LSUIElement` 无 Dock 图标形态运行，提供设置窗口支持：快捷键预设（`⌘+Tab` / `⌥+Tab`）、登录时启动（`SMAppService`）、面板最大宽度（`30%–100%`）、垂直位置（`10%–90%`）、图标大小（`32–128 pt`）、文字大小（`9–18 pt`）与最大文字数量（`2–20`）。

---

## 快捷键与操作

| 操作 | 效果 |
|---|---|
| `⌘ + Tab`（或预设的 `⌥ + Tab`） | 呼出面板并选中下一个窗口；极快轻敲松开直接切回上一窗口 |
| `+ ⇧ (Shift)` | 反向循环选中上一个窗口 |
| `←` `→` `↑` `↓` | 在窗口网格中左右环绕、上下跨行移动选区 |
| 松开修饰键 / `Return` / 小键盘 `Enter` / 单击条目 | 立即切换到选中的窗口 |
| `Esc` / 点击面板外部 | 取消本次切换并关闭面板 |

---

## 系统要求与权限说明

- **系统要求**：macOS 14.0 (Sonoma) 或更高版本（构建需安装 Xcode）。
- **系统权限**：**仅需「辅助功能（Accessibility）」权限**（用于拦截全局快捷键以及枚举/激活其他 App 窗口）。
  - 不读取 `kCGWindowName`，**无需**屏幕录制权限。
  - 唤醒兜底使用 LaunchServices `openApplication`，**无需**自动化（AppleEvents）权限。
- **技术实现透明说明**：
  - [SkyLightBridge.swift](MacTab/SkyLightBridge.swift) 通过 `dlopen` / `dlsym` 动态加载系统 `SkyLight` 与 `HIServices` 中的未公开符号，以实现跨 Space 窗口追踪、`CGWindowID` 精确单窗聚焦与 Remote Token 窗口恢复；若相关符号在未来系统版本不可用，会自动降级回公开 AX / AppKit 路径。
  - 因需通过 Accessibility API 控制其他进程窗口，工程关闭了 App Sandbox，仅用于本地自用或独立分发，不面向 Mac App Store 上架。

---

## 构建、测试与打包

### 1. 克隆仓库

```bash
git clone https://github.com/zwsn/MacTab.git
cd MacTab
```

### 2. 运行核心库单元测试

```bash
swift test --package-path MacTabCore
```

### 3. 编译 Debug 版本

```bash
xcodebuild -project MacTab.xcodeproj -scheme MacTab -configuration Debug -derivedDataPath build build
```

### 4. 编译 Release 并打包 DMG

```bash
./scripts/build_dmg.sh
```

完成后会在 `build/` 目录下生成安装包（例如 `build/MacTab_1.3.dmg`）。

> [!TIP]
> - **签名配置**：工程默认配置了原开发者的 `DEVELOPMENT_TEAM`。外部开发者可在 Xcode 的 **Signing & Capabilities** 中切换为自己的开发团队，或在 `xcodebuild` 命令末尾追加 `CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO` 进行本地无证书构建。
> - **权限刷新**：更新或覆盖 `/Applications/MacTab.app` 后若应用签名发生变化，请在「系统设置 → 隐私与安全性 → 辅助功能」中将 MacTab 开关重新关闭再开启一次。

---

## 项目结构

```text
MacTab/
├── MacTab/                      # 主应用源码（事件拦截、窗口注册表、AppKit 面板、激活器与设置页）
│   ├── AppDelegate.swift
│   ├── HotkeyInterceptor.swift  # 独立线程 CGEventTap 热键拦截
│   ├── WindowRegistry.swift     # AXObserver + NSWorkspace 事件驱动持久注册表
│   ├── WindowDiscovery.swift    # AX 批量属性枚举与 CGWindowList 过滤协调
│   ├── SkyLightBridge.swift     # SkyLight / HIServices 动态桥接（跨 Space 追踪与精确聚焦）
│   ├── WindowActivator.swift    # 窗口激活、解隐、反最小化轮询与 reopen 兜底
│   ├── SwitcherController.swift # 会话状态机与坐标同步
│   ├── SwitcherPanelView.swift  # 纯 AppKit 面板视图与单元格池
│   └── ...
├── MacTabCore/                  # 纯 Swift 核心逻辑包与 XCTest 单元测试
│   ├── Sources/MacTabCore/      # DisplayTitle / MRUOrder / TwoTierSort / SwitcherEngine / PanelLayout / WindowFilterRules
│   └── Tests/MacTabCoreTests/
├── scripts/
│   └── build_dmg.sh             # Release 编译与 DMG 打包脚本
├── docs/                        # 早期 v1 阶段的设计与实现计划归档文档（当前实现已重构升级）
├── LICENSE                      # GNU General Public License v3.0
└── README.md
```

---

## 开源协议

本项目基于 [GNU General Public License v3.0](LICENSE) 开源。
