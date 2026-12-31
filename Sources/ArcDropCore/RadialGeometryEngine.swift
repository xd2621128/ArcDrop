import Foundation
import CoreGraphics

/// 纯函数极坐标布局、等宽平行圆角扇区路径生成与命中测试引擎
public enum RadialGeometryEngine {
    /// 生成同心圆环布局（兼容旧 2 层签名，内部转发至望远镜多层引擎）
    public static func computeRings(
        roots: [RadialNode],
        activeParentIndex: Int?,
        children: [RadialNode],
        depth: Int,
        config: RadialConfig = RadialConfig()
    ) -> [RingLayout] {
        guard !roots.isEmpty else { return [] }
        if depth <= 1 {
            return computeTelescopingRings(levels: [roots], selectedIndices: [], config: config)
        }
        let selected = activeParentIndex.map { [$0] } ?? []
        let levels = children.isEmpty ? [roots] : [roots, children]
        return computeTelescopingRings(levels: levels, selectedIndices: selected, config: config)
    }

    /// 不缩小、逐层向外自然生长：每一层固定宽敞厚度，位置永不跳动
    public static func computeTelescopingRings(
        levels: [[RadialNode]],
        selectedIndices: [Int],
        config: RadialConfig = RadialConfig()
    ) -> [RingLayout] {
        guard let rootNodes = levels.first, !rootNodes.isEmpty else { return [] }

        var result: [RingLayout] = []
        var prevMidAngles: [CGFloat] = []

        for levelIdx in 0..<levels.count {
            let nodes = levels[levelIdx]
            guard !nodes.isEmpty else { break }

            let rIn: CGFloat
            let rOut: CGFloat
            let corner: CGFloat
            let sectors: [SectorGeometry]

            if levelIdx == 0 {
                rIn = config.depth1InnerRadius
                rOut = config.depth1OuterRadius
                corner = config.cornerRadius
                let step = (CGFloat.pi * 2.0) / CGFloat(nodes.count)
                let offset = -CGFloat.pi / 2.0 - step * 0.5
                sectors = nodes.enumerated().map { idx, node in
                    SectorGeometry(
                        node: node,
                        startAngle: offset + CGFloat(idx) * step,
                        endAngle: offset + CGFloat(idx + 1) * step,
                        innerRadius: rIn,
                        outerRadius: rOut,
                        halfGap: config.halfGap,
                        cornerRadius: corner
                    )
                }
            } else {
                rIn = config.depth1OuterRadius + CGFloat(levelIdx - 1) * (config.subRingGap + config.subRingThickness) + config.subRingGap
                rOut = rIn + config.subRingThickness
                corner = 6.0

                let pIdx = selectedIndices.indices.contains(levelIdx - 1) ? selectedIndices[levelIdx - 1] : 0
                let clampedIdx = max(0, min(prevMidAngles.count - 1, pIdx))
                let pMid = prevMidAngles.isEmpty ? (-.pi / 2.0) : prevMidAngles[clampedIdx]

                // 随着半径变大，略微收窄单扇区弧度，保持物理弧长舒适均衡
                let perItemAngle: CGFloat = max(0.24, 0.42 - CGFloat(levelIdx - 1) * 0.08)
                let maxSpan = max(0.45 * .pi, config.subRingMaxSpanRadians - CGFloat(levelIdx - 1) * 0.14 * .pi)
                let minSpan = min(maxSpan, 0.36 * .pi)
                let span = min(maxSpan, max(minSpan, CGFloat(nodes.count) * perItemAngle))
                let cStep = span / CGFloat(nodes.count)
                let cStart = pMid - span * 0.5

                sectors = nodes.enumerated().map { idx, node in
                    SectorGeometry(
                        node: node,
                        startAngle: cStart + CGFloat(idx) * cStep,
                        endAngle: cStart + CGFloat(idx + 1) * cStep,
                        innerRadius: rIn,
                        outerRadius: rOut,
                        halfGap: config.halfGap,
                        cornerRadius: corner
                    )
                }
            }

            prevMidAngles = sectors.map(\.midAngle)
            result.append(
                RingLayout(
                    depth: levelIdx + 1,
                    innerRadius: rIn,
                    outerRadius: rOut,
                    isCompressed: false,
                    sectors: sectors
                )
            )
        }
        return result
    }

    /// 极坐标命中测试（原点位于 center，Y 轴向下与 SwiftUI Canvas 一致）
    public static func hitTest(
        point: CGPoint,
        center: CGPoint,
        rings: [RingLayout],
        depth: Int,
        config: RadialConfig = RadialConfig()
    ) -> HitZone {
        let dx = point.x - center.x
        let dy = point.y - center.y
        let r = hypot(dx, dy)

        if r < config.cancelCenterRadius {
            return .centerTrash
        }

        let currentOuterR = rings.last?.outerRadius ?? config.depth1OuterRadius
        let dismissRadius = currentOuterR + config.fadeBandWidth
        if r > dismissRadius {
            return .dismissOutside
        }

        if r > currentOuterR {
            let ratio = Double((r - currentOuterR) / max(1, config.fadeBandWidth))
            let opacity = max(0.15, 1.0 - ratio * 0.85)
            return .fadeBand(opacity: opacity)
        }

        let angle = atan2(dy, dx)

        // 从外环往内环检测
        for ring in rings.reversed() {
            guard r >= ring.innerRadius && r <= ring.outerRadius else { continue }
            for sector in ring.sectors {
                if angleDistance(angle, sector.midAngle) <= (sector.endAngle - sector.startAngle) * 0.5 {
                    return .sector(depth: ring.depth, node: sector.node)
                }
            }
        }

        return .deadGap
    }

    /// 生成等宽平行缝隙 + 四角圆角的扇区 CGPath（严格消除内窄外宽 V 形豁口）
    public static func parallelRoundedSectorPath(
        center: CGPoint,
        innerRadius rIn: CGFloat,
        outerRadius rOut: CGFloat,
        startAngle a0: CGFloat,
        endAngle a1: CGFloat,
        halfGap: CGFloat = 2.6,
        cornerRadius: CGFloat = 6.5
    ) -> CGPath {
        let dIn = asin(min(0.85, halfGap / max(1, rIn)))
        let dOut = asin(min(0.85, halfGap / max(1, rOut)))

        var sIn = a0 + dIn
        var eIn = a1 - dIn
        let sOut = a0 + dOut
        let eOut = a1 - dOut

        if eIn <= sIn + 0.04 {
            let mid = (a0 + a1) * 0.5
            sIn = mid - 0.02
            eIn = mid + 0.02
        }

        let cOutAng = min(cornerRadius / max(1, rOut), max(0.01, (eOut - sOut) * 0.34))
        let cInAng = min(cornerRadius / max(1, rIn), max(0.01, (eIn - sIn) * 0.34))
        let cRad = min(cornerRadius, max(1, (rOut - rIn) * 0.32))

        let vOutS = polarPoint(center: center, radius: rOut, angle: sOut)
        let vOutE = polarPoint(center: center, radius: rOut, angle: eOut)
        let vInE = polarPoint(center: center, radius: rIn, angle: eIn)
        let vInS = polarPoint(center: center, radius: rIn, angle: sIn)

        let outStart = polarPoint(center: center, radius: rOut, angle: sOut + cOutAng)
        let eEdgeTop = pointAlong(from: vOutE, toward: vInE, distance: cRad)
        let eEdgeBot = pointAlong(from: vInE, toward: vOutE, distance: cRad)
        let inEnd = polarPoint(center: center, radius: rIn, angle: eIn - cInAng)
        let sEdgeBot = pointAlong(from: vInS, toward: vOutS, distance: cRad)
        let sEdgeTop = pointAlong(from: vOutS, toward: vInS, distance: cRad)

        let path = CGMutablePath()
        path.move(to: outStart)
        path.addArc(
            center: center,
            radius: rOut,
            startAngle: sOut + cOutAng,
            endAngle: eOut - cOutAng,
            clockwise: false
        )
        path.addQuadCurve(to: eEdgeTop, control: vOutE)
        path.addLine(to: eEdgeBot)
        path.addQuadCurve(to: inEnd, control: vInE)
        path.addArc(
            center: center,
            radius: rIn,
            startAngle: eIn - cInAng,
            endAngle: sIn + cInAng,
            clockwise: true
        )
        path.addQuadCurve(to: sEdgeBot, control: vInS)
        path.addLine(to: sEdgeTop)
        path.addQuadCurve(to: outStart, control: vOutS)
        path.closeSubpath()
        return path
    }

    /// 计算渐隐拉手短弧起止点与路径（仅用于有子文件夹的扇区）
    public static func handleArc(
        center: CGPoint,
        sector: SectorGeometry
    ) -> (path: CGPath, start: CGPoint, end: CGPoint) {
        let isChild = sector.innerRadius > 80
        let dOut = asin(min(0.85, sector.halfGap / max(1, sector.outerRadius)))
        let maxHalf = max(0.06, (sector.endAngle - sector.startAngle) * 0.5 - dOut - (isChild ? 0.08 : 0.11))
        let r = sector.outerRadius - 4.8
        let halfAng = min(maxHalf, isChild ? 0.17 : 0.15)
        let aStart = sector.midAngle - halfAng
        let aEnd = sector.midAngle + halfAng
        let pStart = polarPoint(center: center, radius: r, angle: aStart)
        let pEnd = polarPoint(center: center, radius: r, angle: aEnd)

        let path = CGMutablePath()
        path.addArc(center: center, radius: r, startAngle: aStart, endAngle: aEnd, clockwise: false)
        return (path, pStart, pEnd)
    }

    /// 将浮窗中心钳制在当前屏幕 visibleFrame 内
    public static func clampedCenter(
        cursor: CGPoint,
        visibleFrame: CGRect,
        radius: CGFloat,
        margin: CGFloat = 24
    ) -> CGPoint {
        let pad = radius + margin
        let minX = visibleFrame.minX + pad
        let maxX = visibleFrame.maxX - pad
        let minY = visibleFrame.minY + pad
        let maxY = visibleFrame.maxY - pad

        let x = minX <= maxX ? min(max(cursor.x, minX), maxX) : visibleFrame.midX
        let y = minY <= maxY ? min(max(cursor.y, minY), maxY) : visibleFrame.midY
        return CGPoint(x: x, y: y)
    }

    /// 根据当前已展开所有环的真实包围盒（AppKit 左下角 Y 向上坐标），仅在越界时把雷达中心最小量推回屏幕内
    public static func adjustedScreenCenter(
        currentCenter: CGPoint,
        rings: [RingLayout],
        visibleFrame: CGRect,
        trashRadius: CGFloat,
        margin: CGFloat = 16
    ) -> CGPoint {
        var minX = currentCenter.x - trashRadius
        var maxX = currentCenter.x + trashRadius
        var minY = currentCenter.y - trashRadius
        var maxY = currentCenter.y + trashRadius

        let cardinals: [CGFloat] = [-.pi, -.pi * 0.5, 0, .pi * 0.5, .pi]

        func include(radius r: CGFloat, angle a: CGFloat) {
            // 注意：RadialGeometryEngine 极角为 SwiftUI Y 向下，转为 AppKit 屏幕 Y 向上需取 -sin(a)
            let sx = currentCenter.x + r * cos(a)
            let sy = currentCenter.y - r * sin(a)
            minX = min(minX, sx)
            maxX = max(maxX, sx)
            minY = min(minY, sy)
            maxY = max(maxY, sy)
        }

        for ring in rings {
            for sector in ring.sectors {
                include(radius: sector.outerRadius, angle: sector.startAngle)
                include(radius: sector.outerRadius, angle: sector.midAngle)
                include(radius: sector.outerRadius, angle: sector.endAngle)

                let half = (sector.endAngle - sector.startAngle) * 0.5
                for c in cardinals {
                    if angleDistance(c, sector.midAngle) <= half {
                        include(radius: sector.outerRadius, angle: c)
                    }
                }
            }
        }

        let safeFrame = visibleFrame.insetBy(dx: margin, dy: margin)
        var dx: CGFloat = 0
        var dy: CGFloat = 0

        if minX < safeFrame.minX {
            dx += safeFrame.minX - minX
        } else if maxX > safeFrame.maxX {
            dx -= maxX - safeFrame.maxX
        }

        if minY < safeFrame.minY {
            dy += safeFrame.minY - minY
        } else if maxY > safeFrame.maxY {
            dy -= maxY - safeFrame.maxY
        }

        return CGPoint(x: currentCenter.x + dx, y: currentCenter.y + dy)
    }

    /// 计算扇区中径处文字的安全最大宽度，防止长文件夹名溢出重叠到相邻扇区
    public static func maxLabelWidth(for sector: SectorGeometry) -> CGFloat {
        let rMid = (sector.innerRadius + sector.outerRadius) * 0.5
        let halfSpan = min((sector.endAngle - sector.startAngle) * 0.5, .pi * 0.45)
        let chord = 2 * rMid * sin(halfSpan) - sector.halfGap * 2 - 12
        return max(34, min(chord, 88))
    }

    public static func polarPoint(center: CGPoint, radius: CGFloat, angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }

    private static func pointAlong(from p1: CGPoint, toward p2: CGPoint, distance: CGFloat) -> CGPoint {
        let dx = p2.x - p1.x
        let dy = p2.y - p1.y
        let len = max(0.001, hypot(dx, dy))
        let t = min(0.45, distance / len)
        return CGPoint(x: p1.x + dx * t, y: p1.y + dy * t)
    }

    public static func normalizeAngle(_ a: CGFloat) -> CGFloat {
        var angle = a
        while angle < -.pi { angle += 2 * .pi }
        while angle > .pi { angle -= 2 * .pi }
        return angle
    }

    public static func angleDistance(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        abs(normalizeAngle(a - b))
    }
}
