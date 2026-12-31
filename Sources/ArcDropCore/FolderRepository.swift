import Foundation

/// 根目录加载来源状态
public enum FavoritesStatus: Equatable, Sendable {
    case custom(Int)
    case finderFavorites(Int)
    case permissionDeniedFallback
    case fallback

    public var descriptionText: String {
        switch self {
        case .custom(let count):
            return "来源：自定义目录（\(count) 个）"
        case .finderFavorites(let count):
            return "来源：Finder 个人收藏（\(count) 个）"
        case .permissionDeniedFallback:
            return "来源：默认回退（未授权完全磁盘访问）"
        case .fallback:
            return "来源：默认常用目录"
        }
    }
}

/// 负责读取根目录（自定义目录 > Finder 个人收藏 > 常用目录回退）与懒加载子目录
public final class FolderRepository {
    public static let customRootPathsKey = "ArcDrop.customRootPaths"

    private let fileManager: FileManager
    private let userDefaults: UserDefaults
    private var subfolderCache: [String: (timestamp: Date, nodes: [RadialNode])] = [:]
    private let cacheTTL: TimeInterval = 8.0

    public private(set) var lastStatus: FavoritesStatus = .fallback

    public init(fileManager: FileManager = .default, userDefaults: UserDefaults = .standard) {
        self.fileManager = fileManager
        self.userDefaults = userDefaults
    }

    /// 加载默认第 1 层目录（自定义 > Finder 个人收藏 > 常用系统目录回退）
    public func loadDefaultRoots(limit: Int = 7) -> [RadialNode] {
        if let custom = loadCustomRoots(limit: limit), !custom.isEmpty {
            lastStatus = .custom(custom.count)
            return custom
        }

        let (favorites, denied) = loadFinderFavorites(limit: limit)
        if !favorites.isEmpty {
            lastStatus = .finderFavorites(favorites.count)
            return favorites
        }

        let fallback = fallbackRoots(limit: limit)
        lastStatus = denied ? .permissionDeniedFallback : .fallback
        return fallback
    }

    // MARK: - 自定义根目录

    public func loadCustomRoots(limit: Int = 7) -> [RadialNode]? {
        guard let paths = userDefaults.stringArray(forKey: Self.customRootPathsKey), !paths.isEmpty else {
            return nil
        }
        var result: [RadialNode] = []
        var seen = Set<String>()
        for rawPath in paths {
            guard result.count < limit else { break }
            let url = URL(fileURLWithPath: rawPath).standardizedFileURL
            guard !seen.contains(url.path), isUsableDirectory(url) else { continue }
            seen.insert(url.path)
            let meta = presentationMetadata(for: url)
            result.append(
                RadialNode(
                    title: meta.title,
                    url: url,
                    symbolName: meta.symbol,
                    accentHex: meta.accentHex,
                    depth: 1,
                    hasChildren: hasSubfolders(at: url)
                )
            )
        }
        return result.isEmpty ? nil : result
    }

    public func saveCustomRoots(_ urls: [URL]) {
        let paths = urls.map { $0.standardizedFileURL.path }
        userDefaults.set(paths, forKey: Self.customRootPathsKey)
        clearCache()
    }

    public func clearCustomRoots() {
        userDefaults.removeObject(forKey: Self.customRootPathsKey)
        clearCache()
    }

    // MARK: - 子目录读取

    public func hasSubfolders(at url: URL) -> Bool {
        guard let entries = try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey],
            options: [.skipsHiddenFiles]
        ) else {
            return false
        }
        return entries.contains { entry in
            guard let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey]) else {
                return false
            }
            return (values.isDirectory == true) && (values.isPackage != true) && (values.isHidden != true)
        }
    }

    public func listSubfolders(of url: URL, depth: Int = 2, limit: Int = 7) -> [RadialNode] {
        let key = url.standardizedFileURL.path
        if let cached = subfolderCache[key], Date().timeIntervalSince(cached.timestamp) < cacheTTL {
            return cached.nodes
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey, .contentModificationDateKey]
        guard let entries = try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let accentPalette = ["#60A5FA", "#34D399", "#A78BFA", "#818CF8", "#38BDF8", "#F472B6", "#FBBF24"]
        let dirs: [(URL, Date)] = entries.compactMap { entry in
            guard let values = try? entry.resourceValues(forKeys: Set(keys)),
                  values.isDirectory == true,
                  values.isPackage != true,
                  values.isHidden != true else {
                return nil
            }
            return (entry, values.contentModificationDate ?? .distantPast)
        }
        .sorted { $0.1 > $1.1 }

        let limited = dirs.prefix(limit).enumerated().map { idx, pair in
            let subURL = pair.0
            let title = subURL.lastPathComponent
            let accent = accentPalette[idx % accentPalette.count]
            return RadialNode(
                title: title,
                url: subURL,
                symbolName: "folder.fill",
                accentHex: accent,
                depth: depth,
                hasChildren: hasSubfolders(at: subURL)
            )
        }

        subfolderCache[key] = (Date(), limited)
        return limited
    }

    public func clearCache() {
        subfolderCache.removeAll()
    }

    // MARK: - Bookmark 解析（不依赖私有 SFLListItem 类）

    /// 从 PropertyList 反序列化的任意对象中递归提取 Bookmark Data 列表
    public static func extractBookmarkData(from plistObject: Any) -> [Data] {
        var results: [Data] = []

        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let bookmark = dict["Bookmark"] as? Data {
                    results.append(bookmark)
                }
                for value in dict.values {
                    walk(value)
                }
            } else if let array = node as? [Any] {
                for element in array {
                    walk(element)
                }
            } else if let data = node as? Data {
                // NSKeyedArchiver 中的 bookmark 字节特征（以 "book" 开头）
                if data.count > 16, String(data: data.prefix(4), encoding: .ascii) == "book" {
                    results.append(data)
                }
            }
        }

        walk(plistObject)
        return results
    }

    // MARK: - Private

    private func loadFinderFavorites(limit: Int) -> (nodes: [RadialNode], permissionDenied: Bool) {
        let home = fileManager.homeDirectoryForCurrentUser
        let baseDir = home.appendingPathComponent("Library/Application Support/com.apple.sharedfilelist")
        let candidateNames = [
            "com.apple.LSSharedFileList.FavoriteItems.sfl4",
            "com.apple.LSSharedFileList.FavoriteItems.sfl3",
            "com.apple.LSSharedFileList.FavoriteItems.sfl2"
        ]

        // 检查目录是否因缺少完全磁盘访问权限而被拒绝读取
        do {
            _ = try fileManager.contentsOfDirectory(atPath: baseDir.path)
        } catch {
            if isPermissionDenied(error) {
                return ([], true)
            }
        }

        var loadedData: Data?
        var sawPermissionDenied = false

        for name in candidateNames {
            let fileURL = baseDir.appendingPathComponent(name)
            do {
                loadedData = try Data(contentsOf: fileURL)
                break
            } catch {
                if isPermissionDenied(error) {
                    sawPermissionDenied = true
                }
            }
        }

        guard let data = loadedData else {
            return ([], sawPermissionDenied)
        }

        // 使用 PropertyListSerialization 解析，避免 NSKeyedUnarchiver 在私有类上失败
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
            return ([], false)
        }

        let bookmarks = Self.extractBookmarkData(from: plist)
        var result: [RadialNode] = []
        var seenPaths = Set<String>()

        for bookmark in bookmarks {
            guard result.count < limit else { break }
            var stale = false
            guard let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withoutUI, .withoutMounting],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) else {
                continue
            }
            let stdPath = url.standardizedFileURL.path
            guard !seenPaths.contains(stdPath), isUsableDirectory(url) else {
                continue
            }
            // 排除应用程序目录，专注文件归档目录
            if stdPath == "/Applications" || stdPath == "/System/Applications" {
                continue
            }
            seenPaths.insert(stdPath)
            let meta = presentationMetadata(for: url)
            result.append(
                RadialNode(
                    title: meta.title,
                    url: url,
                    symbolName: meta.symbol,
                    accentHex: meta.accentHex,
                    depth: 1,
                    hasChildren: hasSubfolders(at: url)
                )
            )
        }

        return (result, false)
    }

    private func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoPermissionError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && (nsError.code == EPERM || nsError.code == EACCES) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionDenied(underlying)
        }
        return false
    }

    private func fallbackRoots(limit: Int) -> [RadialNode] {
        let home = fileManager.homeDirectoryForCurrentUser
        let candidates: [(url: URL, title: String, symbol: String, accent: String)] = [
            (home.appendingPathComponent("Desktop"), "桌面", "macwindow", "#38BDF8"),
            (home.appendingPathComponent("Documents"), "文稿", "doc.fill", "#60A5FA"),
            (home.appendingPathComponent("Downloads"), "下载", "arrow.down.circle.fill", "#34D399"),
            (home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs"), "iCloud", "icloud.fill", "#818CF8"),
            (home.appendingPathComponent("Pictures"), "图片", "photo.fill", "#F472B6"),
            (home, "个人", "house.fill", "#A78BFA")
        ]

        return candidates
            .filter { isUsableDirectory($0.url) }
            .prefix(limit)
            .map { item in
                RadialNode(
                    title: item.title,
                    url: item.url,
                    symbolName: item.symbol,
                    accentHex: item.accent,
                    depth: 1,
                    hasChildren: hasSubfolders(at: item.url)
                )
            }
    }

    private func isUsableDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private func presentationMetadata(for url: URL) -> (title: String, symbol: String, accentHex: String) {
        let name = url.lastPathComponent
        switch name {
        case "Desktop":
            return ("桌面", "macwindow", "#38BDF8")
        case "Documents":
            return ("文稿", "doc.fill", "#60A5FA")
        case "Downloads":
            return ("下载", "arrow.down.circle.fill", "#34D399")
        case "Pictures":
            return ("图片", "photo.fill", "#F472B6")
        case "Movies":
            return ("影片", "film.fill", "#FB923C")
        case "Music":
            return ("音乐", "music.note", "#F43F5E")
        case "com~apple~CloudDocs":
            return ("iCloud", "icloud.fill", "#818CF8")
        default:
            return (name, "folder.fill", "#A78BFA")
        }
    }
}
