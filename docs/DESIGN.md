# ArcDrop 架构与设计文档

> 版本：v0.1（设计草案）  
> 目标平台：macOS 14.0+（Sonoma 及以上）  
> 技术栈：Swift 5.9+ · SwiftUI + AppKit  
> 分发方式：独立分发（DMG + Developer ID 签名与公证，非 App Sandbox）

---

## 1. 产品概述与设计目标

**ArcDrop** 是一款原生 macOS 文件快速归档工具。用户在任意应用中拖起文件或文件夹时，鼠标所在位置会自动浮现一个**望远镜式多级径向菜单（雷达图）**；通过悬停读条确认投放、向外推展开子目录、向内退返回上级或拉出范围自动隐身，实现单手、一步到位的文件移动体验。

### 设计原则

- **零学习成本，纯单手直觉**：拖起真实文件即自动呼出，无需记忆快捷键；拉出范围自动让路给系统原生拖拽。
- **零误操作安心感**：扇区内必须悬停读满确认进度条才允许投放；未读满松手或退回圆心盲区均安全取消。
- **恒定半径，越深越紧凑**：采用望远镜式同心圆（Telescoping Concentric Rings），无论深入几层，总半径始终锁定在舒适上限内，避免撑爆屏幕。
- **原生轻量质感**：基于 SwiftUI `Canvas` + AppKit `NSVisualEffectView`（毛玻璃 Vibrancy），配合 `NSHapticFeedbackManager` 触控板微震反馈。
- **独立分发优先**：避开 Mac App Store 强制沙盒对全局拖拽监听和任意目录文件移动的限制，保证开箱即用的系统级体验。

---

## 2. 交互与几何设计规范

### 2.1 触发与过滤规则

为避免日常短距离调整图标或拖文字/网页元素时误触，激活管线依次经过三道过滤：

| 过滤层级 | 规则 | 默认参数 | 说明 |
| :--- | :--- | :--- | :--- |
| 类型过滤 | 仅响应 `NSPasteboard(name: .drag)` 包含 `.fileURL` 的拖拽 | 强制开启 | 拖文字、标签页、设计图层均不触发 |
| 启动防抖 | 位移或持续时间满足其一才浮现 | `>= 20pt` 或 `>= 120ms` | 过滤点击选中文件时的轻微手抖 |
| 会话锁定 | 用户按 `Esc` 或拖出淡出边界后锁定本次拖拽 | `dismissedForCurrentDrag = true` | 直到下一次 `mouseUp` 才解除锁定，避免反复弹出 |

### 2.2 望远镜式同心圆几何

无论当前处于第几层，雷达图外半径始终控制在 `R_max = 220pt` 以内，并根据鼠标所在屏幕的 `NSScreen.visibleFrame` 自动向屏幕内侧钳制（留出 `24pt` 安全边距）。

- **圆心废纸篓（防误删折返解锁）**：`r < 34pt`。放置一颗小巧的深色磨砂玻璃珠（`r <= 28pt`），不显示「取消 / 返回」文字。
  - **刚弹出初始锁定**：`hasLeftCenter = false`，图标呈低对比锁定态，原地悬停或松手绝不充能、直接**安全取消**。
  - **滑出解锁 + 折返 `450ms` 充能**：光标移入外圈任意扇区后解锁（珊瑚红描边）；折返圆心后启动 `450ms` 圆形径向红光充能 + 外圈脉冲，读满后松手调用 `NSWorkspace.shared.recycle` 移到废纸篓。
- **第 1 层（根环：Finder 个人收藏）**：
  - 外圈纯用于 **Finder 边栏「个人收藏（Favorites）」**（最多取 6~8 项；若无法读取或为空，则回退为 `桌面 / 文稿 / 下载 / iCloud 云盘 / 图片`）。
  - 偏好设置中支持手动增删、拖拽排序或覆盖默认项。
- **第 2 层及以上（按需展开 + 内环直投）**：
  - 仅在鼠标推入某个包含子文件夹的扇区外沿热区时展开。
  - **祖先压缩**：旧的内层平滑向圆心收缩为细环（仅保留图标，径向厚度约 `24pt`），作为可回退、也可直接投放的圆弧面包屑；更早的层级可进一步收敛。
  - **内环可直投 + 外环顺手预展开（方案 A）**：在第 2 层及以上状态，光标移入内环任意父文件夹时**立刻启动 `250ms` 径向充能**（原地松手即可直接投进该父文件夹本体，一步到位）；同时停留 `130ms` 后，外环**局部刷新**展开该父文件夹的子目录，不打断内环正在进行的充能。若该父文件夹无子目录（如「桌面」），则在原地充能直投的同时清空外环。若用户继续在内环**读满 `250ms`**，则自动收起外层并舒展回完整第 1 层（同时保持 `armed = true` 高亮就绪，松手无缝直投）。
  - **可展开子目录提示（渐变拉手短弧）**：含子文件夹的扇区在外弧内侧 `4.8pt` 处绘制一条极细（`1.65pt`）短圆弧，两端通过线性渐变柔和消融（常态白微光 `0% → 62% → 0%`，悬停转为扇区主题色 + 柔光）；无子文件夹的叶子扇区完全留白。
  - **层级切换阻尼微动画**：层级展开与收起采用 `180~200ms` 阻尼过渡（SwiftUI `.spring(response: 0.22, dampingFraction: 0.82)`）：`1层 → 2层` 内环轻收（`scale 1.08 → 1`）、外环柔和绽放（`scale 0.86 → 1` + 淡入）；`2层 → 1层` 舒展弹回（`scale 0.90 → 1`），圆心废纸篓球独立于动画层保持绝对静止。
  - **动态张角**：子环以父扇区中心角为对称轴，动态张开至 `120° ~ 180°`（默认 `140°`），确保子扇区足够宽、易瞄准。
  - **数量上限**：每层最多展示 `7` 个子文件夹 + `1` 个“更多”槽位（按最近修改时间或自定义排序）。
- **视觉风格与扇区几何（无底盘独立磨砂瓦片）**：
  - **去掉整块黑色大圆底盘**：每个圆角扇区本身作为独立的**深色磨砂毛玻璃瓦片**悬浮于桌面，扇区间 `5pt` 缝隙、圆心与多层展开后的空白区域完全透空，高对比度且轻盈不遮挡 Finder。
  - **等宽平行扇区缝隙**：不使用固定角度差（避免内窄外宽的 V 形豁口），而是按恒定缝宽 `g = 5pt`（`d = g / 2`）分别计算内外弧角内缩：`deltaIn = asin(d / rIn)`、`deltaOut = asin(d / rOut)`，并给扇区四角增加圆角 `rCorner = 6pt ~ 8pt`。

### 2.3 悬停确认进度条

进度条语义确定为 **「确认可投放」**：

- **默认时长**：`250ms`（偏好设置支持 `150ms ~ 400ms`）。
- **视觉表现（径向充能 / Radial Sweep）**：悬停时，裁切在圆角等宽扇区内部，由扇区主题色半透明光波从内弧（`rIn`）向外弧（`rOut`）平滑扩张充能（废纸篓使用珊瑚红色系）；读满后扇区外边框锁定为精致微光高亮，图标轻放大，不添加额外的小光点指示器。
- **交互约束**：
  - 充能未满前松手 → **安全取消**，不移动文件。
  - 充能读满（进入 `ArmedToDrop` 状态）→ 触发 `NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)`，此时松手立即执行移动。
  - 鼠标离开当前扇区 → 充能进度立即清零。

### 2.4 径向分区与滞回规则

以圆心到鼠标的极径 `r` 划分五个交互带（设当前雷达外半径为 `R`，默认 `220pt`）：

| 半径区间 | 名称 | 行为 |
| :--- | :--- | :--- |
| `0 ~ 34pt` | 圆心废纸篓（折返解锁） | 刚弹出时锁定（松手安全取消）；滑出外圈后解锁，折返充能 `450ms` 读满松手移到废纸篓 |
| `34pt ~ 0.85R`（当前活跃环内） | 悬停确认区 | 命中扇区后启动 `250ms` 进度条，读满进入可投放态 |
| `0.85R ~ 1.0R` | 外沿展开热区 | 若当前扇区含子文件夹，平滑推入下一层并压缩内环；配 `200ms` 动画锁与向内回退滞回间距，防止边界抽搐 |
| `1.0R ~ 1.35R` | 橡皮筋淡出带 | 透明度随距离从 `1.0` 线性插值到 `0.15`，提示用户继续外甩将收起雷达 |
| `> 1.35R` | 自动隐身区 | 隐藏面板，把拖拽控制权还给系统，并置 `dismissedForCurrentDrag = true` |

> **防边界抽搐（Hysteresis + Cooldown）**：触发“深入下级”和“退回上级”的半径不重合，必须明确退入已压缩父环的内部才触发返回；每次层级缩放动画（约 `200ms`）期间锁定反向切换。

### 2.5 防误切保护（Safe Corridor）

由于外环张角（如 `140°`）大于单个父扇区角度（如 `60°`），鼠标从父扇区斜向滑往边缘子扇区时，可能短暂擦过相邻父扇区。为此引入双重保护：

1. **切换防抖**：鼠标移入相邻父扇区后，需停留满 `130ms` 才真正切换展开分支。
2. **径向速度判定**：检测到鼠标位移矢量明显朝外（径向分量 > 切向分量且 `dr/dt > 0`）时，短暂锁定当前父分支。

---

## 3. 系统架构设计

```mermaid
flowchart TD
    subgraph Shell["AppShell 层"]
        Menu["MenuBarExtra 菜单栏入口"]
        Prefs["Preferences 偏好设置"]
        Onboard["Permissions 权限引导"]
    end

    subgraph Input["输入与窗口层"]
        Monitor["DragMonitor 全局拖拽监听"]
        Panel["OverlayPanelController 透明 NSPanel"]
    end

    subgraph Core["核心引擎层"]
        SM["RadialStateMachine 状态机"]
        Geo["RadialGeometryEngine 极坐标与望远镜布局"]
        Repo["FolderRepository 目录读取与缓存"]
    end

    subgraph UI["渲染与反馈层"]
        Renderer["RadialRenderer SwiftUI Canvas"]
        Haptic["HapticEngine 触控板震动"]
        HUD["UndoHUD 撤销提示浮条"]
    end

    subgraph IO["文件操作层"]
        Mover["FileMover 移动与冲突处理"]
    end

    Monitor -->|"拖拽开始/位移/结束/fileURL"| SM
    Panel -->|"NSDraggingDestination 回调"| SM
    SM -->|"请求子目录"| Repo
    SM -->|"计算环布局与命中区"| Geo
    Geo -->|"RingLayout / HitResult"| SM
    SM -->|"状态快照"| Renderer
    SM -->|"状态切换事件"| Haptic
    SM -->|"确认投放 URL 与目标目录"| Mover
    Mover -->|"MoveRecord"| HUD
    Prefs -->|"配置参数与根目录"| SM
    Prefs -->|"配置根目录"| Repo
    Onboard -->|"辅助功能权限状态"| Monitor
    Renderer -.->|"挂载内容视图"| Panel
    Menu --> Prefs
    Menu --> Onboard
```

### 模块职责与关键 API

| 模块 | 核心职责 | 关键系统 API |
| :--- | :--- | :--- |
| `AppShell` | 常驻菜单栏图标、设置窗口、权限引导页 | `MenuBarExtra`, `Settings`, `AXIsProcessTrustedWithOptions` |
| `DragMonitor` | 监听全局鼠标按下/拖拽/松手与 `Esc` 键，校验剪贴板是否含 `.fileURL` | `NSEvent.addGlobalMonitorForEvents`, `NSPasteboard(name: .drag)` |
| `OverlayPanelController` | 管理无边框透明置顶浮窗、屏幕边界钳制、接管系统拖拽会话 | `NSPanel` (`.nonactivatingPanel`, `.floating`), `NSDraggingDestination` |
| `RadialStateMachine` | 驱动核心状态流转、悬停读条计时、层级栈管理、防抖与动画锁 | Swift Concurrency / `MainActor`, `DispatchSourceTimer` 或 `CADisplayLink` |
| `RadialGeometryEngine` | 纯函数计算望远镜式环半径、扇区张角、极坐标命中测试与淡出透明度 | `atan2`, `hypot`, `CGRect` 屏幕钳制 |
| `RadialRenderer` | 绘制同心圆扇区、图标文字、进度弧、毛玻璃背板与过渡动画 | SwiftUI `Canvas`, `NSVisualEffectView`, `withAnimation(.spring)` |
| `FolderRepository` | 读取 Finder「个人收藏」作为默认根环、异步读取子目录、过滤隐藏文件、LRU 缓存与图标提取 | `com.apple.LSSharedFileList.FavoriteItems.sfl3`, `FileManager.contentsOfDirectory`, `NSWorkspace.shared.icon(forFile:)` |
| `FileMover` | 执行同盘/跨盘移动、同名冲突处理、维护内存撤销栈 | `FileManager.moveItem`, `NSWorkspace.shared.recycle` |
| `HapticEngine` | 在扇区切换、进度读满、层级缩放、取消时输出轻震反馈 | `NSHapticFeedbackManager` |
| `UndoHUD` | 移动完成后在屏幕底部/光标附近短驻展示“已移动到 X”与“撤销”按钮 | `NSPanel`, SwiftUI Toast View |

---

## 4. 状态机与核心时序

### 4.1 交互状态机

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> DragDetected: "检测到左键拖拽且含 fileURL"
    DragDetected --> Idle: "松手或未达防抖阈值"
    DragDetected --> RadarVisible: "位移 >= 20pt 或持续 >= 120ms"
    DragDetected --> DismissedForDrag: "按 Esc"

    RadarVisible --> ArmedToDrop: "扇区内悬停满 250ms"
    ArmedToDrop --> RadarVisible: "移出当前扇区或进入下级"
    ArmedToDrop --> MovingFile: "松手 performDragOperation"

    RadarVisible --> RadarVisible: "进入外沿热区展开下级或退回父环"
    RadarVisible --> Idle: "圆心取消或进度未满松手"
    RadarVisible --> FadingOut: "1.0R < r <= 1.35R"
    FadingOut --> RadarVisible: "退回 r <= 1.0R"
    FadingOut --> DismissedForDrag: "r > 1.35R 或按 Esc"
    FadingOut --> Idle: "松手"

    RadarVisible --> DismissedForDrag: "按 Esc"
    DismissedForDrag --> Idle: "mouseUp 解锁"

    MovingFile --> Idle: "移动完成并触发 UndoHUD"
```

### 4.2 单次拖拽移动时序

```mermaid
sequenceDiagram
    participant Finder
    participant Monitor as DragMonitor
    participant Panel as OverlayPanel
    participant SM as RadialStateMachine
    participant Mover as FileMover
    participant HUD as UndoHUD

    Finder->>Monitor: 用户拖起 report.pdf
    Monitor->>Monitor: 检查 pasteboard 含 .fileURL 且达防抖阈值
    Monitor->>SM: startDrag(urls, anchorPoint)
    SM->>Panel: show(centeredAt: clampedPoint)
    Panel->>SM: 合成初始光标命中评估
    Finder->>Panel: draggingUpdated(location)
    Panel->>SM: updateCursor(location)
    Note over SM: 外沿热区推入子目录并压缩父环
    Note over SM: 扇区内悬停 250ms 读满进度条 + 轻震
    Finder->>Panel: performDragOperation()
    Panel->>SM: commitDrop()
    SM->>Panel: hide()
    SM->>Mover: move(urls, to: targetFolder)
    Mover-->>HUD: 显示 3s 撤销提示条
```

---

## 5. 核心数据模型

```swift
import Foundation
import CoreGraphics

/// 用户配置或同步自 Finder 个人收藏的根目录槽位
struct RootSlot: Identifiable, Codable, Equatable {
    enum Kind: String, Codable, Equatable {
        case folder
        case trash
    }

    let id: UUID
    var kind: Kind = .folder
    var title: String
    var folderURL: URL
    var bookmarkData: Data?
    var sortOrder: Int
}

/// 雷达图中的单个节点（根目录或子目录）
struct RadialNode: Identifiable, Equatable {
    let id: String              // 规范化路径
    let title: String
    let url: URL
    let depth: Int
    var hasChildren: Bool
    var children: [RadialNode]? // 懒加载缓存
}

/// 单层同心圆环的几何布局结果
struct RingLayout: Equatable {
    let depth: Int
    let innerRadius: CGFloat
    let outerRadius: CGFloat
    let startAngle: CGFloat     // 弧度
    let endAngle: CGFloat       // 弧度
    let isCompressed: Bool      // 是否为已收缩的祖先环
    let sectors: [SectorGeometry]
}

struct SectorGeometry: Identifiable, Equatable {
    let id: String
    let node: RadialNode
    let startAngle: CGFloat
    let endAngle: CGFloat
    let midAngle: CGFloat
}

/// 极坐标命中测试结果
enum HitZone: Equatable {
    case cancelCenter
    case sectorBody(depth: Int, sectorID: String)
    case expandRim(depth: Int, sectorID: String)
    case fadeBand(opacity: Double)
    case dismissOutside
}

/// 雷达状态机对外快照
struct RadialSnapshot: Equatable {
    var phase: Phase = .idle
    var depthStack: [RadialNode] = []
    var rings: [RingLayout] = []
    var hoveredSectorID: String?
    var armedProgress: Double = 0       // 0.0 ~ 1.0
    var panelOpacity: Double = 1.0
    var draggedCount: Int = 0

    enum Phase: Equatable {
        case idle
        case dragDetected
        case visible
        case armedToDrop
        case fadingOut
        case dismissedForDrag
        case moving
    }
}

/// 用于撤销的文件移动记录
struct MoveRecord: Identifiable {
    let id: UUID
    let timestamp: Date
    let items: [(source: URL, destination: URL)]
}
```

---

## 6. 关键技术难点与规避方案

1. **macOS 全局事件权限**
   - 监听其他应用中的鼠标拖拽通常需要 **辅助功能（Accessibility）** 权限。首次启动通过 `Onboard` 引导用户授权，并提供清晰的权限状态检测与一键跳转系统设置按钮。
2. **`NSPanel` 弹出瞬间的 1px 滞后**
   - 透明浮窗刚盖住鼠标时，系统有时需要指针再移动 `1px` 才会回调 `draggingEntered(_:)`。解决方式是在 `show(centeredAt:)` 后立即读取当前 `NSEvent.mouseLocation` 执行一次**合成命中评估**，保证首帧响应即时。
3. **多显示器坐标转换与贴边钳制**
   - AppKit 使用左下角原点屏幕坐标，而 SwiftUI `Canvas` 使用左上角原点局部坐标。统一在 `OverlayPanelController` 边界做坐标转换，并基于当前鼠标所在 `NSScreen.visibleFrame` 钳制圆心位置，避免菜单被屏幕边缘或 Dock 裁切。
4. **跨卷移动与同名冲突**
   - `FileManager.default.moveItem` 在跨磁盘分区时可能退化为拷贝+删除且失败时需清理残余。封装 `FileMover` 提供统一的冲突策略（默认“自动重命名保留两者”，可扩展“覆盖”或“跳过”），并在移动成功后记录完整 `(source, destination)` 映射供 3~5 秒内一键撤销。
5. **边界抽搐与快速甩出体验**
   - 望远镜缩放动画期间锁定反向切换（`200ms`），并预留明确的滞回间距；对于快速拖出屏幕外的操作，确保 `dismissedForCurrentDrag` 仅在 `mouseUp` 重置，防止雷达在同一次拖拽中反复闪烁。

---

## 7. 推荐工程结构与分阶段里程碑

### 推荐目录结构

```text
ArcDrop/
├── docs/
│   └── DESIGN.md
├── Sources/
│   ├── App/
│   │   ├── ArcDropApp.swift
│   │   └── AppDelegate.swift
│   ├── Dragging/
│   │   ├── DragMonitor.swift
│   │   └── OverlayPanelController.swift
│   ├── Core/
│   │   ├── Models.swift
│   │   ├── RadialStateMachine.swift
│   │   └── RadialGeometryEngine.swift
│   ├── Storage/
│   │   ├── FolderRepository.swift
│   │   └── FileMover.swift
│   ├── UI/
│   │   ├── RadialOverlayView.swift
│   │   ├── UndoHUDView.swift
│   │   ├── PreferencesView.swift
│   │   └── PermissionsView.swift
│   └── Support/
│       └── HapticEngine.swift
└── Tests/
    └── RadialGeometryEngineTests.swift
```

### 分阶段里程碑

- **M0 · 最小闭环原型**：跑通 `DragMonitor` + 透明 `NSPanel` + 固定 6 扇区单层雷达 + `FileManager` 移动与淡出消失。
- **M1 · 手感核心**：接入 `250ms` 悬停确认进度条、望远镜式多层缩放、Safe Corridor 防抖、滞回动画锁与 `NSHapticFeedbackManager` 震动反馈。
- **M2 · 产品完备度**：菜单栏入口、根目录自定义配置（拖拽添加文件夹）、偏好设置（读条时长/半径/防抖）、同名冲突策略与 `UndoHUD` 撤销栈。
- **M3 · 打磨与分发**：毛玻璃视觉微调、多屏与边缘钳制测试、单元测试补齐、Developer ID 签名 + Notarization + DMG 打包。
