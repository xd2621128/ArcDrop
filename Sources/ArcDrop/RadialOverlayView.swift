import SwiftUI
import AppKit
import ArcDropCore

/// 可观测的雷达渲染模型
@MainActor
final class RadialViewModel: ObservableObject {
    @Published var snapshot: RadialSnapshot = RadialSnapshot()
    @Published var innerScale: CGFloat = 1.0
    @Published var outerScale: CGFloat = 1.0
    @Published var outerOpacity: Double = 1.0
    let config: RadialConfig

    init(config: RadialConfig = RadialConfig()) {
        self.config = config
    }

    func apply(snapshot newSnapshot: RadialSnapshot) {
        let prevDepth = snapshot.depth
        let prevPath = snapshot.activePathIDs
        snapshot = newSnapshot

        // 仅在「新增外层」或「同深度切换最外层分支」时播放外环绽放动画
        // 从有下层的文件夹切到叶子文件夹（depth 变小）时，保持当前所在环 100% 不透明，绝不闪动
        if newSnapshot.depth > prevDepth {
            outerScale = 0.94
            outerOpacity = 0.0
            withAnimation(.spring(response: 0.20, dampingFraction: 0.84)) {
                outerScale = 1.0
                outerOpacity = 1.0
            }
        } else if newSnapshot.depth == prevDepth
                    && newSnapshot.depth >= 2
                    && newSnapshot.activePathIDs.last != prevPath.last {
            outerScale = 0.94
            outerOpacity = 0.0
            withAnimation(.spring(response: 0.20, dampingFraction: 0.84)) {
                outerScale = 1.0
                outerOpacity = 1.0
            }
        } else if newSnapshot.depth < prevDepth {
            innerScale = 1.0
            outerScale = 1.0
            outerOpacity = 1.0
        }
    }
}

/// 原生深色磨砂毛玻璃封装
struct SectorVisualEffectView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct CGPathShape: Shape {
    let shapePath: Path

    init(cgPath: CGPath) {
        self.shapePath = Path(cgPath)
    }

    func path(in rect: CGRect) -> Path {
        shapePath
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: Double
        if cleaned.count == 6 {
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
        } else {
            r = 0.38; g = 0.65; b = 0.98
        }
        self.init(red: r, green: g, blue: b)
    }
}

/// 最终极简版雷达覆盖视图（无黑底盘独立磨砂瓦片 + 圆心废纸篓 + 渐变拉手短弧 + 径向充能）
struct RadialOverlayView: View {
    @ObservedObject var model: RadialViewModel

    private var canvasSize: CGFloat {
        (model.config.maxCanvasRadius + 24) * 2
    }

    private var center: CGPoint {
        CGPoint(x: canvasSize * 0.5, y: canvasSize * 0.5)
    }

    var body: some View {
        let snap = model.snapshot
        let activeOuterDepth = snap.rings.last?.depth

        ZStack {
            ForEach(snap.rings, id: \.depth) { ring in
                let isOutermost = (ring.depth == activeOuterDepth && snap.rings.count > 1)
                ringView(ring: ring, snap: snap)
                    .scaleEffect(isOutermost ? model.outerScale : model.innerScale)
                    .opacity(isOutermost ? model.outerOpacity : 1.0)
            }

            // 圆心废纸篓（独立于动画容器，始终保持绝对静止）
            centerTrashOrb(snap: snap)
        }
        .frame(width: canvasSize, height: canvasSize)
        .opacity(snap.panelOpacity)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func ringView(ring: RingLayout, snap: RadialSnapshot) -> some View {
        let pathSet = Set(snap.activePathIDs)
        ZStack {
            ForEach(ring.sectors) { sector in
                let isHovered = snap.hoveredSectorID == sector.id
                let isArmed = isHovered && snap.armed
                let isSelectedParent = pathSet.contains(sector.id)

                sectorTileView(
                    sector: sector,
                    ringDepth: ring.depth,
                    currentDepth: snap.depth,
                    maxDepth: model.config.maxDepth,
                    isCompressed: ring.isCompressed,
                    isHovered: isHovered,
                    isArmed: isArmed,
                    isCopyMode: snap.isCopyMode,
                    isSelectedParent: isSelectedParent,
                    chargeProgress: isHovered ? snap.chargeProgress : 0,
                    anyHovered: snap.hoveredSectorID != nil || snap.hoveredTrash
                )
            }
        }
    }

    @ViewBuilder
    private func sectorTileView(
        sector: SectorGeometry,
        ringDepth: Int,
        currentDepth: Int,
        maxDepth: Int,
        isCompressed: Bool,
        isHovered: Bool,
        isArmed: Bool,
        isCopyMode: Bool,
        isSelectedParent: Bool,
        chargeProgress: Double,
        anyHovered: Bool
    ) -> some View {
        let sectorPath = RadialGeometryEngine.parallelRoundedSectorPath(
            center: center,
            innerRadius: sector.innerRadius,
            outerRadius: sector.outerRadius,
            startAngle: sector.startAngle,
            endAngle: sector.endAngle,
            halfGap: sector.halfGap,
            cornerRadius: sector.cornerRadius
        )
        let shape = CGPathShape(cgPath: sectorPath)
        let baseAccent = Color(hex: sector.node.accentHex)
        let accent = (isCopyMode && isHovered) ? Color(hex: "#34D399") : baseAccent
        let midPoint = RadialGeometryEngine.polarPoint(
            center: center,
            radius: (sector.innerRadius + sector.outerRadius) * 0.5,
            angle: sector.midAngle
        )
        let showHandle = sector.node.hasChildren && ringDepth < maxDepth && !isSelectedParent

        ZStack {
            // 独立深色磨砂毛玻璃瓦片
            SectorVisualEffectView()
                .overlay(
                    LinearGradient(
                        colors: [Color(red: 0.09, green: 0.11, blue: 0.16).opacity(0.62), Color(red: 0.04, green: 0.05, blue: 0.09).opacity(0.74)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(shape)
                .shadow(color: Color.black.opacity(0.36), radius: 10, x: 0, y: 6)

            // 径向充能波（裁切在扇区内，从内弧向外弧平滑推进）
            if isHovered && chargeProgress > 0 {
                let sweepRadius = sector.innerRadius + (sector.outerRadius - sector.innerRadius + 10) * CGFloat(chargeProgress)
                Circle()
                    .fill(accent.opacity(isArmed ? 0.34 : 0.26))
                    .frame(width: sweepRadius * 2, height: sweepRadius * 2)
                    .position(center)
                    .clipShape(shape)
            }

            // 细腻边框与高亮态
            shape
                .fill(
                    isArmed ? accent.opacity(0.18)
                    : isHovered ? accent.opacity(0.09)
                    : isSelectedParent ? accent.opacity(0.13)
                    : Color.clear
                )
            shape
                .stroke(
                    isArmed ? accent.opacity(0.86)
                    : isHovered ? accent.opacity(0.56)
                    : isSelectedParent ? accent.opacity(0.62)
                    : Color.white.opacity(0.14),
                    lineWidth: isArmed ? 1.5 : (isHovered || isSelectedParent ? 1.25 : 1.0)
                )

            // 可展开子目录提示：渐隐拉手短弧（1.65pt，两端柔和消融）
            if showHandle {
                let handle = RadialGeometryEngine.handleArc(center: center, sector: sector)
                CGPathShape(cgPath: handle.path)
                    .stroke(
                        LinearGradient(
                            stops: isHovered
                                ? [
                                    .init(color: accent.opacity(0), location: 0.0),
                                    .init(color: accent.opacity(0.80), location: 0.25),
                                    .init(color: Color.white.opacity(0.98), location: 0.5),
                                    .init(color: accent.opacity(0.80), location: 0.75),
                                    .init(color: accent.opacity(0), location: 1.0)
                                ]
                                : [
                                    .init(color: Color.white.opacity(0), location: 0.0),
                                    .init(color: Color.white.opacity(0.38), location: 0.28),
                                    .init(color: Color.white.opacity(0.72), location: 0.5),
                                    .init(color: Color.white.opacity(0.38), location: 0.72),
                                    .init(color: Color.white.opacity(0), location: 1.0)
                                ],
                            startPoint: UnitPoint(x: handle.start.x / canvasSize, y: handle.start.y / canvasSize),
                            endPoint: UnitPoint(x: handle.end.x / canvasSize, y: handle.end.y / canvasSize)
                        ),
                        style: StrokeStyle(lineWidth: 1.65, lineCap: .round)
                    )
                    .frame(width: canvasSize, height: canvasSize)
                    .shadow(color: isHovered ? accent.opacity(0.7) : .clear, radius: isHovered ? 3.5 : 0)
            }

            // 图标与文字（按扇区中径弦长约束最大宽度，防止长文件夹名重叠）
            let ringThickness = sector.outerRadius - sector.innerRadius
            let iconSize: CGFloat = isCompressed ? (ringThickness < 24 ? 12 : 16) : 18
            let maxLabelW = RadialGeometryEngine.maxLabelWidth(for: sector)
            let fontSize: CGFloat = maxLabelW < 46 ? 11 : 12
            VStack(spacing: isCompressed ? 0 : 4) {
                Image(systemName: sector.node.symbolName)
                    .font(.system(size: iconSize, weight: .medium))
                    .foregroundStyle(accent)
                    .overlay(alignment: .topTrailing) {
                        if isCopyMode && isHovered {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color(hex: "#34D399"), Color(red: 0.06, green: 0.08, blue: 0.12))
                                .offset(x: 7, y: -4)
                        }
                    }
                if !isCompressed {
                    Text(sector.node.title)
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.95))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .allowsTightening(true)
                        .frame(maxWidth: maxLabelW)
                        .shadow(color: Color.black.opacity(0.45), radius: 2, y: 1)
                }
            }
            .scaleEffect(isHovered ? 1.07 : 1.0)
            .opacity(anyHovered && !isHovered ? 0.66 : 1.0)
            .position(midPoint)
            .animation(.easeOut(duration: 0.16), value: isHovered)
        }
    }

    @ViewBuilder
    private func centerTrashOrb(snap: RadialSnapshot) -> some View {
        let diameter = model.config.trashOrbRadius * 2
        let coral = Color(hex: "#FB7185")
        let isHovered = snap.hoveredTrash
        let isArmed = isHovered && snap.armed

        ZStack {
            // 脉冲外环
            if snap.trashUnlocked && isHovered && snap.chargeProgress > 0 {
                Circle()
                    .stroke(coral.opacity(isArmed ? 0.58 : 0.35 * snap.chargeProgress), lineWidth: 1.5)
                    .frame(width: diameter + (isArmed ? 12 : 8 * CGFloat(snap.chargeProgress)),
                           height: diameter + (isArmed ? 12 : 8 * CGFloat(snap.chargeProgress)))
            }

            // 磨砂玻璃珠
            SectorVisualEffectView()
                .overlay(
                    LinearGradient(
                        colors: [Color(red: 0.11, green: 0.13, blue: 0.20).opacity(0.76), Color(red: 0.05, green: 0.06, blue: 0.10).opacity(0.88)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(Circle())
                .frame(width: diameter, height: diameter)
                .shadow(color: isArmed ? coral.opacity(0.55) : Color.black.opacity(0.46),
                        radius: isArmed ? 16 : 10, x: 0, y: 5)

            // 450ms 红色径向充能
            if snap.trashUnlocked && isHovered && snap.chargeProgress > 0 {
                Circle()
                    .fill(coral.opacity(isArmed ? 0.42 : 0.34))
                    .frame(width: diameter * CGFloat(snap.chargeProgress),
                           height: diameter * CGFloat(snap.chargeProgress))
                    .clipShape(Circle())
            }

            Circle()
                .stroke(
                    !snap.trashUnlocked ? Color.white.opacity(0.14)
                    : isArmed ? coral.opacity(0.92)
                    : isHovered ? coral.opacity(0.66)
                    : coral.opacity(0.36),
                    lineWidth: isArmed ? 1.5 : 1.0
                )
                .frame(width: diameter, height: diameter)

            Image(systemName: "trash")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(snap.trashUnlocked ? coral : Color.white.opacity(0.36))
        }
        .scaleEffect(isArmed ? 1.09 : (isHovered ? 1.05 : 1.0))
        .position(center)
        .animation(.spring(response: 0.20, dampingFraction: 0.80), value: isHovered)
        .animation(.easeOut(duration: 0.18), value: snap.trashUnlocked)
    }
}
