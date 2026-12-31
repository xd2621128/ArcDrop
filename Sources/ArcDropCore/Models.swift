import Foundation
import CoreGraphics

/// 全局几何与手感参数配置（不缩小、逐层向外生长模式）
public struct RadialConfig: Equatable, Sendable {
    public var cancelCenterRadius: CGFloat = 36
    public var trashOrbRadius: CGFloat = 28
    public var halfGap: CGFloat = 2.6
    public var cornerRadius: CGFloat = 6.5

    /// 第 1 层固定半径（展开多层后保持原位不缩小）
    public var depth1InnerRadius: CGFloat = 42
    public var depth1OuterRadius: CGFloat = 124
    /// 后续每一层固定间距与径向厚度
    public var subRingGap: CGFloat = 6
    public var subRingThickness: CGFloat = 72
    public var maxDepth: Int = 4

    /// 兼容属性：第 1 层外半径
    public var outerRadius: CGFloat { depth1OuterRadius }
    /// 最大画布半径（用于分配透明浮窗尺寸）
    public var maxCanvasRadius: CGFloat {
        depth1OuterRadius + CGFloat(max(0, maxDepth - 1)) * (subRingGap + subRingThickness)
    }

    /// 悬停展开下一层 / 切换分支的统一时长（秒）
    public var expandHoverDuration: TimeInterval = 0.13
    /// 超出当前最外层后的橡皮筋淡出带宽度（超过则隐身）
    public var fadeBandWidth: CGFloat = 64

    /// 悬停充能确认时长（秒）
    public var sectorConfirmDuration: TimeInterval = 0.25
    public var trashConfirmDuration: TimeInterval = 0.45
    /// 层级切换冷却锁（秒）
    public var transitionCooldown: TimeInterval = 0.12

    /// 拖拽激活防抖阈值
    public var activationDistance: CGFloat = 20
    public var activationDelay: TimeInterval = 0.12

    /// 外环最大张角（弧度）
    public var subRingMaxSpanRadians: CGFloat = 0.86 * .pi
    /// 屏幕边缘安全边距
    public var screenEdgeMargin: CGFloat = 24

    public init() {}
}

/// 雷达图中的单个文件夹节点
public struct RadialNode: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let url: URL
    public let symbolName: String
    public let accentHex: String
    public let depth: Int
    public var hasChildren: Bool

    public init(
        id: String? = nil,
        title: String,
        url: URL,
        symbolName: String = "folder.fill",
        accentHex: String = "#60A5FA",
        depth: Int = 1,
        hasChildren: Bool = false
    ) {
        self.id = id ?? url.standardizedFileURL.path
        self.title = title
        self.url = url.standardizedFileURL
        self.symbolName = symbolName
        self.accentHex = accentHex
        self.depth = depth
        self.hasChildren = hasChildren
    }
}

/// 单个扇区的极坐标几何信息
public struct SectorGeometry: Identifiable, Equatable, Sendable {
    public let id: String
    public let node: RadialNode
    public let startAngle: CGFloat
    public let endAngle: CGFloat
    public let midAngle: CGFloat
    public let innerRadius: CGFloat
    public let outerRadius: CGFloat
    public let halfGap: CGFloat
    public let cornerRadius: CGFloat

    public init(
        node: RadialNode,
        startAngle: CGFloat,
        endAngle: CGFloat,
        innerRadius: CGFloat,
        outerRadius: CGFloat,
        halfGap: CGFloat,
        cornerRadius: CGFloat
    ) {
        self.id = node.id
        self.node = node
        self.startAngle = startAngle
        self.endAngle = endAngle
        self.midAngle = (startAngle + endAngle) * 0.5
        self.innerRadius = innerRadius
        self.outerRadius = outerRadius
        self.halfGap = halfGap
        self.cornerRadius = cornerRadius
    }
}

/// 单层同心圆环布局
public struct RingLayout: Equatable, Sendable {
    public let depth: Int
    public let innerRadius: CGFloat
    public let outerRadius: CGFloat
    public let isCompressed: Bool
    public let sectors: [SectorGeometry]

    public init(
        depth: Int,
        innerRadius: CGFloat,
        outerRadius: CGFloat,
        isCompressed: Bool,
        sectors: [SectorGeometry]
    ) {
        self.depth = depth
        self.innerRadius = innerRadius
        self.outerRadius = outerRadius
        self.isCompressed = isCompressed
        self.sectors = sectors
    }
}

/// 极坐标命中结果
public enum HitZone: Equatable, Sendable {
    case centerTrash
    case sector(depth: Int, node: RadialNode)
    case fadeBand(opacity: Double)
    case dismissOutside
    case deadGap
}

/// 层级切换动画提示
public enum LayerTransition: Equatable, Sendable {
    case none
    case expandedToDepth2
    case collapsedToDepth1
    case switchedBranch
}

/// 触控板反馈事件
public enum HapticEvent: Equatable, Sendable {
    case sectorEnter
    case armed
    case trashUnlocked
    case layerChanged
    case dropCommitted
}

/// 投放操作类型
public enum TransferOperation: String, Equatable, Sendable {
    case move
    case copy
    case trash
}

/// 状态机对外渲染快照
public struct RadialSnapshot: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case dragDetected
        case visible
        case armedToDrop
        case fadingOut
        case dismissedForDrag
    }

    public var phase: Phase = .idle
    public var depth: Int = 1
    public var activeParentIndex: Int? = nil
    public var activePathIDs: [String] = []
    public var rings: [RingLayout] = []
    public var hoveredSectorID: String? = nil
    public var hoveredSectorNode: RadialNode? = nil
    public var hoveredTrash: Bool = false
    public var trashUnlocked: Bool = false
    public var isCopyMode: Bool = false
    public var chargeProgress: Double = 0
    public var armed: Bool = false
    public var panelOpacity: Double = 1.0
    public var draggedURLs: [URL] = []
    public var lastTransition: LayerTransition = .none

    public init() {}
}

/// 文件移动记录（用于撤销）
public struct MoveRecord: Identifiable, Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let source: URL
        public let destination: URL

        public init(source: URL, destination: URL) {
            self.source = source
            self.destination = destination
        }
    }

    public let id: UUID
    public let timestamp: Date
    public let destinationTitle: String
    public let items: [Item]
    public let operation: TransferOperation
    public var wasTrash: Bool { operation == .trash }

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        destinationTitle: String,
        items: [Item],
        wasTrash: Bool = false,
        operation: TransferOperation? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.destinationTitle = destinationTitle
        self.items = items
        self.operation = operation ?? (wasTrash ? .trash : .move)
    }
}
