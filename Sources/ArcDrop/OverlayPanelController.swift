import AppKit
import SwiftUI
import ArcDropCore

/// 接管系统文件拖拽的透明置顶浮窗控制器
@MainActor
final class OverlayPanelController {
    let stateMachine: RadialStateMachine
    let viewModel: RadialViewModel
    let haptics: HapticEngine
    var onCommitDrop: ((RadialStateMachine.DropTarget, [URL]) -> Void)?

    private var panel: NSPanel?
    private var hostingView: DragDestinationHostingView?
    private var tickTimer: Timer?
    private var currentScreenCenter: CGPoint = .zero
    private var isPreviewMode: Bool = false
    private var lastSyncedRings: [RingLayout] = []

    private var panelSize: CGFloat {
        (stateMachine.config.maxCanvasRadius + 24) * 2
    }

    init(
        stateMachine: RadialStateMachine,
        viewModel: RadialViewModel? = nil,
        haptics: HapticEngine? = nil
    ) {
        self.stateMachine = stateMachine
        self.viewModel = viewModel ?? RadialViewModel(config: stateMachine.config)
        self.haptics = haptics ?? HapticEngine()

        self.stateMachine.onHaptic = { [weak self] event in
            self?.haptics.play(event)
        }
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func show(at screenCursor: CGPoint, preview: Bool = false) {
        isPreviewMode = preview
        ensurePanel()
        guard let panel else { return }

        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(screenCursor) }) ?? NSScreen.main ?? NSScreen.screens[0]
        let clamped = RadialGeometryEngine.clampedCenter(
            cursor: screenCursor,
            visibleFrame: targetScreen.visibleFrame,
            radius: stateMachine.config.outerRadius,
            margin: stateMachine.config.screenEdgeMargin
        )
        currentScreenCenter = clamped

        let origin = NSPoint(x: clamped.x - panelSize * 0.5, y: clamped.y - panelSize * 0.5)
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: panelSize, height: panelSize)), display: true)
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()

        // 合成首帧光标命中评估，避免 NSPanel 弹出瞬间需要移动 1px 才触发
        updateCursor(screenPoint: screenCursor)
        syncSnapshot()
        startTickTimer()
    }

    func updateCursor(screenPoint: CGPoint) {
        guard let panel, panel.isVisible else { return }
        // 基于逻辑中心 currentScreenCenter 计算相对坐标，确保面板滑移回屏内动画期间命中稳定不抖动
        let half = panelSize * 0.5
        let localX = (screenPoint.x - currentScreenCenter.x) + half
        let localY = (currentScreenCenter.y - screenPoint.y) + half // AppKit Y向上 -> SwiftUI Y向下
        let center = CGPoint(x: half, y: half)
        stateMachine.setCopyMode(NSEvent.modifierFlags.contains(.option))
        stateMachine.updateCursor(localPoint: CGPoint(x: localX, y: localY), center: center, now: ProcessInfo.processInfo.systemUptime)

        if stateMachine.snapshot.phase == .dismissedForDrag {
            hide()
            return
        }
        syncSnapshot()
    }

    func performDrop() -> Bool {
        let urls = stateMachine.snapshot.draggedURLs
        let target = stateMachine.commitDrop()
        hide()
        stateMachine.endDrag()
        syncSnapshot()

        if let target, !urls.isEmpty {
            onCommitDrop?(target, urls)
            return true
        }
        return false
    }

    func syncCopyMode(_ enabled: Bool) {
        stateMachine.setCopyMode(enabled)
        syncSnapshot()
    }

    func hide() {
        stopTickTimer()
        panel?.orderOut(nil)
        isPreviewMode = false
    }

    private func ensurePanel() {
        if panel != nil { return }

        let size = NSSize(width: panelSize, height: panelSize)
        let p = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isMovable = false
        p.acceptsMouseMovedEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        let rootView = RadialOverlayView(model: viewModel)
        let host = DragDestinationHostingView(rootView: rootView)
        host.frame = NSRect(origin: .zero, size: size)
        host.registerForDraggedTypes([.fileURL])
        host.onDragUpdated = { [weak self] screenPoint in
            self?.updateCursor(screenPoint: screenPoint)
        }
        host.onPerformDrop = { [weak self] in
            self?.performDrop() ?? false
        }
        host.onDragExited = { [weak self] in
            self?.updateCursor(screenPoint: NSEvent.mouseLocation)
        }
        host.isCopyModeProvider = { [weak self] in
            self?.stateMachine.snapshot.isCopyMode ?? false
        }

        p.contentView = host
        self.panel = p
        self.hostingView = host
    }

    private func startTickTimer() {
        stopTickTimer()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                self.stateMachine.setCopyMode(NSEvent.modifierFlags.contains(.option))
                if self.isPreviewMode {
                    self.updateCursor(screenPoint: NSEvent.mouseLocation)
                }
                self.stateMachine.tick(now: now)
                self.syncSnapshot()
            }
        }
    }

    private func stopTickTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func syncSnapshot() {
        let snap = stateMachine.snapshot
        if snap.rings != lastSyncedRings {
            lastSyncedRings = snap.rings
            keepExpandedRingsOnScreen(rings: snap.rings)
        }
        viewModel.apply(snapshot: snap)
    }

    /// 当多层展开导致任意一侧即将超出屏幕 visibleFrame 时，平滑将面板推回屏幕内
    private func keepExpandedRingsOnScreen(rings: [RingLayout]) {
        guard let panel, panel.isVisible, !rings.isEmpty else { return }
        guard let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(currentScreenCenter) }) ?? NSScreen.main ?? NSScreen.screens.first else {
            return
        }

        let adjusted = RadialGeometryEngine.adjustedScreenCenter(
            currentCenter: currentScreenCenter,
            rings: rings,
            visibleFrame: targetScreen.visibleFrame,
            trashRadius: stateMachine.config.trashOrbRadius,
            margin: 16
        )

        guard hypot(adjusted.x - currentScreenCenter.x, adjusted.y - currentScreenCenter.y) > 0.5 else {
            return
        }
        currentScreenCenter = adjusted
        let newOrigin = NSPoint(x: adjusted.x - panelSize * 0.5, y: adjusted.y - panelSize * 0.5)
        let targetFrame = NSRect(origin: newOrigin, size: NSSize(width: panelSize, height: panelSize))
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(targetFrame, display: true)
        }
    }
}

/// 承载 SwiftUI 雷达视图并接管 NSDraggingDestination 回调
final class DragDestinationHostingView: NSHostingView<RadialOverlayView> {
    var onDragUpdated: ((CGPoint) -> Void)?
    var onPerformDrop: (() -> Bool)?
    var onDragExited: (() -> Void)?
    var isCopyModeProvider: (() -> Bool)?

    private var currentDragOperation: NSDragOperation {
        (isCopyModeProvider?() == true) ? .copy : .move
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDragUpdated?(NSEvent.mouseLocation)
        return currentDragOperation
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDragUpdated?(NSEvent.mouseLocation)
        return currentDragOperation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragExited?()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onPerformDrop?() ?? false
    }
}
