import Testing
import Foundation
import CoreGraphics
@testable import ArcDropCore

@Suite("ArcDropCore")
struct ArcDropCoreTests {
    private func makeRoots() -> [RadialNode] {
        [
            RadialNode(id: "desktop", title: "桌面", url: URL(fileURLWithPath: "/tmp/desktop"), hasChildren: false),
            RadialNode(id: "docs", title: "文稿", url: URL(fileURLWithPath: "/tmp/docs"), hasChildren: true),
            RadialNode(id: "dl", title: "下载", url: URL(fileURLWithPath: "/tmp/dl"), hasChildren: true),
            RadialNode(id: "icloud", title: "iCloud", url: URL(fileURLWithPath: "/tmp/icloud"), hasChildren: true),
            RadialNode(id: "proj", title: "项目", url: URL(fileURLWithPath: "/tmp/proj"), hasChildren: true),
            RadialNode(id: "pic", title: "图片", url: URL(fileURLWithPath: "/tmp/pic"), hasChildren: false)
        ]
    }

    private func makeChildren(for parent: RadialNode) -> [RadialNode] {
        [
            RadialNode(id: "\(parent.id)/a", title: "A", url: parent.url.appendingPathComponent("a"), depth: parent.depth + 1),
            RadialNode(id: "\(parent.id)/b", title: "B", url: parent.url.appendingPathComponent("b"), depth: parent.depth + 1),
            RadialNode(id: "\(parent.id)/c", title: "C", url: parent.url.appendingPathComponent("c"), depth: parent.depth + 1)
        ]
    }

    @Test("极坐标命中测试覆盖五大交互带")
    func testHitTestZones() {
        let cfg = RadialConfig()
        let center = CGPoint(x: 400, y: 400)
        let roots = makeRoots()
        let rings = RadialGeometryEngine.computeRings(roots: roots, activeParentIndex: nil, children: [], depth: 1, config: cfg)

        // 圆心废纸篓
        #expect(
            RadialGeometryEngine.hitTest(point: CGPoint(x: 405, y: 405), center: center, rings: rings, depth: 1, config: cfg)
            == .centerTrash
        )

        // 正上方扇区（桌面）主体
        let topMid = RadialGeometryEngine.polarPoint(center: center, radius: 80, angle: -.pi / 2)
        if case .sector(let d, let node) = RadialGeometryEngine.hitTest(point: topMid, center: center, rings: rings, depth: 1, config: cfg) {
            #expect(d == 1)
            #expect(node.id == "desktop")
        } else {
            Issue.record("Expected sector hit at topMid")
        }

        // 橡皮筋淡出带（124..188）
        let fadePt = CGPoint(x: 400, y: 400 - (cfg.depth1OuterRadius + 30))
        if case .fadeBand(let opacity) = RadialGeometryEngine.hitTest(point: fadePt, center: center, rings: rings, depth: 1, config: cfg) {
            #expect(opacity < 1.0)
            #expect(opacity > 0.15)
        } else {
            Issue.record("Expected fadeBand hit")
        }

        // 超出隐身区（> 188）
        let dismissPt = CGPoint(x: 400, y: 400 - (cfg.depth1OuterRadius + cfg.fadeBandWidth + 20))
        #expect(
            RadialGeometryEngine.hitTest(point: dismissPt, center: center, rings: rings, depth: 1, config: cfg)
            == .dismissOutside
        )
    }

    @Test("屏幕边缘钳制")
    func testScreenEdgeClamping() {
        let vf = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let clamped = RadialGeometryEngine.clampedCenter(cursor: CGPoint(x: 10, y: 10), visibleFrame: vf, radius: 124, margin: 24)
        #expect(clamped.x == 148)
        #expect(clamped.y == 148)
    }

    @Test("等宽平行圆角扇区路径非空")
    func testParallelRoundedSectorPathNotEmpty() {
        let path = RadialGeometryEngine.parallelRoundedSectorPath(
            center: CGPoint(x: 200, y: 200),
            innerRadius: 42,
            outerRadius: 124,
            startAngle: -.pi / 2,
            endAngle: -.pi / 6,
            halfGap: 2.6,
            cornerRadius: 6.5
        )
        #expect(!path.isEmpty)
        #expect(path.boundingBoxOfPath.width > 40)
    }

    @Test("圆心废纸篓初始锁定与折返解锁")
    func testCenterTrashInitialLockAndReturnUnlock() {
        let cfg = RadialConfig()
        let roots = makeRoots()
        let sm = RadialStateMachine(config: cfg, roots: roots)
        let center = CGPoint(x: 400, y: 400)

        sm.beginDrag(urls: [URL(fileURLWithPath: "/tmp/a.pdf")], at: center, now: 0)
        #expect(!sm.evaluateActivation(cursor: CGPoint(x: 405, y: 405), now: 0.05))
        #expect(sm.evaluateActivation(cursor: CGPoint(x: 430, y: 400), now: 0.06))

        // 刚弹出停在圆心废纸篓：锁定、不充能、松手安全取消
        sm.updateCursor(localPoint: center, center: center, now: 0.1)
        sm.tick(now: 1.0)
        #expect(!sm.snapshot.trashUnlocked)
        #expect(!sm.snapshot.armed)
        #expect(sm.commitDrop() == nil)

        // 滑出外圈扇区：解锁废纸篓
        let docsPt = RadialGeometryEngine.polarPoint(center: center, radius: 80, angle: sm.snapshot.rings[0].sectors[1].midAngle)
        sm.updateCursor(localPoint: docsPt, center: center, now: 1.1)
        #expect(sm.snapshot.trashUnlocked)

        // 折返圆心：450ms 充能读满后可投放至废纸篓
        sm.updateCursor(localPoint: center, center: center, now: 1.2)
        sm.tick(now: 1.45)
        #expect(!sm.snapshot.armed)
        sm.tick(now: 1.66)
        #expect(sm.snapshot.armed)
        #expect(sm.commitDrop() == .trash)
    }

    @Test("悬停 130ms 自动展开下级且不打断 250ms 充能，叶子目录自动收起")
    func testHoverExpandAndKeepCharging() {
        let cfg = RadialConfig()
        let roots = makeRoots()
        let sm = RadialStateMachine(config: cfg, roots: roots)
        sm.onLoadChildren = { parent in makeChildren(for: parent) }
        let center = CGPoint(x: 400, y: 400)

        sm.presentImmediately(urls: [URL(fileURLWithPath: "/tmp/a.pdf")], now: 0)

        // 悬停「文稿」任意位置：130ms 自动展开 2层，250ms 就绪并保留外层
        let docsMid = sm.snapshot.rings[0].sectors[1].midAngle
        let docsPt = RadialGeometryEngine.polarPoint(center: center, radius: 80, angle: docsMid)
        sm.updateCursor(localPoint: docsPt, center: center, now: 0.1)
        #expect(sm.snapshot.depth == 1)
        sm.tick(now: 0.24)
        #expect(sm.snapshot.depth == 2)
        #expect(sm.snapshot.activeParentIndex == 1)
        #expect(sm.snapshot.hoveredSectorID == "docs")
        #expect(!sm.snapshot.armed)

        sm.tick(now: 0.36)
        #expect(sm.snapshot.depth == 2) // 保持子层可见，既可直接松手也可滑入子项
        #expect(sm.snapshot.armed)
        #expect(sm.commitDrop() == .folder(roots[1], isCopy: false))

        // 移到无子目录的「桌面」：130ms 后自动收起外层
        let desktopMid = sm.snapshot.rings[0].sectors[0].midAngle
        let desktopPt = RadialGeometryEngine.polarPoint(center: center, radius: 80, angle: desktopMid)
        sm.updateCursor(localPoint: desktopPt, center: center, now: 0.5)
        sm.tick(now: 0.64)
        #expect(sm.snapshot.depth == 1)
        #expect(sm.snapshot.hoveredSectorID == "desktop")
    }

    @Test("不缩小多层悬停展开：1层 → 2层 → 3层且内环位置固定")
    func testNonShrinkingMultiLayerHoverExpand() {
        let cfg = RadialConfig()
        let roots = makeRoots()
        let sm = RadialStateMachine(config: cfg, roots: roots)
        sm.onLoadChildren = { parent in
            let nextDepth = parent.depth + 1
            return [
                RadialNode(id: "\(parent.id)/sub1", title: "Sub1", url: parent.url.appendingPathComponent("sub1"), depth: nextDepth, hasChildren: true),
                RadialNode(id: "\(parent.id)/sub2", title: "Sub2", url: parent.url.appendingPathComponent("sub2"), depth: nextDepth, hasChildren: false)
            ]
        }
        let center = CGPoint(x: 400, y: 400)
        sm.presentImmediately(urls: [URL(fileURLWithPath: "/tmp/a.pdf")], now: 0)

        // 悬停 1层「文稿」腹地（r=80），130ms 后展开 2层
        let docsMid = sm.snapshot.rings[0].sectors[1].midAngle
        let body1 = RadialGeometryEngine.polarPoint(center: center, radius: 80, angle: docsMid)
        sm.updateCursor(localPoint: body1, center: center, now: 0.1)
        sm.tick(now: 0.24)
        #expect(sm.snapshot.depth == 2)
        #expect(sm.snapshot.rings[0].innerRadius == 42)
        #expect(sm.snapshot.rings[0].outerRadius == 124)
        #expect(sm.snapshot.rings[1].innerRadius == 130)
        #expect(sm.snapshot.rings[1].outerRadius == 202)

        // 悬停原地不动 2 秒绝不连跳第 3 层
        for step in 1...20 {
            let t = 0.24 + Double(step) * 0.1
            sm.updateCursor(localPoint: body1, center: center, now: t)
            sm.tick(now: t)
        }
        #expect(sm.snapshot.depth == 2)

        // 移入 2层 Sub1 腹地（r=166），130ms 后展开 3层
        let sub1 = sm.snapshot.rings[1].sectors[0]
        let body2 = RadialGeometryEngine.polarPoint(center: center, radius: 166, angle: sub1.midAngle)
        sm.updateCursor(localPoint: body2, center: center, now: 2.3)
        sm.tick(now: 2.44)
        #expect(sm.snapshot.depth == 3)
        #expect(sm.snapshot.rings[2].innerRadius == 208)
        #expect(sm.snapshot.rings[2].outerRadius == 280)

        // 250ms 读满时 Sub1 armed 且 3层保持展开
        sm.tick(now: 2.56)
        #expect(sm.snapshot.armed)
        #expect(sm.snapshot.depth == 3)
        #expect(sm.commitDrop() == .folder(sub1.node, isCopy: false))
    }

    @Test("拖出隐身带后锁定本次拖拽直到 endDrag")
    func testDismissLockoutUntilEndDrag() {
        let cfg = RadialConfig()
        let roots = makeRoots()
        let sm = RadialStateMachine(config: cfg, roots: roots)
        let center = CGPoint(x: 400, y: 400)

        sm.presentImmediately(urls: [URL(fileURLWithPath: "/tmp/a.pdf")], now: 0)
        sm.updateCursor(localPoint: CGPoint(x: 400, y: 400 - (cfg.depth1OuterRadius + cfg.fadeBandWidth + 30)), center: center, now: 0.1)
        #expect(sm.snapshot.phase == .dismissedForDrag)

        sm.updateCursor(localPoint: center, center: center, now: 0.2)
        #expect(sm.snapshot.phase == .dismissedForDrag)

        sm.endDrag()
        #expect(sm.snapshot.phase == .idle)
    }

    @Test("文件移动、同名自动重命名、防移入自身与撤销")
    func testFileMoverCollisionRenameAndUndo() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ArcDropTest-\(UUID().uuidString)")
        let srcDir = root.appendingPathComponent("src")
        let dstDir = root.appendingPathComponent("dst")
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let srcFile = srcDir.appendingPathComponent("report.pdf")
        let existing = dstDir.appendingPathComponent("report.pdf")
        try Data("new".utf8).write(to: srcFile)
        try Data("old".utf8).write(to: existing)

        let mover = FileMover(fileManager: fm)
        let record = try mover.move(urls: [srcFile], to: dstDir, destinationTitle: "目标")
        #expect(record.items.count == 1)
        #expect(record.items[0].destination.lastPathComponent == "report 2.pdf")
        #expect(!fm.fileExists(atPath: srcFile.path))
        #expect(fm.fileExists(atPath: record.items[0].destination.path))

        try mover.undo(record)
        #expect(fm.fileExists(atPath: srcFile.path))
        #expect(!fm.fileExists(atPath: record.items[0].destination.path))

        #expect(throws: (any Error).self) {
            try mover.move(urls: [dstDir], to: dstDir)
        }
    }

    @Test("按住 Option 复制模式：状态机返回 isCopy=true，副本自动重命名且撤销仅删副本")
    func testCopyModeAndFileMoverCopyUndo() throws {
        let cfg = RadialConfig()
        let roots = makeRoots()
        let sm = RadialStateMachine(config: cfg, roots: roots)
        let center = CGPoint(x: 400, y: 400)
        sm.presentImmediately(urls: [URL(fileURLWithPath: "/tmp/a.pdf")], now: 0)

        let docsPt = RadialGeometryEngine.polarPoint(center: center, radius: 80, angle: sm.snapshot.rings[0].sectors[1].midAngle)
        sm.updateCursor(localPoint: docsPt, center: center, now: 0.1)
        sm.setCopyMode(true)
        sm.tick(now: 0.36)
        #expect(sm.snapshot.armed)
        #expect(sm.snapshot.isCopyMode)
        #expect(sm.commitDrop() == .folder(roots[1], isCopy: true))

        // 文件复制 + 同名重命名 + 撤销只删除副本保留源文件
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ArcDropCopyTest-\(UUID().uuidString)")
        let srcDir = root.appendingPathComponent("src")
        let dstDir = root.appendingPathComponent("dst")
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let srcFile = srcDir.appendingPathComponent("note.txt")
        let existing = dstDir.appendingPathComponent("note.txt")
        try Data("src".utf8).write(to: srcFile)
        try Data("old".utf8).write(to: existing)

        let mover = FileMover(fileManager: fm)
        let record = try mover.copy(urls: [srcFile], to: dstDir, destinationTitle: "目标")
        #expect(record.operation == .copy)
        #expect(record.items[0].destination.lastPathComponent == "note 2.txt")
        #expect(fm.fileExists(atPath: srcFile.path))
        #expect(fm.fileExists(atPath: record.items[0].destination.path))

        try mover.undo(record)
        #expect(fm.fileExists(atPath: srcFile.path))
        #expect(!fm.fileExists(atPath: record.items[0].destination.path))
    }

    @Test("Bookmark 递归提取与自定义根目录存取")
    func testBookmarkExtractionAndCustomRoots() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ArcDropFavTest-\(UUID().uuidString)")
        let folderA = root.appendingPathComponent("Alpha")
        let folderB = root.appendingPathComponent("Beta")
        try fm.createDirectory(at: folderA, withIntermediateDirectories: true)
        try fm.createDirectory(at: folderB, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let bookmarkA = try folderA.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let syntheticPlist: [String: Any] = [
            "$objects": [
                "$null",
                ["Bookmark": bookmarkA]
            ]
        ]
        let extracted = FolderRepository.extractBookmarkData(from: syntheticPlist)
        #expect(!extracted.isEmpty)

        var stale = false
        let resolved = try URL(
            resolvingBookmarkData: extracted[0],
            options: [.withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
        #expect(resolved.standardizedFileURL.path == folderA.standardizedFileURL.path)

        let suiteName = "ArcDropTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let repo = FolderRepository(fileManager: fm, userDefaults: defaults)
        repo.saveCustomRoots([folderA, folderB])
        let loaded = repo.loadDefaultRoots()
        #expect(loaded.map(\.title) == ["Alpha", "Beta"])
        #expect(repo.lastStatus == .custom(2))

        repo.clearCustomRoots()
        #expect(repo.loadCustomRoots() == nil)
    }

    @Test("多层向上展开贴近屏幕上边缘时自动推回屏幕内")
    func testAdjustedScreenCenterForUpwardExpansion() {
        let cfg = RadialConfig()
        let roots = makeRoots()
        let kids = makeChildren(for: roots[0]) // index 0 正好朝正上方 (-π/2)
        let ringsUp = RadialGeometryEngine.computeTelescopingRings(
            levels: [roots, kids],
            selectedIndices: [0],
            config: cfg
        )
        let vf = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // 1层时安全：center.y = 752（距顶 148pt > 124pt + 16pt）
        // 2层向上展开到 rOut = 202：顶边达 752 + 202 = 954 > 884，需下移 70pt 至 682
        let adjustedUp = RadialGeometryEngine.adjustedScreenCenter(
            currentCenter: CGPoint(x: 720, y: 752),
            rings: ringsUp,
            visibleFrame: vf,
            trashRadius: cfg.trashOrbRadius,
            margin: 16
        )
        #expect(adjustedUp.x == 720)
        #expect(abs(adjustedUp.y - 682) < 1.0)

        // 若是向下展开（index 3 朝正下方 +π/2），上方没有越界，中心 y 保持不动
        let kidsDown = makeChildren(for: roots[3])
        let ringsDown = RadialGeometryEngine.computeTelescopingRings(
            levels: [roots, kidsDown],
            selectedIndices: [3],
            config: cfg
        )
        let adjustedDown = RadialGeometryEngine.adjustedScreenCenter(
            currentCenter: CGPoint(x: 720, y: 752),
            rings: ringsDown,
            visibleFrame: vf,
            trashRadius: cfg.trashOrbRadius,
            margin: 16
        )
        #expect(adjustedDown.x == 720)
        #expect(adjustedDown.y == 752)
    }

    @Test("扇区文字安全最大宽度约束在合理区间")
    func testMaxLabelWidthBounds() {
        let cfg = RadialConfig()
        let roots = makeRoots()
        let manyKids = (0..<7).map { i in
            RadialNode(id: "k\(i)", title: "超级超级超级长的文件夹名称\(i)", url: URL(fileURLWithPath: "/tmp/k\(i)"), depth: 2)
        }
        let rings = RadialGeometryEngine.computeTelescopingRings(
            levels: [roots, manyKids],
            selectedIndices: [1],
            config: cfg
        )
        for ring in rings {
            for sector in ring.sectors {
                let w = RadialGeometryEngine.maxLabelWidth(for: sector)
                #expect(w >= 34)
                #expect(w <= 88)
            }
        }
    }
}
