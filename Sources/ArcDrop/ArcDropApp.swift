import SwiftUI
import AppKit
import ServiceManagement
import ArcDropCore

@MainActor
final class AppController: ObservableObject {
    @Published var isAccessibilityGranted: Bool = DragMonitor.isAccessibilityTrusted
    @Published var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @Published var favoritesStatus: FavoritesStatus = .fallback
    @Published var lastMoveRecord: MoveRecord?
    @Published var rootCount: Int = 0

    let repository = FolderRepository()
    let fileMover = FileMover()
    let haptics = HapticEngine()
    let stateMachine: RadialStateMachine
    let overlayController: OverlayPanelController
    let undoHUD = UndoHUDController()
    let dragMonitor: DragMonitor

    init() {
        let roots = repository.loadDefaultRoots()
        self.rootCount = roots.count
        self.favoritesStatus = repository.lastStatus
        self.stateMachine = RadialStateMachine(roots: roots)
        self.overlayController = OverlayPanelController(stateMachine: stateMachine, haptics: haptics)
        self.dragMonitor = DragMonitor(stateMachine: stateMachine, overlayController: overlayController)

        self.stateMachine.onLoadChildren = { [weak self] parent in
            self?.repository.listSubfolders(of: parent.url, depth: parent.depth + 1) ?? []
        }

        self.overlayController.onCommitDrop = { [weak self] target, urls in
            self?.handleDrop(target: target, urls: urls)
        }

        self.undoHUD.onUndo = { [weak self] record in
            self?.undo(record)
        }

        self.dragMonitor.start()
    }

    func refreshStatus() {
        isAccessibilityGranted = DragMonitor.isAccessibilityTrusted
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSSound.beep()
        }
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled)
        if status == .requiresApproval,
           let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func reloadRoots() {
        repository.clearCache()
        let roots = repository.loadDefaultRoots()
        rootCount = roots.count
        favoritesStatus = repository.lastStatus
        stateMachine.updateRoots(roots)
    }

    func chooseCustomRoots() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "选择要放入第一层雷达的文件夹（最多 7 个）"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "设为根目录"
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            repository.saveCustomRoots(Array(panel.urls.prefix(7)))
            reloadRoots()
        }
    }

    func resetToFinderFavorites() {
        repository.clearCustomRoots()
        reloadRoots()
    }

    func togglePreview() {
        if overlayController.isVisible {
            overlayController.hide()
            stateMachine.endDrag()
            return
        }
        stateMachine.presentImmediately(urls: [], now: ProcessInfo.processInfo.systemUptime)
        overlayController.show(at: NSEvent.mouseLocation, preview: true)
    }

    func undoLastMove() {
        guard let record = lastMoveRecord else { return }
        undo(record)
    }

    private func handleDrop(target: RadialStateMachine.DropTarget, urls: [URL]) {
        do {
            let record: MoveRecord
            switch target {
            case .folder(let node, let isCopy):
                if isCopy {
                    record = try fileMover.copy(urls: urls, to: node.url, destinationTitle: node.title)
                } else {
                    record = try fileMover.move(urls: urls, to: node.url, destinationTitle: node.title)
                }
            case .trash:
                record = try fileMover.moveToTrash(urls: urls)
            }
            if !record.items.isEmpty {
                lastMoveRecord = record
                undoHUD.show(record: record)
            }
        } catch {
            NSSound.beep()
        }
    }

    private func undo(_ record: MoveRecord) {
        do {
            try fileMover.undo(record)
            if lastMoveRecord?.id == record.id {
                lastMoveRecord = nil
            }
        } catch {
            NSSound.beep()
        }
    }
}

@main
struct ArcDropApp: App {
    @StateObject private var controller = AppController()

    var body: some Scene {
        MenuBarExtra("ArcDrop", systemImage: "circle.hexagongrid") {
            VStack(alignment: .leading, spacing: 4) {
                Text("ArcDrop · \(controller.rootCount) 个常用目录")
                    .font(.headline)
                Text(controller.favoritesStatus.descriptionText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("按住 ⌥ Option 拖动：复制文件")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if controller.favoritesStatus == .permissionDeniedFallback {
                    Divider()
                    Text("自动读取 Finder 个人收藏需要「完全磁盘访问」权限，你也可以直接选择自定义根目录。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("打开完全磁盘访问设置…") {
                        DragMonitor.openFullDiskAccessSettings()
                    }
                }

                if !controller.isAccessibilityGranted {
                    Divider()
                    Text("需要「辅助功能」权限以监听全局文件拖拽")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("打开辅助功能设置…") {
                        DragMonitor.promptAccessibilityIfNeeded()
                        DragMonitor.openAccessibilitySettings()
                    }
                    Button("刷新权限状态") {
                        controller.refreshStatus()
                    }
                }
            }

            Divider()

            Button(controller.overlayController.isVisible ? "隐藏雷达预览" : "预览雷达面板（测试）") {
                controller.togglePreview()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])

            Button("选择自定义根目录…") {
                controller.chooseCustomRoots()
            }

            if case .custom = controller.favoritesStatus {
                Button("恢复同步 Finder 个人收藏") {
                    controller.resetToFinderFavorites()
                }
            } else {
                Button("重新读取 Finder 个人收藏") {
                    controller.reloadRoots()
                }
            }

            if let record = controller.lastMoveRecord {
                let verb: String = switch record.operation {
                case .trash: "移到废纸篓"
                case .copy: "复制到 \(record.destinationTitle)"
                case .move: "移动到 \(record.destinationTitle)"
                }
                Button("撤销：\(verb)") {
                    controller.undoLastMove()
                }
                .keyboardShortcut("z", modifiers: [.command])
            }

            Divider()

            Toggle("开机自动启动", isOn: Binding(
                get: { controller.launchAtLogin },
                set: { controller.setLaunchAtLogin($0) }
            ))

            Divider()

            Button("退出 ArcDrop") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: [.command])
        }
    }
}
