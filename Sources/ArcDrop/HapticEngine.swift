import AppKit
import ArcDropCore

/// 封装触控板轻震反馈
@MainActor
public final class HapticEngine {
    private let performer = NSHapticFeedbackManager.defaultPerformer

    public init() {}

    public func play(_ event: HapticEvent) {
        switch event {
        case .sectorEnter:
            performer.perform(.alignment, performanceTime: .now)
        case .armed:
            performer.perform(.levelChange, performanceTime: .now)
        case .trashUnlocked:
            performer.perform(.alignment, performanceTime: .now)
        case .layerChanged:
            performer.perform(.generic, performanceTime: .now)
        case .dropCommitted:
            performer.perform(.levelChange, performanceTime: .now)
        }
    }
}
