<div align="center">

<img src="Resources/AppIcon.png" alt="ArcDrop App Icon" width="116" height="116" />

# ArcDrop

**拖起即浮现，一甩即归档 —— 原生 macOS 多级径向菜单文件整理工具**

*A native macOS multi-layer radial drag-and-drop file organizer built with SwiftUI & AppKit.*

<p>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-111827?style=flat-square&logo=apple&logoColor=white" alt="macOS 14.0+" />
  <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 5.9+" />
  <img src="https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-0A84FF?style=flat-square" alt="SwiftUI + AppKit" />
  <img src="https://img.shields.io/badge/Distribution-Non--Sandboxed-34D399?style=flat-square" alt="Non-Sandboxed" />
  <img src="https://img.shields.io/badge/Tests-12%20Passing-22C55E?style=flat-square" alt="Tests" />
</p>

<p>
  <a href="#-核心特性">核心特性</a> ·
  <a href="#-交互手势">交互手势</a> ·
  <a href="#-安装与运行">安装与运行</a> ·
  <a href="#-权限说明">权限说明</a> ·
  <a href="#-项目结构">项目结构</a> ·
  <a href="docs/DESIGN.md">设计文档</a>
</p>

<br />

<img src="docs/assets/hero.png" alt="ArcDrop Radial Menu Showcase" width="100%" />

<sub>独立深色磨砂圆角瓦片悬浮于桌面 · 等宽平行透空缝隙 · 悬停即绽放多层子目录</sub>

</div>

---

## ✨ 为什么做 ArcDrop？

平时在 macOS 里整理文件，要么需要提前开好第二个 Finder 窗口，要么先丢进暂存架再二次拖出。**ArcDrop** 把它变成了一种纯粹的单手肌肉记忆：

**拖起文件 → 鼠标旁浮现雷达 → 悬停展开子目录 → 充能确认松手归档。**

没有多余的窗口，也没有打断思路的快捷键记忆——拖到范围外，它会自动隐身，把拖拽控制权完整还给系统。

---

## 🌟 核心特性

| 特性 | 说明 |
| :--- | :--- |
| **🪟 无底盘独立磨砂瓦片** | 去掉笨重的黑色大圆底盘，每个圆角扇区独立悬浮于桌面；`5pt` **等宽平行透空缝隙**（消除内窄外宽的 V 形豁口）与未展开区域完全透明，不遮挡 Finder。 |
| **🌱 不缩小多层向外生长** | 每一层保持宽敞厚度与完整图标文字，**位置永不跳动**（第 1 层 `42~124pt`，后续每层 `72pt` 宽 + `6pt` 间距，最多 4 层）。含子目录的扇区外沿常驻**渐变拉手短弧**提示。 |
| **⏱️ 悬停 `130ms` 展开 + `250ms` 径向充能** | 悬停扇区任意位置 `130ms` 自动展开下级（不打断充能）；扇区内自内弧向外弧 `250ms` **径向充能**读满 + 边框微光锁定 + **触控板轻震**，未读满松手安全取消。 |
| **📋 按住 `⌥ Option` 实时复制** | 拖拽期间（即使光标静止）按住 `⌥ Option` 立即切换为**复制模式**：扇区变为翠绿色高亮并显示 `+` 角标，系统指针同步显示绿色 `+`；撤销复制仅删除副本，源文件完好无损。 |
| **🗑️ 圆心废纸篓折返解锁** | 刚弹出时圆心废纸篓处于**锁定态**（原地松手安全取消）；滑出外圈任意扇区后自动解锁为珊瑚红描边，折返圆心停留 `450ms` 脉冲充能即可移至废纸篓。 |
| **🧭 智能贴边 & 长名防重叠** | 多层展开快触及屏幕任意边缘时，按真实包围盒自动最小量平滑推回屏内；按扇区中径弦长自动约束文字宽度并优雅截断，绝不重叠。 |
| **↩️ 撤销提示 & 开机自启** | 每次移动/复制/删除后底部浮现轻量撤销 HUD（`⌘Z` 也可撤销）；菜单栏内置 `SMAppService` **开机自动启动** 开关。 |

---

## 🧭 交互手势

```mermaid
flowchart LR
    A["拖起文件 (.fileURL)"] -->|"防抖 >= 20pt / 120ms"| B["雷达在光标旁浮现"]
    B --> C["悬停扇区"]
    C -->|"130ms"| D["展开下级子目录"]
    C -->|"250ms 充能读满"| E["松手即移动"]
    C -->|"按住 ⌥ Option"| F["松手即复制 (+)"]
    B -->|"滑出外圈 → 折返圆心 450ms"| G["移至废纸篓"]
    B -->|"甩出缓冲带 / 按 Esc"| H["隐身锁定本次拖拽"]
```

| 动作 | 效果 |
| :--- | :--- |
| 拖起文件并移动 `>= 20pt` | 在光标位置浮现 ArcDrop（非文件拖拽不触发） |
| 悬停有子目录的扇区 `130ms` | 在外圈平滑绽放下一层子目录（同层可自由切换，叶子目录自动收起外层） |
| 悬停满 `250ms` 后松手 | 触发轻震后执行**移动**，同名冲突自动重命名保留两者 |
| 按住 `⌥ Option` 并悬停满 `250ms` 松手 | 执行**复制**（绿色 `+` 视觉反馈），撤销仅移除副本 |
| 刚弹出时直接在圆心松手 | 安全取消本次操作（圆心废纸篓初始锁定） |
| 滑过外圈后折返圆心停留 `450ms` 松手 | 安全移至**废纸篓** |
| 向外拖出当前最外层缓冲带 / 按 `Esc` | 渐隐消失并锁定本次拖拽不再弹出 |
| `⌘⇧P`（菜单栏预览） | 随时唤出雷达面板调试与体验手感 |

---

## 🚀 安装与运行

### 环境要求

- **macOS 14.0**（Sonoma）及以上
- **Swift 5.9+**（已安装 Command Line Tools 或 Xcode）

### 一键打包并安装到 `/Applications`

```bash
git clone https://github.com/xd2621128/ArcDrop.git
cd ArcDrop

# 编译 Release、生成图标、签名并安装到 /Applications/ArcDrop.app
./scripts/build_app.sh --install
```

安装完成后打开 `/Applications/ArcDrop.app`（常驻顶部菜单栏网格图标，不占 Dock），并可在菜单栏中勾选 **「开机自动启动」**。

### 开发与测试

```bash
# 运行开发版
swift run ArcDrop

# 运行核心引擎单元测试（Swift Testing）
swift test
```

<details>
<summary><b>💡 进阶：避免每次重装导致权限失效（自签名证书）</b></summary>
<br />

如果使用默认的 ad-hoc 临时签名（`-`），每次重新编译后二进制指纹会变化，macOS 会认为这是一个“新 App”并使已授权的辅助功能 / 完全磁盘访问权限失效。

`./scripts/build_app.sh` 已内置固定签名证书自动检测，优先级如下：
1. 环境变量 `CODESIGN_IDENTITY`
2. 钥匙串中名为 **`ArcDrop Local`** 的自签名代码签名证书
3. 本机已有的 `Apple Development:` 证书
4. 回退到 ad-hoc 临时签名（`-`）

只需在 **钥匙串访问 → 证书助理 → 创建证书…** 中新建一个名称为 `ArcDrop Local`、类型为 **代码签名（Code Signing）** 的自签名根证书，再运行 `./scripts/build_app.sh --install` 并授权一次，以后无论怎么更新重装都不会再掉权限。

</details>

---

## 🔐 权限说明

| 权限 | 是否必需 | 用途 |
| :--- | :--- | :--- |
| **辅助功能（Accessibility）** | 必需 | 监听 Finder 及其他应用中的全局文件拖拽与 `Esc` 取消按键 |
| **完全磁盘访问（Full Disk Access）** | 可选 | 自动读取 Finder 边栏「个人收藏」作为第 1 层默认目录（不开启也可点菜单栏 **「选择自定义根目录…」** 手动指定最多 7 个常用文件夹） |

---

## 🏗️ 项目结构

```text
ArcDrop/
├── Package.swift                 # SwiftPM 配置（macOS 14+）
├── Resources/
│   ├── AppIcon.png               # 应用图标原图（浅色陶瓷 3A）
│   └── AppIcon.icns              # macOS 多分辨率图标集
├── Sources/
│   ├── ArcDropCore/              # 纯逻辑核心（无 UI 依赖，100% 可单测）
│   │   ├── Models.swift
│   │   ├── RadialGeometryEngine.swift
│   │   ├── RadialStateMachine.swift
│   │   ├── FolderRepository.swift
│   │   └── FileMover.swift
│   └── ArcDrop/                  # 原生 SwiftUI + AppKit 壳层
│       ├── ArcDropApp.swift
│       ├── DragMonitor.swift
│       ├── OverlayPanelController.swift
│       ├── RadialOverlayView.swift
│       ├── UndoHUDController.swift
│       └── HapticEngine.swift
├── Tests/ArcDropCoreTests/       # Swift Testing 单元测试（12 项）
├── scripts/
│   ├── build_app.sh              # Release 打包、固定签名与安装脚本
│   └── make_icns.swift           # macOS 圆角矩形 .icns 生成工具
└── docs/
    ├── DESIGN.md                 # 完整架构、状态机与几何设计规范
    └── assets/hero.png           # README 主视觉展示图
```

想深入了解状态机、极坐标几何推导与模块边界？请参阅 **[docs/DESIGN.md](docs/DESIGN.md)**。

---

## 🗺️ Roadmap

- [x] 全局 `.fileURL` 拖拽监听与透明 `NSPanel` 接管
- [x] 无底盘独立深色磨砂瓦片 & 等宽平行缝隙圆角扇区
- [x] 不缩小多层向外生长（最多 4 层）& 悬停 `130ms` 展开
- [x] `250ms` 径向充能 + 触控板微震 + 渐隐拉手短弧
- [x] 圆心废纸篓初始锁定与折返 `450ms` 解锁防误删
- [x] 按住 `⌥ Option` 实时复制模式与智能撤销 HUD
- [x] 自动同步 Finder 个人收藏 + 自定义根目录 + 开机自启
- [ ] 独立偏好设置窗口（拖拽排序根目录、自定义充能时长与主题色）
- [ ] 同名冲突策略选项（自动重命名 / 覆盖 / 跳过）
- [ ] Developer ID 正式签名、公证与 DMG 发布
