import AppKit
import ApplicationServices
import ArcDropCore

/// 监听全局文件拖拽与 Esc 取消键，驱动 OverlayPanelController 与 RadialStateMachine
@MainActor
final class DragMonitor {
    private let stateMachine: RadialStateMachine
    private let overlayController: OverlayPanelController
    private var globalMonitors: [Any] = []
    private var localMonitors: [Any] = []
    private var lastChangeCount: Int = -1
    private var activeDragURLs: [URL] = []

    init(stateMachine: RadialStateMachine, overlayController: OverlayPanelController) {
        self.stateMachine = stateMachine
        self.overlayController = overlayController
    }

    static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    static func promptAccessibilityIfNeeded() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func start() {
        stop()

        let dragMask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp, .keyDown, .flagsChanged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: dragMask, handler: { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handle(event: event)
            }
        }) {
            globalMonitors.append(g)
        }

        if let l = NSEvent.addLocalMonitorForEvents(matching: dragMask, handler: { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handle(event: event)
            }
            return event
        }) {
            localMonitors.append(l)
        }
    }

    func stop() {
        for m in globalMonitors { NSEvent.removeMonitor(m) }
        for m in localMonitors { NSEvent.removeMonitor(m) }
        globalMonitors.removeAll()
        localMonitors.removeAll()
    }

    private func handle(event: NSEvent) {
        switch event.type {
        case .keyDown:
            if event.keyCode == 53 && overlayController.isVisible { // Esc
                stateMachine.dismissForCurrentDrag()
                overlayController.hide()
            }

        case .flagsChanged:
            let isCopy = event.modifierFlags.contains(.option)
            stateMachine.setCopyMode(isCopy)
            if overlayController.isVisible {
                overlayController.syncCopyMode(isCopy)
            }

        case .leftMouseDragged:
            let cursor = NSEvent.mouseLocation
            let now = ProcessInfo.processInfo.systemUptime

            let pb = NSPasteboard(name: .drag)
            if pb.changeCount != lastChangeCount {
                lastChangeCount = pb.changeCount
                activeDragURLs = extractFileURLs(from: pb)
                if !activeDragURLs.isEmpty {
                    stateMachine.beginDrag(urls: activeDragURLs, at: cursor, now: now)
                }
            }

            guard !activeDragURLs.isEmpty else { return }
            if stateMachine.snapshot.phase == .dismissedForDrag { return }

            if stateMachine.evaluateActivation(cursor: cursor, now: now) {
                if !overlayController.isVisible {
                    overlayController.show(at: cursor, preview: false)
                } else {
                    overlayController.updateCursor(screenPoint: cursor)
                }
            }

        case .leftMouseUp:
            if overlayController.isVisible {
                _ = overlayController.performDrop()
            } else {
                stateMachine.endDrag()
            }
            activeDragURLs = []

        default:
            break
        }
    }

    private func extractFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        guard let items = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else {
            return []
        }
        return items
    }
}
