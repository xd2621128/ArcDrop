import Foundation

public enum FileMoverError: Error, LocalizedError {
    case destinationNotDirectory(URL)
    case movedIntoSelf(URL)

    public var errorDescription: String? {
        switch self {
        case .destinationNotDirectory(let url):
            return "目标不是文件夹：\(url.lastPathComponent)"
        case .movedIntoSelf(let url):
            return "不能将文件夹移动到其自身或子目录：\(url.lastPathComponent)"
        }
    }
}

/// 负责安全文件移动、同名自动重命名、移入废纸篓及撤销
public final class FileMover {
    private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    /// 移动一批文件到目标文件夹，冲突时自动重命名保留两者
    public func move(urls: [URL], to destinationFolder: URL, destinationTitle: String? = nil) throws -> MoveRecord {
        let destDir = destinationFolder.standardizedFileURL
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: destDir.path, isDirectory: &isDir), isDir.boolValue else {
            throw FileMoverError.destinationNotDirectory(destDir)
        }

        var movedItems: [MoveRecord.Item] = []

        for rawURL in urls {
            let source = rawURL.standardizedFileURL
            // 防止将文件夹移入自身或子目录
            if isSelfOrDescendant(source: source, destination: destDir) {
                throw FileMoverError.movedIntoSelf(source)
            }
            // 若原本就在该目录，跳过
            if source.deletingLastPathComponent().standardizedFileURL == destDir {
                continue
            }

            let target = uniqueDestinationURL(for: source.lastPathComponent, in: destDir)
            try moveSingleItem(from: source, to: target)
            movedItems.append(MoveRecord.Item(source: source, destination: target))
        }

        return MoveRecord(
            destinationTitle: destinationTitle ?? destDir.lastPathComponent,
            items: movedItems,
            wasTrash: false
        )
    }

    /// 复制一批文件到目标文件夹（支持同目录复制，冲突时自动重命名保留两者）
    public func copy(urls: [URL], to destinationFolder: URL, destinationTitle: String? = nil) throws -> MoveRecord {
        let destDir = destinationFolder.standardizedFileURL
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: destDir.path, isDirectory: &isDir), isDir.boolValue else {
            throw FileMoverError.destinationNotDirectory(destDir)
        }

        var copiedItems: [MoveRecord.Item] = []

        for rawURL in urls {
            let source = rawURL.standardizedFileURL
            if isSelfOrDescendant(source: source, destination: destDir) {
                throw FileMoverError.movedIntoSelf(source)
            }

            let target = uniqueDestinationURL(for: source.lastPathComponent, in: destDir)
            try fileManager.copyItem(at: source, to: target)
            copiedItems.append(MoveRecord.Item(source: source, destination: target))
        }

        return MoveRecord(
            destinationTitle: destinationTitle ?? destDir.lastPathComponent,
            items: copiedItems,
            operation: .copy
        )
    }

    /// 将文件移至废纸篓并记录原位置供撤销
    public func moveToTrash(urls: [URL]) throws -> MoveRecord {
        var movedItems: [MoveRecord.Item] = []
        for rawURL in urls {
            let source = rawURL.standardizedFileURL
            var resultingURL: NSURL?
            try fileManager.trashItem(at: source, resultingItemURL: &resultingURL)
            if let trashed = resultingURL as URL? {
                movedItems.append(MoveRecord.Item(source: source, destination: trashed.standardizedFileURL))
            }
        }
        return MoveRecord(destinationTitle: "废纸篓", items: movedItems, operation: .trash)
    }

    /// 撤销最近一次操作（复制则移除副本，移动/废纸篓则移回原位）
    public func undo(_ record: MoveRecord) throws {
        if record.operation == .copy {
            for item in record.items.reversed() {
                if fileManager.fileExists(atPath: item.destination.path) {
                    try fileManager.removeItem(at: item.destination)
                }
            }
            return
        }

        for item in record.items.reversed() {
            let restoreTarget = uniqueDestinationURL(
                for: item.source.lastPathComponent,
                in: item.source.deletingLastPathComponent()
            )
            try moveSingleItem(from: item.destination, to: restoreTarget)
        }
    }

    // MARK: - Private

    private func moveSingleItem(from source: URL, to destination: URL) throws {
        do {
            try fileManager.moveItem(at: source, to: destination)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
            let renamed = uniqueDestinationURL(
                for: source.lastPathComponent,
                in: destination.deletingLastPathComponent()
            )
            try fileManager.moveItem(at: source, to: renamed)
        } catch {
            // 跨卷兜底：先拷贝再删除源文件
            try fileManager.copyItem(at: source, to: destination)
            try fileManager.removeItem(at: source)
        }
    }

    private func uniqueDestinationURL(for fileName: String, in directory: URL) -> URL {
        let candidate = directory.appendingPathComponent(fileName)
        if !fileManager.fileExists(atPath: candidate.path) {
            return candidate
        }

        let nsName = fileName as NSString
        let stem = nsName.deletingPathExtension
        let ext = nsName.pathExtension

        var index = 2
        while true {
            let numbered = ext.isEmpty ? "\(stem) \(index)" : "\(stem) \(index).\(ext)"
            let url = directory.appendingPathComponent(numbered)
            if !fileManager.fileExists(atPath: url.path) {
                return url
            }
            index += 1
        }
    }

    private func isSelfOrDescendant(source: URL, destination: URL) -> Bool {
        let srcPath = source.path
        let dstPath = destination.path
        return dstPath == srcPath || dstPath.hasPrefix(srcPath + "/")
    }
}
