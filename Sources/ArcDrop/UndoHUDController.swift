import AppKit
import SwiftUI
import ArcDropCore

/// 移动完成后的轻量撤销提示浮条
@MainActor
final class UndoHUDController {
    private var panel: NSPanel?
    private var hideWorkItem: DispatchWorkItem?
    var onUndo: ((MoveRecord) -> Void)?

    func show(record: MoveRecord) {
        hideWorkItem?.cancel()

        let title: String
        switch record.operation {
        case .trash:
            title = "已移到废纸篓"
        case .copy:
            title = "已复制到 \(record.destinationTitle)"
        case .move:
            title = "已移动到 \(record.destinationTitle)"
        }
        let view = UndoHUDView(title: title) { [weak self] in
            self?.hide()
            self?.onUndo?(record)
        }

        let hosting = NSHostingView(rootView: view)
        let size = NSSize(width: 260, height: 42)
        hosting.frame = NSRect(origin: .zero, size: size)

        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .statusBar
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.ignoresMouseEvents = false
            panel = p
        }

        guard let panel else { return }
        panel.contentView = hosting

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            let origin = NSPoint(x: vf.midX - size.width * 0.5, y: vf.minY + 48)
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
        }
        panel.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            self?.hide()
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: work)
    }

    func hide() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        panel?.orderOut(nil)
    }
}

private struct UndoHUDView: View {
    let title: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(hex: "#34D399"))
                .frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.95))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("撤销", action: onUndo)
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(hex: "#60A5FA"))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.10), in: Capsule())
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .background(
            SectorVisualEffectView()
                .overlay(Color(red: 0.06, green: 0.08, blue: 0.13).opacity(0.78))
                .clipShape(Capsule())
        )
        .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
    }
}
