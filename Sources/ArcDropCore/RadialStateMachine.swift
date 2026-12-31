import Foundation
import CoreGraphics

/// 确定性时钟驱动的雷达状态机（不缩小向外生长 + 统一悬停展开规则）
public final class RadialStateMachine {
    public let config: RadialConfig
    public private(set) var roots: [RadialNode] = []
    public private(set) var snapshot = RadialSnapshot()

    public var onHaptic: ((HapticEvent) -> Void)?
    public var onLoadChildren: ((RadialNode) -> [RadialNode])?

    private var dragStartPoint: CGPoint?
    private var dragStartTime: TimeInterval?
    private var childrenByParentID: [String: [RadialNode]] = [:]

    /// 当前层级栈：levels[0] = 根目录（depth 1），levels[k] = 第 k+1 层节点列表
    private var levels: [[RadialNode]] = []
    /// 每层被展开的父节点索引（count == levels.count - 1）
    private var selectedIndices: [Int] = []

    private var hoverStartTime: TimeInterval?
    private var pendingBranch: (ringDepth: Int, index: Int, since: TimeInterval)?
    private var lastTransitionTime: TimeInterval = -100

    public init(config: RadialConfig = RadialConfig(), roots: [RadialNode] = []) {
        self.config = config
        self.roots = roots
        self.levels = roots.isEmpty ? [] : [roots]
        rebuildRings()
    }

    public func updateRoots(_ newRoots: [RadialNode]) {
        self.roots = newRoots
        self.childrenByParentID.removeAll()
        self.levels = newRoots.isEmpty ? [] : [newRoots]
        self.selectedIndices = []
        rebuildRings()
    }

    // MARK: - 拖拽生命周期

    public func beginDrag(urls: [URL], at point: CGPoint, now: TimeInterval) {
        guard !urls.isEmpty else { return }
        snapshot = RadialSnapshot()
        snapshot.phase = .dragDetected
        snapshot.draggedURLs = urls
        snapshot.depth = 1
        snapshot.trashUnlocked = false
        snapshot.panelOpacity = 1.0
        dragStartPoint = point
        dragStartTime = now
        resetToRootLevel()
        rebuildRings()
    }

    @discardableResult
    public func evaluateActivation(cursor: CGPoint, now: TimeInterval) -> Bool {
        if snapshot.phase == .visible || snapshot.phase == .armedToDrop || snapshot.phase == .fadingOut {
            return true
        }
        guard snapshot.phase == .dragDetected,
              let startPt = dragStartPoint,
              let startAt = dragStartTime else {
            return false
        }
        let dist = hypot(cursor.x - startPt.x, cursor.y - startPt.y)
        let elapsed = now - startAt
        if dist >= config.activationDistance || elapsed >= config.activationDelay {
            snapshot.phase = .visible
            snapshot.lastTransition = .none
            rebuildRings()
            return true
        }
        return false
    }

    public func presentImmediately(urls: [URL] = [], now: TimeInterval) {
        snapshot = RadialSnapshot()
        snapshot.phase = .visible
        snapshot.draggedURLs = urls
        snapshot.depth = 1
        snapshot.trashUnlocked = false
        snapshot.panelOpacity = 1.0
        resetToRootLevel()
        lastTransitionTime = now - config.transitionCooldown
        rebuildRings()
    }

    public func dismissForCurrentDrag() {
        snapshot.phase = .dismissedForDrag
        clearHover()
        snapshot.panelOpacity = 0
    }

    public func endDrag() {
        snapshot = RadialSnapshot()
        dragStartPoint = nil
        dragStartTime = nil
        resetToRootLevel()
        rebuildRings()
    }

    // MARK: - 指针更新与定时推进

    public func updateCursor(localPoint: CGPoint, center: CGPoint, now: TimeInterval) {
        guard snapshot.phase == .visible || snapshot.phase == .armedToDrop || snapshot.phase == .fadingOut else {
            return
        }

        let zone = RadialGeometryEngine.hitTest(
            point: localPoint,
            center: center,
            rings: snapshot.rings,
            depth: snapshot.depth,
            config: config
        )

        switch zone {
        case .dismissOutside:
            dismissForCurrentDrag()

        case .fadeBand(let opacity):
            snapshot.phase = .fadingOut
            snapshot.panelOpacity = opacity
            clearHover()

        case .centerTrash:
            snapshot.phase = snapshot.armed && snapshot.hoveredTrash ? .armedToDrop : .visible
            snapshot.panelOpacity = 1.0
            pendingBranch = nil
            guard snapshot.trashUnlocked else {
                clearHover()
                return
            }
            if !snapshot.hoveredTrash {
                snapshot.hoveredSectorID = nil
                snapshot.hoveredSectorNode = nil
                snapshot.hoveredTrash = true
                snapshot.chargeProgress = 0
                snapshot.armed = false
                hoverStartTime = now
                onHaptic?(.sectorEnter)
            }
            advanceCharge(now: now)

        case .sector(let ringDepth, let node):
            snapshot.panelOpacity = 1.0
            if !snapshot.trashUnlocked {
                snapshot.trashUnlocked = true
                onHaptic?(.trashUnlocked)
            }

            if snapshot.hoveredSectorID != node.id {
                snapshot.hoveredSectorID = node.id
                snapshot.hoveredSectorNode = node
                snapshot.hoveredTrash = false
                snapshot.chargeProgress = 0
                snapshot.armed = false
                snapshot.phase = .visible
                hoverStartTime = now
                onHaptic?(.sectorEnter)
            }

            // 统一悬停展开规则（任意层级均相同）：
            // 若当前扇区尚未作为本层展开分支（或它是叶子目录但外层仍展开），悬停 130ms 后自动展开/切换/收起外层
            let levelIdx = ringDepth - 1
            if levels.indices.contains(levelIdx),
               let idx = levels[levelIdx].firstIndex(where: { $0.id == node.id }) {
                let hasDeeperRings = levels.count > ringDepth
                let currentSelected = selectedIndices.indices.contains(levelIdx) ? selectedIndices[levelIdx] : -1
                let canExpand = node.hasChildren && ringDepth < config.maxDepth
                let needsUpdate = (canExpand && idx != currentSelected) || (!canExpand && hasDeeperRings)

                if needsUpdate {
                    if pendingBranch?.ringDepth != ringDepth || pendingBranch?.index != idx {
                        pendingBranch = (ringDepth, idx, now)
                    }
                } else {
                    pendingBranch = nil
                }
            } else {
                pendingBranch = nil
            }

            advanceCharge(now: now)

        case .deadGap:
            snapshot.phase = .visible
            snapshot.panelOpacity = 1.0
            clearHover()
        }
    }

    public func tick(now: TimeInterval) {
        guard snapshot.phase == .visible || snapshot.phase == .armedToDrop else { return }

        if let pending = pendingBranch,
           now - pending.since >= config.expandHoverDuration,
           now - lastTransitionTime >= config.transitionCooldown {
            pendingBranch = nil
            applyBranch(atRingDepth: pending.ringDepth, toNodeIndex: pending.index, now: now)
        }

        advanceCharge(now: now)
    }

    public func setCopyMode(_ enabled: Bool) {
        snapshot.isCopyMode = enabled
    }

    public enum DropTarget: Equatable, Sendable {
        case folder(RadialNode, isCopy: Bool)
        case trash
    }

    public func commitDrop() -> DropTarget? {
        guard snapshot.armed else { return nil }
        if snapshot.hoveredTrash && snapshot.trashUnlocked {
            onHaptic?(.dropCommitted)
            return .trash
        }
        if let node = snapshot.hoveredSectorNode {
            onHaptic?(.dropCommitted)
            return .folder(node, isCopy: snapshot.isCopyMode)
        }
        return nil
    }

    // MARK: - 内部辅助

    private func resetToRootLevel() {
        levels = roots.isEmpty ? [] : [roots]
        selectedIndices = []
        hoverStartTime = nil
        pendingBranch = nil
        lastTransitionTime = -100
    }

    private func clearHover() {
        snapshot.hoveredSectorID = nil
        snapshot.hoveredSectorNode = nil
        snapshot.hoveredTrash = false
        snapshot.chargeProgress = 0
        snapshot.armed = false
        hoverStartTime = nil
        pendingBranch = nil
    }

    private func advanceCharge(now: TimeInterval) {
        guard let start = hoverStartTime else { return }
        if snapshot.hoveredTrash {
            let progress = min(1.0, max(0.0, (now - start) / config.trashConfirmDuration))
            snapshot.chargeProgress = progress
            let wasArmed = snapshot.armed
            snapshot.armed = progress >= 1.0
            if snapshot.armed {
                snapshot.phase = .armedToDrop
                if !wasArmed { onHaptic?(.armed) }
            }
            return
        }

        guard snapshot.hoveredSectorNode != nil else { return }
        let progress = min(1.0, max(0.0, (now - start) / config.sectorConfirmDuration))
        snapshot.chargeProgress = progress
        let wasArmed = snapshot.armed
        snapshot.armed = progress >= 1.0

        if snapshot.armed {
            snapshot.phase = .armedToDrop
            if !wasArmed { onHaptic?(.armed) }
        }
    }

    private func applyBranch(atRingDepth ringDepth: Int, toNodeIndex nodeIndex: Int, now: TimeInterval) {
        let levelIdx = ringDepth - 1
        guard levels.indices.contains(levelIdx),
              levels[levelIdx].indices.contains(nodeIndex) else { return }

        let prevDepth = levels.count
        let parent = levels[levelIdx][nodeIndex]
        levels = Array(levels.prefix(levelIdx + 1))
        selectedIndices = Array(selectedIndices.prefix(levelIdx))

        if parent.hasChildren && ringDepth < config.maxDepth {
            let children = ensureChildrenLoaded(for: parent)
            if !children.isEmpty {
                levels.append(children)
                selectedIndices.append(nodeIndex)
            }
        }

        let newDepth = levels.count
        if newDepth > prevDepth {
            snapshot.lastTransition = .expandedToDepth2
        } else if newDepth < prevDepth {
            snapshot.lastTransition = .collapsedToDepth1
        } else {
            snapshot.lastTransition = .switchedBranch
        }
        lastTransitionTime = now
        // 不重置 hoveredSectorID / hoverStartTime / chargeProgress，确保本层充能零中断
        rebuildRings()
        onHaptic?(.layerChanged)
    }

    private func ensureChildrenLoaded(for parent: RadialNode) -> [RadialNode] {
        if let cached = childrenByParentID[parent.id] {
            return cached
        }
        let loaded = onLoadChildren?(parent) ?? []
        childrenByParentID[parent.id] = loaded
        return loaded
    }

    private func rebuildRings() {
        snapshot.rings = RadialGeometryEngine.computeTelescopingRings(
            levels: levels,
            selectedIndices: selectedIndices,
            config: config
        )
        snapshot.depth = max(1, levels.count)
        snapshot.activeParentIndex = selectedIndices.first
        snapshot.activePathIDs = selectedIndices.enumerated().compactMap { offset, nodeIdx in
            guard levels.indices.contains(offset), levels[offset].indices.contains(nodeIdx) else { return nil }
            return levels[offset][nodeIdx].id
        }
    }
}
