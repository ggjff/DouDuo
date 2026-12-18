import Foundation
import OSLog

actor DYStorageFiles {
    static let shared = DYStorageFiles()
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "DouDuo", category: "Storage")
    static let videoWorkDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("dd-video-work", isDirectory: true)

    static let offlineDirectoryName = "dd-offline-videos"
    static let offlineWorkDirectoryName = "dd-offline-work"

    enum Category: String, CaseIterable {
        case video
        case offline
        case images
        case web
        case diagnostics
        case other
    }

    enum OtherArea: String, CaseIterable {
        case documents = "文稿"
        case appSupport = "本地应用资料"
        case caches = "其他运行缓存"
        case preferences = "偏好设置"
        case temporary = "临时文件"
        case library = "其他资料库文件"

        init(path: [String]) {
            let parts = path.prefix(2)
            if parts.starts(with: ["Documents"]) { self = .documents }
            else if parts.starts(with: ["tmp"]) { self = .temporary }
            else if Array(parts) == ["Library", "Application Support"] { self = .appSupport }
            else if Array(parts) == ["Library", "Caches"] { self = .caches }
            else if Array(parts) == ["Library", "Preferences"] { self = .preferences }
            else { self = .library }
        }
    }

    struct Usage: Equatable {
        var app: Int64 = 0
        var deviceCapacity: Int64?
        var isPartial = false
        var categories: [Category: Int64] = [:]
        var otherAreas: [OtherArea: Int64] = [:]
        var data: Int64 { categories.values.reduce(0, +) }
        var total: Int64 { app + data }
    }

    /// 按磁盘已分配字节统计。系统设置另有自己的计量方式。
    func scan(
        home: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
        bundle: URL = Bundle.main.bundleURL
    ) throws -> Usage {
        var usage = Usage()
        if let capacity = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity {
            usage.deviceCapacity = Int64(capacity)
        }
        let bundleComplete = try Self.enumerateFiles(in: bundle) { _, _, bytes in usage.app += bytes }
        usage.isPartial = !bundleComplete

        // 容器根目录还可能有系统管理的子目录。只统计 App 可访问的数据范围。
        for area in ["Documents", "Library", "tmp"] {
            let directory = home.appendingPathComponent(area, isDirectory: true)
            let complete = try Self.enumerateFiles(in: directory) { file, level, bytes in
                // 枚举结果与根 URL 的绝对路径写法可能不同（如 /var 与 /private/var）。
                let relativePath = [area] + file.pathComponents.suffix(level)
                let category = Self.category(relativePath)
                usage.categories[category, default: 0] += bytes
                if category == .other { usage.otherAreas[OtherArea(path: relativePath), default: 0] += bytes }
            }
            if !complete { usage.isPartial = true }
        }
        if usage.isPartial && usage.total == 0 { throw CocoaError(.fileReadUnknown) }
        return usage
    }

    /// 受缓存上限约束的部分：视频缓存 + 图片 / 消息预览 + 网页数据
    func cacheBytes(home: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)) throws -> Int64 {
        var total: Int64 = 0
        for area in ["Library", "tmp"] {
            _ = try Self.enumerateFiles(in: home.appendingPathComponent(area, isDirectory: true)) { file, level, bytes in
                let relativePath = [area] + file.pathComponents.suffix(level)
                switch Self.category(relativePath) {
                case .video, .images, .web: total += bytes
                default: break
                }
            }
        }
        return total
    }

    /// 设置页轻量统计：只枚举 video/offline/images/web 四类已知目录，
    /// 跳过 bundle/Documents/其他（口径与 scan() 四类之和一致）。
    /// 结果缓存 60 秒，重复打开设置不重扫。
    private var settingsCache: (date: Date, bytes: Int64)?

    func settingsCacheBytes(
        home: URL = URL(fileURLWithPath: NSHomeDirectory(),
                        isDirectory: true)
    ) throws -> Int64 {
        if let cached = settingsCache,
           Date().timeIntervalSince(cached.date) < 60 {
            return cached.bytes
        }
        var total: Int64 = 0
        func add(_ relative: String) throws {
            _ = try Self.enumerateFiles(
                in: home.appendingPathComponent(relative,
                                                isDirectory: true)
            ) { _, _, bytes in total += bytes }
        }
        // video / offline / images / web 已知目录
        for dir in ["Library/Caches/dd-videos",
                    "tmp/dd-video-work",
                    "Library/Application Support/\(Self.offlineDirectoryName)",
                    "tmp/\(Self.offlineWorkDirectoryName)",
                    "Library/Caches/ImageCache",
                    "Library/Caches/dd-chat-images",
                    "Library/Caches/chat-snapshots",
                    "Library/WebKit",
                    "tmp/WebKit",
                    "Library/Caches/dd-url-cache",
                    "Library/Caches/WebKit"] {
            try add(dir)
        }
        // tmp 顶层：旧版视频工作目录 + 系统半截下载（只列顶层）
        let tmp = home.appendingPathComponent("tmp", isDirectory: true)
        if let items = try? FileManager.default.contentsOfDirectory(
            at: tmp, includingPropertiesForKeys: nil) {
            for item in items {
                let name = item.lastPathComponent
                if Self.isLegacyVideoWork(name)
                    || name.hasPrefix("CFNetworkDownload_") {
                    _ = try Self.enumerateFiles(in: item) {
                        _, _, bytes in total += bytes
                    }
                }
            }
        }
        // Caches 顶层：WebKit 相关目录（含 <bundle-id> 下的网页缓存）
        let caches = home.appendingPathComponent(
            "Library/Caches", isDirectory: true)
        if let items = try? FileManager.default.contentsOfDirectory(
            at: caches, includingPropertiesForKeys: nil) {
            for item in items {
                let name = item.lastPathComponent
                if name.hasPrefix("com.apple.WebKit.") {
                    _ = try Self.enumerateFiles(in: item) {
                        _, _, bytes in total += bytes
                    }
                } else if !["dd-videos", "ImageCache",
                             "dd-chat-images", "chat-snapshots",
                             "dd-url-cache", "WebKit"].contains(name),
                          let subs = try? FileManager.default
                    .contentsOfDirectory(at: item,
                                         includingPropertiesForKeys: nil) {
                    for sub in subs
                    where sub.lastPathComponent == "dd-url-cache"
                        || sub.lastPathComponent == "WebKit" {
                        _ = try Self.enumerateFiles(in: sub) {
                            _, _, bytes in total += bytes
                        }
                    }
                }
            }
        }
        settingsCache = (Date(), total)
        return total
    }

    private static func enumerateFiles(in directory: URL, visit: (URL, Int, Int64) -> Void) throws -> Bool {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
        let resourceKeys = Set(keys)
        var firstError: NSError?
        func record(_ error: Error) {
            // 活跃缓存可能在扫描过程中消失。
            if firstError == nil && !isMissing(error) { firstError = error as NSError }
        }
        let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: keys,
            errorHandler: { _, error in
                record(error)
                return true
            }
        )
        guard let enumerator else { return false }

        for case let file as URL in enumerator {
            try Task.checkCancellation()
            do {
                let values = try file.resourceValues(forKeys: resourceKeys)
                guard values.isRegularFile == true else { continue }
                let bytes = values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize
                if let bytes {
                    visit(file, enumerator.level, Int64(bytes))
                } else {
                    record(CocoaError(.fileReadUnknown))
                }
            } catch {
                record(error)
            }
        }
        try Task.checkCancellation()
        guard let error = firstError else { return true }
        log.warning("Partial scan in \(directory.lastPathComponent, privacy: .public): \(error.domain, privacy: .public) (\(error.code))")
        return false
    }

    private static func category(_ path: [String]) -> Category {
        switch Array(path.prefix(3)) {
        case ["Documents", "ddlog.txt"]:
            return .diagnostics
        case let parts where parts.starts(with: ["tmp"]):
            guard parts.count > 1 else { return .other }
            let name = parts[1]
            if name == offlineWorkDirectoryName { return .offline }
            if name.hasPrefix("CFNetworkDownload_") { return .video }
            if name == "WebKit" { return .web }
            return name == videoWorkDirectory.lastPathComponent || isLegacyVideoWork(name) ? .video : .other
        case ["Library", "Caches", "dd-videos"]:
            return .video
        case ["Library", "Application Support", offlineDirectoryName]:
            return .offline
        case ["Library", "Caches", "ImageCache"],
             ["Library", "Caches", "dd-chat-images"],
             ["Library", "Caches", "chat-snapshots"]:
            return .images
        case let parts where parts.starts(with: ["Library", "WebKit"]):
            return .web
        case let parts where parts.starts(with: ["Library", "Caches"]) && parts.count == 3:
            let name = parts[2]
            // Foundation 与 WebKit 也会把数据放进 Caches/<bundle-id>/。
            let nestedName = path.count > 3 ? path[3] : ""
            return name == "dd-url-cache" || name == "WebKit" || name.hasPrefix("com.apple.WebKit.")
                || nestedName == "dd-url-cache" || nestedName == "WebKit" ? .web : .other
        default:
            return .other
        }
    }

    private static func isLegacyVideoWork(_ name: String) -> Bool {
        (name.hasPrefix("ddseg-") || name.hasPrefix("ddrest-"))
            && UUID(uuidString: String(name.suffix(36))) != nil
    }

    /// 视频下载被取消（划走了）时系统留下的半截下载 CFNetworkDownload_*.tmp。
    /// 只算超过 10 分钟没动的，正在下载的不碰
    private static func isStaleSystemDownload(_ file: URL) -> Bool {
        guard file.lastPathComponent.hasPrefix("CFNetworkDownload_"), file.pathExtension == "tmp" else { return false }
        let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        return Date().timeIntervalSince(modified) > 600
    }

    /// 只清理视频缓存器拥有的临时目录，避开导出到相册时使用的其他暂存文件。
    static func removeVideoWork() -> Bool {
        var success = removeIfPresent(videoWorkDirectory)
        do {
            let files = try FileManager.default.contentsOfDirectory(
                at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil
            )
            for file in files where isLegacyVideoWork(file.lastPathComponent) || isStaleSystemDownload(file) {
                if !removeIfPresent(file) { success = false }
            }
        } catch {
            if !isMissing(error) { success = false }
        }
        return success
    }

    /// 启动时自动清理：以前版本漏删的分段下载目录 ddseg-/ddrest-、
    /// 超过 10 分钟没动的系统半截下载。只清超过 2 分钟没动的，正在下的不碰。后台线程跑，不卡启动。
    static func cleanLeftoversAtLaunch() {
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(at: fm.temporaryDirectory,
                                                          includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
            var removed = 0
            var bytes: Int64 = 0
            for file in files {
                let name = file.lastPathComponent
                let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let idle = Date().timeIntervalSince(modified)
                let leftover = (isLegacyVideoWork(name) && idle > 120) || isStaleSystemDownload(file)
                guard leftover else { continue }
                let size = directorySize(file)
                if removeIfPresent(file) { removed += 1; bytes += size }
            }
            if removed > 0 {
                let mb = bytes / 1024 / 1024
                Task { @MainActor in DYLiveModel.log("DDSTORAGE launch cleanup removed=\(removed) freed=\(mb)MB") }
            }
        }
    }

    private static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue { return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        var total: Int64 = 0
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let f as URL in e { total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        }
        return total
    }

    static func removeIfPresent(_ url: URL) -> Bool {
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return isMissing(error)
        }
    }

    static func resetCacheDirectory(_ directory: URL) -> Bool {
        guard removeIfPresent(directory) else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return true
        } catch {
            return false
        }
    }

    private static func isMissing(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain {
            return nsError.code == Int(POSIXErrorCode.ENOENT.rawValue)
        }
        return nsError.domain == NSCocoaErrorDomain
            && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(nsError.code)
    }
}
